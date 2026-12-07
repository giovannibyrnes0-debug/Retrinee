#import "SGAutoMixAnalysis.h"
#import "AutoMix.h"
#import "RTAnalysisCache.h"
#import "SGAutoMixPixieExports.h"
#import "Shared/Player/PlayerState.h"
#import "Core/SGLog.h"
#import "Core/SGPrefs.h"
#import <AVFoundation/AVFoundation.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>

static NSString *const kAnalysisErrorDomain = @"spotifyglass.automix.analysis";
static const double kMaximumTrackDuration = 8 * 60;
static const AVAudioFrameCount kReadFrames = 8192;
static const AVAudioFramePosition kSampleDecimation = 4;

static NSError *analysisError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:kAnalysisErrorDomain code:code
                            userInfo:@{NSLocalizedDescriptionKey: message}];
}

@interface SGAutoMixTrackAnalysis : NSObject
@property (nonatomic, copy, readonly) NSString *uri;
- (instancetype)initWithURI:(NSString *)uri analysis:(RTTrackAnalysis *)analysis;
- (const RTTrackAnalysis *)facts;
@end

@implementation SGAutoMixTrackAnalysis {
    RTTrackAnalysis _facts;
}

- (instancetype)initWithURI:(NSString *)uri analysis:(RTTrackAnalysis *)analysis {
    if ((self = [super init])) {
        _uri = [uri copy];
        _facts = *analysis;
        memset(analysis, 0, sizeof(*analysis));
    }
    return self;
}

- (const RTTrackAnalysis *)facts { return &_facts; }

- (void)dealloc {
    RTTrackAnalysisDestroy(&_facts);
}

@end

typedef void (^SGAutoMixAnalysisCompletion)(SGAutoMixTrackAnalysis * _Nullable result, NSError * _Nullable error);

static dispatch_queue_t analysisQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("spotifyglass.automix.analysis", DISPATCH_QUEUE_SERIAL);
        dispatch_set_target_queue(queue, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    });
    return queue;
}

static BOOL decodeAndAnalyze(NSURL *url, RTTrackAnalysis *analysis, NSError **error) {
    NSError *failure = nil;
    AVAudioFile *file = [[AVAudioFile alloc] initForReading:url commonFormat:AVAudioPCMFormatFloat32
                                                interleaved:NO error:&failure];
    if (!file) {
        if (error) *error = failure ?: analysisError(1, @"AVAudioFile could not open this Pixie export.");
        return NO;
    }
    AVAudioFormat *format = file.processingFormat;
    double inputRate = format.sampleRate;
    AVAudioFramePosition fileFrames = file.length;
    if (!isfinite(inputRate) || inputRate < 16000 || inputRate > 192000 ||
        format.channelCount == 0 || format.channelCount > 8 || fileFrames <= 0 ||
        (double)fileFrames / inputRate > kMaximumTrackDuration) {
        if (error) *error = analysisError(2, @"The Pixie export exceeds AutoMix's bounded analysis format.");
        return NO;
    }
    uint32_t inputSampleRate = (uint32_t)llround(inputRate);
    uint32_t sampleRate = inputSampleRate / (uint32_t)kSampleDecimation;
    if (fabs(inputRate - inputSampleRate) > 0.01 || sampleRate < 8000 || sampleRate > 48000) {
        if (error) *error = analysisError(3, @"The Pixie export sample rate is unsupported.");
        return NO;
    }
    size_t capacity = (size_t)((fileFrames + kSampleDecimation - 1) / kSampleDecimation);
    if (!capacity || capacity > RT_ANALYSIS_MAX_PCM_FRAMES || capacity > SIZE_MAX / sizeof(float)) {
        if (error) *error = analysisError(4, @"The Pixie export exceeds the bounded PCM analysis size.");
        return NO;
    }
    float *mono = malloc(capacity * sizeof(*mono));
    if (!mono) {
        if (error) *error = analysisError(5, @"Could not allocate bounded AutoMix analysis audio.");
        return NO;
    }
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:kReadFrames];
    double pending = 0.0;
    AVAudioFramePosition pendingCount = 0;
    size_t outputFrames = 0;
    BOOL succeeded = buffer != nil;
    if (!succeeded) failure = analysisError(6, @"Could not allocate an AVAudioFile read buffer.");
    while (succeeded && file.framePosition < fileFrames) {
        if (![file readIntoBuffer:buffer error:&failure]) {
            succeeded = NO;
            break;
        }
        AVAudioFrameCount count = buffer.frameLength;
        float * const *channels = buffer.floatChannelData;
        if (!channels || !count) {
            succeeded = NO;
            failure = analysisError(7, @"AVAudioFile returned an empty or non-float PCM buffer.");
            break;
        }
        for (AVAudioFrameCount frame = 0; frame < count; ++frame) {
            double sum = 0.0;
            for (AVAudioChannelCount channel = 0; channel < format.channelCount; ++channel) {
                float value = channels[channel][frame];
                if (!isfinite(value)) {
                    succeeded = NO;
                    failure = analysisError(8, @"The Pixie export decoded a non-finite PCM sample.");
                    break;
                }
                sum += value;
            }
            if (!succeeded) break;
            float value = (float)(sum / format.channelCount);
            pending += value;
            if (++pendingCount == kSampleDecimation) {
                if (outputFrames >= capacity) {
                    succeeded = NO;
                    failure = analysisError(9, @"The decoded PCM exceeded its preflight frame count.");
                    break;
                }
                mono[outputFrames++] = (float)(pending / kSampleDecimation);
                pending = 0.0;
                pendingCount = 0;
            }
        }
    }
    if (succeeded && pendingCount && outputFrames < capacity)
        mono[outputFrames++] = (float)(pending / pendingCount);
    if (!succeeded || !outputFrames) {
        free(mono);
        if (error) *error = failure ?: analysisError(10, @"The Pixie export did not produce analyzable PCM.");
        return NO;
    }

    RTAnalysisStatus status = RTTrackAnalyzerAnalyzeMono(mono, outputFrames, sampleRate, analysis);
    free(mono);
    if (status != RTAnalysisOK) {
        if (error) *error = analysisError(11, [NSString stringWithFormat:@"AutoMix analysis failed with status %d.", status]);
        return NO;
    }
    return YES;
}

