#if SG_DRIVER
#import "Diagnostics.h"
#import <AVFoundation/AVFoundation.h>
#import <mach/mach_time.h>
#import <stdatomic.h>
#import <math.h>
#import <unistd.h>

static atomic_uint_fast64_t sg_handoffFrames;
static atomic_uint_fast64_t sg_handoffFirstRender;
static atomic_bool sg_handoffHeard;

static double secondsForTicks(uint64_t ticks) {
    mach_timebase_info_data_t info;
    mach_timebase_info(&info);
    return (double)ticks * info.numer / info.denom / NSEC_PER_SEC;
}

static void handoffTap(AVAudioPCMBuffer *buffer, AVAudioTime *time) {
    (void)time;
    float * const *channels = buffer.floatChannelData;
    AVAudioFrameCount frames = buffer.frameLength;
    if (!channels || !frames) return;
    if (!atomic_load(&sg_handoffFirstRender)) atomic_store(&sg_handoffFirstRender, mach_continuous_time());
    atomic_fetch_add(&sg_handoffFrames, frames);
    for (AVAudioChannelCount channel = 0; channel < buffer.format.channelCount; ++channel) {
        for (AVAudioFrameCount frame = 0; frame < frames; ++frame) {
            if (isfinite(channels[channel][frame]) && fabsf(channels[channel][frame]) > 0.0001f) {
                atomic_store(&sg_handoffHeard, true);
                return;
            }
        }
    }
}

static BOOL stateIsTrack(SPTPlayerState *state, NSString *uri) {
    return [SGURIString(state.track.URI) isEqualToString:uri];
}

static void resumePausedTrack(id player, NSString *uri) {
    SGRunOnMain(2, ^{
        SPTPlayerState *current = SGPlayerState();
        if (stateIsTrack(current, uri) && current.isPaused) [(id<SPTPlayer>)player resume:nil];
    });
}

static BOOL readState(SPTPlayerState **state) {
    __block SPTPlayerState *snapshot = nil;
    if (!SGRunOnMain(2, ^{ snapshot = SGPlayerState(); })) return NO;
    *state = snapshot;
    return snapshot != nil;
}

static NSDictionary *handoffResult(NSString *uri, double start, double target, double pauseToLocal,
                                   BOOL heard, uint64_t frames, BOOL restored) {
    return @{
        @"trackURI": uri,
        @"startPosition": @(start),
        @"targetPosition": @(target),
        @"pauseToLocalAudioMs": @(pauseToLocal * 1000.0),
        @"localFrames": @(frames),
        @"localAudioRendered": @(heard),
        @"spotifyResumedAtTarget": @(restored),
    };
}