static void analyzePixieExport(NSString *uri, SGAutoMixAnalysisCompletion completion) {
    dispatch_async(analysisQueue(), ^{
        NSError *failure = nil;
        NSURL *url = SGPixieExportURLForTrackURI(uri, &failure);
        if (!url) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, failure); });
            return;
        }
        NSError *fingerprintError = nil;
        NSDictionary *fingerprint = [RTAnalysisCache fingerprintForSourceURL:url error:&fingerprintError];
        if (!fingerprint) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, fingerprintError ?: analysisError(12, @"Could not identify the Pixie export."));
            });
            return;
        }
        RTTrackAnalysis facts = {0};
        NSError *cacheFailure = nil;
        if ([RTAnalysisCache readForTrackURI:uri sourceURL:url into:&facts error:&cacheFailure]) {
            SGAutoMixTrackAnalysis *result = [[SGAutoMixTrackAnalysis alloc] initWithURI:uri analysis:&facts];
            dispatch_async(dispatch_get_main_queue(), ^{ completion(result, nil); });
            return;
        }
        if (cacheFailure && cacheFailure.code != NSFileReadNoSuchFileError)
            SGLog(@"automix analysis cache read failed: %@", cacheFailure.localizedDescription);
        if (!decodeAndAnalyze(url, &facts, &failure)) {
            RTTrackAnalysisDestroy(&facts);
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, failure); });
            return;
        }
        NSError *afterError = nil;
        NSDictionary *afterFingerprint = [RTAnalysisCache fingerprintForSourceURL:url error:&afterError];
        if (![fingerprint isEqual:afterFingerprint]) {
            RTTrackAnalysisDestroy(&facts);
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, afterError ?: analysisError(13, @"The Pixie export changed during analysis."));
            });
            return;
        }
        NSError *writeFailure = nil;
        if (![RTAnalysisCache writeForTrackURI:uri sourceURL:url sourceFingerprint:fingerprint
                                      analysis:&facts error:&writeFailure])
            SGLog(@"automix analysis cache write failed: %@", writeFailure.localizedDescription);
        SGAutoMixTrackAnalysis *result = [[SGAutoMixTrackAnalysis alloc] initWithURI:uri analysis:&facts];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(result, nil); });
    });
}

static NSDictionary *sg_pairIdentity;
static SGAutoMixTrackAnalysis *sg_outgoingAnalysis, *sg_incomingAnalysis;
static RTMixPlan sg_plan;
static BOOL sg_planAvailable;

static BOOL identityMatches(NSString *fromURI, NSString *fromUID, NSString *toURI, NSString *toUID) {
    return sg_pairIdentity && [sg_pairIdentity[@"fromURI"] isEqual:fromURI] &&
        ((sg_pairIdentity[@"fromUID"] == NSNull.null && !fromUID) || [sg_pairIdentity[@"fromUID"] isEqual:fromUID]) &&
        [sg_pairIdentity[@"toURI"] isEqual:toURI] &&
        ((sg_pairIdentity[@"toUID"] == NSNull.null && !toUID) || [sg_pairIdentity[@"toUID"] isEqual:toUID]);
}

BOOL RTAutoMixPlanForTransition(NSString *fromURI, NSString *fromUID,
                                NSString *toURI, NSString *toUID, RTMixPlan *plan) {
    if (!NSThread.isMainThread || !sg_planAvailable || !identityMatches(fromURI, fromUID, toURI, toUID)) return NO;
    if (plan) *plan = sg_plan;
    return YES;
}

static void publishState(NSString *state) {
    NSMutableDictionary *userInfo = [@{@"state": state, @"progress": @0.0} mutableCopy];
    if (sg_pairIdentity) {
        [userInfo addEntriesFromDictionary:sg_pairIdentity];
        if (sg_planAvailable) {
            userInfo[@"style"] = @(sg_plan.style);
            userInfo[@"styleName"] = [NSString stringWithUTF8String:RTMixStyleName(sg_plan.style)] ?: @"";
            userInfo[@"duration"] = @(sg_plan.durationSeconds);
        }
    }
    [NSNotificationCenter.defaultCenter postNotificationName:RTAutoMixStateChanged object:nil userInfo:userInfo];
}

@interface SGAutoMixAnalysisController : NSObject <SGPlayerStateObserver>
@end

@implementation SGAutoMixAnalysisController {
    NSUInteger _generation;
    NSString *_requestKey;
    BOOL _active;
}

- (void)clearPlan {
    if (!sg_planAvailable) return;
    sg_planAvailable = NO;
    sg_outgoingAnalysis = nil;
    sg_incomingAnalysis = nil;
    publishState(@"idle");
}

- (BOOL)workAllowed {
    return UIApplication.sharedApplication.applicationState == UIApplicationStateActive &&
        !NSProcessInfo.processInfo.lowPowerModeEnabled &&
        NSProcessInfo.processInfo.thermalState < NSProcessInfoThermalStateSerious;
}