NSDictionary *SGAutoMixHandoffProbeCommand(NSDictionary *parameters, NSString **error) {
    (void)parameters;
    if (error) *error = nil;
    if (!SGPlayerPlaybackIsLocal()) {
        if (error) *error = @"The handoff probe requires Spotify playback on this device.";
        return nil;
    }

    __block SPTPlayerState *before = nil;
    __block id player = nil;
    __block NSString *uri = nil;
    __block uint64_t pauseHost = 0;
    __block BOOL pausedByProbe = NO;
    if (!SGRunOnMain(3, ^{
        before = SGPlayerState();
        player = SGPlayer();
        uri = SGURIString(before.track.URI);
        if (!player || !before.isPlaying || before.isPaused || ![uri hasPrefix:@"spotify:track:"]) return;
        pauseHost = mach_continuous_time();
        [(id<SPTPlayer>)player pause:nil];
        pausedByProbe = YES;
    }) || !pausedByProbe) {
        if (error) *error = @"Play a Spotify track on this device before running the probe.";
        return nil;
    }

    NSError *failure = nil;
    NSURL *url = SGPixieExportURLForTrackURI(uri, &failure);
    if (!url) {
        if (pausedByProbe) resumePausedTrack(player, uri);
        if (error) *error = failure.localizedDescription ?: @"No indexed Pixie M4A export is available.";
        return nil;
    }
    AVAudioFile *file = [[AVAudioFile alloc] initForReading:url error:&failure];
    if (!file || !isfinite(file.processingFormat.sampleRate) || file.processingFormat.sampleRate <= 0 ||
        file.length <= 0) {
        if (pausedByProbe) resumePausedTrack(player, uri);
        if (error) *error = failure.localizedDescription ?: @"The Pixie export could not be opened for playback.";
        return nil;
    }

    SPTPlayerState *paused = nil;
    for (NSUInteger attempt = 0; attempt < 40; ++attempt) {
        if (!readState(&paused) || !stateIsTrack(paused, uri) || paused.isPaused) break;
        usleep(50000);
    }
    if (!paused || !stateIsTrack(paused, uri) || !paused.isPaused) {
        if (pausedByProbe) SGRunOnMain(2, ^{
            SPTPlayerState *current = SGPlayerState();
            if (stateIsTrack(current, uri) && current.isPaused) [(id<SPTPlayer>)player resume:nil];
        });
        if (error) *error = @"Spotify did not report the expected paused track.";
        return nil;
    }
    double start = paused.position;
    double sourceRate = file.processingFormat.sampleRate;
    AVAudioFramePosition startFrame = (AVAudioFramePosition)llround(start * sourceRate);
    AVAudioFramePosition segmentFrames = (AVAudioFramePosition)llround(4.0 * sourceRate);
    if (!isfinite(start) || start < 0 || startFrame < 0 || startFrame >= file.length ||
        segmentFrames <= 0 || segmentFrames > file.length - startFrame) {
        resumePausedTrack(player, uri);
        if (error) *error = @"There is not enough exported audio after Spotify's current position.";
        return nil;
    }

    atomic_store(&sg_handoffFrames, 0);
    atomic_store(&sg_handoffFirstRender, 0);
    atomic_store(&sg_handoffHeard, false);
    AVAudioEngine *engine = [AVAudioEngine new];
    AVAudioPlayerNode *node = [AVAudioPlayerNode new];
    [engine attachNode:node];
    [engine connect:node to:engine.mainMixerNode format:file.processingFormat];
    [engine.mainMixerNode installTapOnBus:0 bufferSize:1024 format:nil
                                    block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) { handoffTap(buffer, when); }];
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    [node scheduleSegment:file startingFrame:startFrame frameCount:(AVAudioFrameCount)segmentFrames
                    atTime:nil completionHandler:^{ dispatch_semaphore_signal(finished); }];
    BOOL engineStarted = [engine startAndReturnError:&failure];
    if (engineStarted) [node play];
    BOOL completed = NO;
    if (engineStarted) {
        uint64_t deadline = mach_continuous_time() + (uint64_t)(7.0 / secondsForTicks(1));
        while (mach_continuous_time() < deadline) {
            if (dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC)) == 0) {
                completed = YES;
                break;
            }
            SPTPlayerState *current = nil;
            if (!readState(&current) || !stateIsTrack(current, uri) || !current.isPaused) break;
        }
    }
    [node stop];
    [engine.mainMixerNode removeTapOnBus:0];
    [engine stop];

    uint64_t firstRender = atomic_load(&sg_handoffFirstRender);
    double pauseToLocal = firstRender ? secondsForTicks(firstRender - pauseHost) : 0;
    BOOL heard = atomic_load(&sg_handoffHeard);
    uint64_t renderedFrames = atomic_load(&sg_handoffFrames);
    double target = start + (double)segmentFrames / sourceRate;
    __block BOOL restored = NO;
    if (completed && heard && renderedFrames > 0) {
        SGRunOnMain(3, ^{
            SPTPlayerState *current = SGPlayerState();
            if (!stateIsTrack(current, uri) || !current.isPaused) return;
            [(id<SPTPlayer>)player seekTo:target];
            [(id<SPTPlayer>)player resume:nil];
        });
        for (NSUInteger attempt = 0; attempt < 50; ++attempt) {
            SPTPlayerState *current = nil;
            if (!readState(&current) || !stateIsTrack(current, uri)) break;
            if (!current.isPaused && fabs(current.position - target) < 1.5) {
                restored = YES;
                break;
            }
            usleep(50000);
        }
    } else resumePausedTrack(player, uri);

    NSString *resultError = nil;
    if (!engineStarted || !completed || !heard || !restored)
        resultError = failure.localizedDescription ?: @"The local segment did not render or Spotify did not resume at the requested position.";
    NSMutableDictionary *result = [handoffResult(uri, start, target, pauseToLocal, heard, renderedFrames, restored) mutableCopy];
    result[@"localSegmentCompleted"] = @(completed);
    if (resultError) result[@"error"] = resultError;
    return result;
}
#endif