- (void)evaluate:(SPTPlayerState *)state {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self evaluate:state]; });
        return;
    }
    if (!SGFlag(SGKeyAutoMix, NO) || !SGPlayerPlaybackIsLocal() || !state ||
        state.isPaused || !state.isPlaying || state.options.repeatingTrack) {
        _requestKey = nil;
        ++_generation;
        sg_pairIdentity = nil;
        [self clearPlan];
        return;
    }
    SPTPlayerTrack *from = [state.track isKindOfClass:NSClassFromString(@"SPTPlayerTrack")] ? state.track : nil;
    id future = [state.future isKindOfClass:NSArray.class] ? state.future.firstObject : nil;
    SPTPlayerTrack *to = [future isKindOfClass:NSClassFromString(@"SPTPlayerTrack")] ? future : nil;
    NSString *fromURI = SGURIString(from.URI), *toURI = SGURIString(to.URI);
    if (!fromURI.length || !toURI.length || ![fromURI hasPrefix:@"spotify:track:"] ||
        ![toURI hasPrefix:@"spotify:track:"]) {
        _requestKey = nil;
        ++_generation;
        sg_pairIdentity = nil;
        [self clearPlan];
        return;
    }
    NSDictionary *fromMetadata = [from.metadata isKindOfClass:NSDictionary.class] ? from.metadata : @{};
    NSDictionary *toMetadata = [to.metadata isKindOfClass:NSDictionary.class] ? to.metadata : @{};
    NSUInteger metadataCount = fromMetadata.count + toMetadata.count;
    NSString *fromUID = from.UID.length ? from.UID : nil;
    NSString *toUID = to.UID.length ? to.UID : nil;
    NSString *key = [NSString stringWithFormat:@"%@\n%@\n%@\n%@\n%lu",
        fromURI, fromUID ?: @"", toURI, toUID ?: @"", (unsigned long)metadataCount];
    if ([key isEqualToString:_requestKey]) return;

    _requestKey = key;
    NSUInteger generation = ++_generation;
    sg_pairIdentity = @{@"fromURI": fromURI, @"fromUID": fromUID ?: NSNull.null,
                        @"toURI": toURI, @"toUID": toUID ?: NSNull.null};
    sg_outgoingAnalysis = nil;
    sg_incomingAnalysis = nil;
    sg_planAvailable = NO;
    if (![self workAllowed]) {
        _requestKey = nil;
        return;
    }

    publishState(@"analyzing");
    __weak typeof(self) weakSelf = self;
    __block SGAutoMixTrackAnalysis *outgoing = nil;
    __block SGAutoMixTrackAnalysis *incoming = nil;
    __block BOOL completedOutgoing = NO, completedIncoming = NO;
    void (^finishIfReady)(void) = ^{
        SGAutoMixAnalysisController *self = weakSelf;
        if (!self || generation != self->_generation || ![self workAllowed] ||
            !completedOutgoing || !completedIncoming) return;
        if (!outgoing || !incoming) {
            SGLog(@"automix analysis unavailable for %@ -> %@; Spotify transition unchanged", fromURI, toURI);
            publishState(@"idle");
            return;
        }
        BOOL sameAlbum = [fromMetadata[@"album_uri"] isKindOfClass:NSString.class] &&
            [fromMetadata[@"album_uri"] isEqual:toMetadata[@"album_uri"]];
        sameAlbum = sameAlbum || [SGURIString(state.contextURI) hasPrefix:@"spotify:album:"];
        RTMixSettings settings = {
            .strength = RTMixStrengthNormal,
            .maxIntroSkipSeconds = 0,
            .maxOutroTrimSeconds = 0,
            .allowLoopExtend = false,
            .albumProtection = true,
            .sameAlbum = sameAlbum,
            .outgoingSpokenWord = outgoing.facts->likelySpokenWord,
            .incomingSpokenWord = incoming.facts->likelySpokenWord,
        };
        RTMixPlan plan = RTMixPlannerChoose(outgoing.facts, incoming.facts, settings);
        sg_outgoingAnalysis = outgoing;
        sg_incomingAnalysis = incoming;
        sg_plan = plan;
        sg_planAvailable = plan.style != RTMixStyleUnavailable && plan.style != RTMixStyleGapless;
        publishState(sg_planAvailable ? @"planned" : @"idle");
    };
    analyzePixieExport(fromURI, ^(SGAutoMixTrackAnalysis *result, NSError *error) {
        SGAutoMixAnalysisController *self = weakSelf;
        if (!self || generation != self->_generation) return;
        if (error) SGLog(@"automix analysis outgoing export unavailable: %@", error.localizedDescription);
        outgoing = result;
        completedOutgoing = YES;
        finishIfReady();
    });
    analyzePixieExport(toURI, ^(SGAutoMixTrackAnalysis *result, NSError *error) {
        SGAutoMixAnalysisController *self = weakSelf;
        if (!self || generation != self->_generation) return;
        if (error) SGLog(@"automix analysis incoming export unavailable: %@", error.localizedDescription);
        incoming = result;
        completedIncoming = YES;
        finishIfReady();
    });
}

- (void)playerStateDidReport:(SPTPlayerState *)state { [self evaluate:state]; }
- (void)playerStateDidChange:(SPTPlayerState *)state { [self evaluate:state]; }

- (void)environmentChanged:(NSNotification *)notification {
    if ([self workAllowed]) _requestKey = nil;
    if (NSThread.isMainThread) [self evaluate:SGPlayerState()];
    else dispatch_async(dispatch_get_main_queue(), ^{ [self evaluate:SGPlayerState()]; });
}

- (void)start {
    if (_active) return;
    _active = YES;
    SGAddPlayerStateObserver(self);
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification, UIApplicationDidEnterBackgroundNotification,
                                      NSProcessInfoPowerStateDidChangeNotification, NSProcessInfoThermalStateDidChangeNotification]) {
        [center addObserver:self selector:@selector(environmentChanged:) name:name object:nil];
    }
    [self evaluate:SGPlayerState()];
}

@end

static SGAutoMixAnalysisController *analysisController;

void SGAutoMixAnalysisStart(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            analysisController = [SGAutoMixAnalysisController new];
            [analysisController start];
        });
    });
}

void SGAutoMixAnalysisReconcile(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (analysisController) [analysisController evaluate:SGPlayerState()];
    });
}
