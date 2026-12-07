// The automix scenario (automix-check.sh): AutoMix's transitions in the redesigned player (Redesigned/Player/PlayerMix.x)
// and the AutoMix page's preview (Shared/AutoMix/AutoMixPreview.m), against the scenario's own facts and Spotify
// settings (stubs-automix.m) and a player whose clock advances only at a scripted position change.
//
//     progress  the bands on the mock of Spotify's slider: known, unknown and inverted windows, none, a seek inside
//               the song, the next song's incoming window after a blend, gone once passed, none after a skip; each
//               band flat at the track's thickness in a faint white, rounded only at the bar's own end; and the
//               phone's three sliders (one shown, two hidden) laid out again and again around a change of facts with
//               no layout loop, no band moved after it went in, no band on a hidden slider, and two shown at once
//               each with its own
//     queue     Playing Next's line over its first row for each kind and its accessibility, its quiet look, a change
//               of facts that reloads no row, another pair, no facts, the option off, and a row's tap still skipping
//     preview   the page's card off (with its gray divider), beat-matched (corners rounded) and crossfade at 1, 5 and
//               12 s, changed outside the page and in Spotify's page while it shows, the rows around it and no
//               setting written by it
//     artwork   the stage over the cover: its start, its edgeless cross-dissolve, its end with the window, every stop
//               and hold-back (the player hidden, faded or off screen, and facts that change under it among them), the
//               cover never left hidden, and no stage kept once the player is gone
//
// Steps wait for a frame or an explicit precondition. The log ends with automix checks n of m right -- PASS or
// FAIL, and the app exits with it.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import "Shared/AutoMix/AutoMix.h"
#import "Shared/AutoMix/AutoMixPreview.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Redesigned/Player/Player.h"
#import "Redesigned/Player/PlayerLyricLine.h"
#import "Redesigned/Player/PlayerMix.h"
#import "Redesigned/Player/PlayerQueue.h"
#import "Redesigned/Kit/SGRBridges.h"
#import "Core/SGPrefs.h"
#import "Shared/AnimatedArtwork/SGAlbumCovers.h"
#import "../harness-fail.h"
#define COVER_TRANSITION_ONLY
#import "../morph/compact.inc"

static __weak UIView *mixCard, *mixMiniArt;
@interface SGRHarnessParentFirstBitmap : UIImageView
@property(nonatomic) BOOL parentWillDeliver;
- (void)parentDelivered;
@end
@implementation SGRHarnessParentFirstBitmap {
    BOOL _owesWindowCallback;
}
// Exercise parent-first delivery even on simulators that notify the bitmap before its holder.
- (void)didMoveToWindow {
    if (self.window && self.parentWillDeliver) _owesWindowCallback = YES;
    else [super didMoveToWindow];
}
- (void)parentDelivered {
    self.parentWillDeliver = NO;
    if (_owesWindowCallback) {
        _owesWindowCallback = NO;
        [super didMoveToWindow];
    }
}
@end

CGRect SGRNowPlayingCardFrameIn(UIView *host, CGFloat *radius) {
    if (radius) *radius = 24;
    return mixCard.window ? [mixCard convertRect:mixCard.bounds toView:host] : CGRectNull;
}
CGRect SGRNowPlayingArtworkFrameIn(UIView *host, CGFloat *radius) {
    if (radius) *radius = 8;
    return mixMiniArt.window ? [mixMiniArt convertRect:mixMiniArt.bounds toView:host] : CGRectNull;
}

void SGRHarnessSourceReport(id player, id state, BOOL platform);
void SGRHarnessPlatformCallback(id player, id state, dispatch_block_t original);
void SGRHarnessDeferReports(void (^enqueue)(dispatch_block_t));
UICollectionView *SGRHarnessNewMixPager(UICollectionView *old);
void SGRHarnessSetTransitionEnds(CFTimeInterval ends);
void SGRHarnessServe(NSString *imageURI, UIImage *image);
void SGRHarnessSetCoverDragging(BOOL dragging);
BOOL SGRHarnessSkipCommand(void);
void SGRHarnessSeekCommand(double position, long long relative);
void SGRHarnessPreviousCommand(void);
void SGRHarnessReloadMixA(UICollectionView *pager);
void SGRHarnessRebuildMixSleeve(UICollectionView *pager);
void SGRHarnessReplaceMixB(UICollectionView *pager, dispatch_block_t evaluate);
void SGRHarnessSwapMixAB(UICollectionView *pager);
void SGRHarnessAnimateMixB(UICollectionView *pager, dispatch_block_t finished);
void SGRHarnessBatchReloadMixB(UICollectionView *pager, BOOL replaceWithA, dispatch_block_t afterReload, dispatch_block_t finished);
void SGRHarnessFinishImageTask(UIImageView *bitmap);
void SGRHarnessEditMixSuccessor(UICollectionView *pager);
void SGRHarnessDuringNextSnapshot(dispatch_block_t action);
void SGRHarnessAfterSnapshot(dispatch_block_t action);
NSUInteger SGRHarnessMountedPlates(void);
dispatch_block_t SGRHarnessImageRequest(UIView *sleeve, SPTPlayerTrack *source, UIImage *art);
void SGRHarnessObserveNextMixDelivery(void (^observe)(UIImageView *));
void SGRHarnessDeliverOnWindow(UIImageView *bitmap, dispatch_block_t deliver);
void SGRHarnessDuringDiscAttachment(dispatch_block_t action);
void SGRHarnessSetMixTracks(NSArray *tracks);
void SGRHarnessWithholdMixArt(BOOL hold);
void SGRHarnessStressAcquisition(void);
NSUInteger SGRHarnessLayoutSnapshots(void);
NSUInteger SGRHarnessSnapshots(void);
void SGRHarnessVisibilityLayout(UIView *host);
void SGRHarnessAppendMixItem(UICollectionView *pager);
void SGRHarnessSetCoverAnimating(BOOL animating);
void SGRHarnessSetTransition(SGTransitionFacts *facts);
void SGRHarnessSetTransitionActive(BOOL active);
void SGRHarnessSetSpotifySettings(SGTransitionSettings settings);
NSUInteger SGRHarnessSettingWrites(void);
NSUInteger SGRHarnessPlayerCommands(void);
extern NSString *const SGPlayerTransitionNotification;

@interface SGTransitionFacts (SGRHarness)
+ (instancetype)sgr_harnessFrom:(NSString *)fromURI to:(NSString *)toURI kind:(SGTransitionKind)kind known:(BOOL)known
                       outStart:(double)outStart outEnd:(double)outEnd inStart:(double)inStart inEnd:(double)inEnd;
@end

#pragma mark - a player on the clock

extern CFAbsoluteTime SGHarnessWallTime(void);
extern CFAbsoluteTime SGRHarnessAdvanceWall(int64_t milliseconds);
static _Atomic CFTimeInterval sg_playbackTime = 1000;
static _Atomic CFTimeInterval sg_runningSince, sg_arrivalTime;
static _Atomic BOOL sg_scriptedClock;
void SGRHarnessSetMediaTime(CFTimeInterval time) { sg_arrivalTime = time; }
static CFTimeInterval playbackTime(void) {
    CFTimeInterval running = sg_runningSince;
    return sg_playbackTime + (running ? CACurrentMediaTime() - running : 0);
}
CFTimeInterval SGHarnessMediaTime(void) {
    return sg_arrivalTime ?: (sg_scriptedClock ? playbackTime() : CACurrentMediaTime());
}

@interface SGRHarnessLiveState : SPTPlayerState
@property (nonatomic) CFTimeInterval sgr_at;
@end
@implementation SGRHarnessLiveState
- (double)position {
    return self.isPaused ? self.positionAsOfTimestamp : self.positionAsOfTimestamp + (playbackTime() - self.sgr_at) * self.playbackSpeed;
}
@end

static NSString *const kDJ = @"spotify:playlist:37i9dQZF1EYkqdzj48dyYq", *const kPlaylist = @"spotify:playlist:harness";

static NSString *picture(NSString *digits) {
    return [@"spotify:image:ab67616d0000b273" stringByAppendingString:[[digits stringByPaddingToLength:24 withString:@"0" startingAtIndex:0] substringToIndex:24]];
}

static UIImage *solid(UIColor *color) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = 1;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(300, 300) format:format] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [color setFill];
        UIRectFill(CGRectMake(0, 0, 300, 300));
    }];
}

@interface SGRHarnessMixTrack : SPTPlayerTrack
@property(nonatomic, copy) NSString *UID;
@end
@implementation SGRHarnessMixTrack
@synthesize UID = _mixUID;
@end

@interface SGRHarnessFactsObserver : NSObject <SGPlayerStateObserver>
@property(nonatomic, copy) void (^refresh)(SPTPlayerState *);
@end
@implementation SGRHarnessFactsObserver
- (void)playerStateDidReport:(SPTPlayerState *)state { if (_refresh) _refresh(state); }
- (void)playerStateDidChange:(SPTPlayerState *)state {}
@end

@interface SGRHarnessReportSource : NSObject
@property(nonatomic) SPTPlayerState *snapshot;
@property(nonatomic, copy) dispatch_block_t onRead;
@end
@implementation SGRHarnessReportSource
- (SPTPlayerState *)state {
    if (_onRead) _onRead();
    return _snapshot;
}
@end
static SGRHarnessReportSource *sg_reportSource;

static SPTPlayerTrack *song(NSString *uri, NSString *title, NSString *image) {
    SPTPlayerTrack *track = [SGRHarnessMixTrack new];
    [track setValue:uri forKey:@"URI"];
    [track setValue:title forKey:@"trackTitle"];
    [track setValue:@"Retrine harness" forKey:@"artistName"];
    NSMutableDictionary *metadata = [@{@"title": title} mutableCopy];
    if (image) metadata[@"image_xlarge_url"] = image;
    [track setValue:metadata forKey:@"metadata"];
    return track;
}

// Where the song last reported stands now, by the same clock the live state runs on.
static double playing(void) {
    return SGPlayerState().position;
}

static SPTPlayerState *sampleState(SPTPlayerTrack *track, double position, double duration, NSArray *future, BOOL paused, NSString *context, double rate, double wall) {
    SGRHarnessLiveState *state = [SGRHarnessLiveState new];
    state.sgr_at = playbackTime();
    [state setValue:track forKey:@"track"];
    [state setValue:@(position) forKey:@"positionAsOfTimestamp"];
    [state setValue:isfinite(wall) ? [NSDate dateWithTimeIntervalSinceReferenceDate:wall] : nil forKey:@"timestamp"];
    [state setValue:@(rate) forKey:@"playbackSpeed"];
    [state setValue:@(paused) forKey:@"isPaused"];
    [state setValue:@YES forKey:@"isPlaying"];
    [state setValue:@(duration) forKey:@"duration"];
    [state setValue:future ?: @[] forKey:@"future"];
    [state setValue:context forKey:@"contextURI"];
    return state;
}

static void sample(SPTPlayerTrack *track, double position, double duration, NSArray *future, BOOL paused, NSString *context, double rate, double wall) {
    SPTPlayerState *state = sampleState(track, position, duration, future, paused, context, rate, wall);
    sg_reportSource.snapshot = state;
    SGRHarnessSourceReport(sg_reportSource, state, YES);
}

static void report(SPTPlayerTrack *track, double position, double duration, NSArray *future, BOOL paused, NSString *context) {
    sample(track, position, duration, future, paused, context, 1, SGRHarnessAdvanceWall(10));
}

static SGTransitionFacts *facts(NSString *from, NSString *to, SGTransitionKind kind, BOOL known, double outStart, double outEnd, double inStart, double inEnd) {
    return [SGTransitionFacts sgr_harnessFrom:from to:to kind:kind known:known outStart:outStart outEnd:outEnd inStart:inStart inEnd:inEnd];
}

static void setOption(NSString *key, BOOL on) {
    [NSUserDefaults.standardUserDefaults setBool:on forKey:key];
    [NSNotificationCenter.defaultCenter postNotificationName:SGAutoMixPlayerOptionsDidChangeNotification object:nil];
}

#pragma mark - checks and steps

dispatch_block_t SGRHarnessBeginCDMix(UIImage *incoming) {
    NSString *key = picture(@"cdcd");
    SPTPlayerTrack *a = song(@"spotify:track:harnessA", @"Sleeve A", picture(@"aaaa"));
    SPTPlayerTrack *b = song(@"spotify:track:coverB", @"Sleeve B", key);
    SGRHarnessSetMixTracks(@[a,b]);
    SGRHarnessServe(key, incoming);
    report(a, 14.2, 16, @[b], NO, kPlaylist);
    SGRHarnessSetTransition(facts(a.URI, b.URI, SGTransitionKindCrossfade, YES, 14, 16, 0, 2));
    setOption(SGKeyAutoMixArtwork, YES);
    return ^{
        sg_playbackTime += 15.9 - playing();
        report(b, 1.9, 200, @[], NO, kPlaylist);
        SGRHarnessSetTransition(nil);
        sg_playbackTime += 0.2;
    };
}

void SGRHarnessAdvanceCDMix(double seconds) { sg_playbackTime += seconds; }

static NSUInteger sg_right, sg_checks;

static void check(NSString *area, NSString *name, BOOL ok, NSString *detail) {
    sg_checks++;
    if (ok) sg_right++;
    NSLog(@"[harness] automix %@ %@: %@ -- %@", area, name, detail, ok ? @"ok" : @"WRONG");
    const char *guard = getenv("HARNESS_MUTATION_GUARD");
    if (!ok && guard && [[NSString stringWithFormat:@"%@ %@", area, name] isEqualToString:@(guard)]) HARNESS_FAIL(@"mutation detected");
}

static NSMutableArray<NSArray *> *sg_steps;

@interface SGRHarnessFrameStep : NSObject
@property (nonatomic, copy) dispatch_block_t action;
@property (nonatomic) NSUInteger frames;
@property (nonatomic, copy) BOOL (^ready)(void);
@property (nonatomic, copy) NSString *precondition;
@property (nonatomic) CFTimeInterval deadline;
@end
@implementation SGRHarnessFrameStep
- (void)frame:(CADisplayLink *)link {
    // The second callback follows a complete frame regardless of display-link callback order.
    if (++self.frames < 2) return;
    if (self.ready && !self.ready()) {
        if (CACurrentMediaTime() >= self.deadline) {
            [link invalidate];
            HARNESS_FAIL(@"automix precondition timed out: %@", self.precondition);
        }
        return;
    }
    [link invalidate];
    self.action();
}
@end

static void stepOnFrame(dispatch_block_t block) {
    [sg_steps addObject:@[[block copy]]];
}

static void stepUntil(NSString *precondition, BOOL (^ready)(void), dispatch_block_t block) {
    [sg_steps addObject:@[[block copy], [ready copy], precondition]];
}

static void backgroundCommand(dispatch_block_t action) {
    dispatch_semaphore_t queued = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ action(); dispatch_semaphore_signal(queued); });
    if (dispatch_semaphore_wait(queued, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC))) HARNESS_FAIL(@"background callback did not return");
}

static void sharedReports(SPTPlayerTrack *a, SPTPlayerTrack *b, SPTPlayerTrack *c) {
    SPTPlayerState *(^state)(SPTPlayerTrack *, double) = ^(SPTPlayerTrack *track, double wall) {
        return sampleState(track, 1, 16, @[track == a ? b : c], NO, kPlaylist, 1, wall);
    };
    SGRHarnessReportSource *source = [SGRHarnessReportSource new];
    NSObject *unavailable = [NSObject new];
    SPTPlayerState *a19 = state(a, 19), *b20 = state(b, 20), *bRead = state(b, 20);
    SPTPlayerState *a3700 = state(a, 3700), *b100 = state(b, 100), *a101 = state(a, 101);
    NSMutableArray *trace = [NSMutableArray array], *pending = [NSMutableArray array];
    SGRHarnessFactsObserver *observer = [SGRHarnessFactsObserver new];
    observer.refresh = ^(SPTPlayerState *s) {
        [trace addObject:s];
        SGRHarnessSetTransition(facts(SGURIString(s.track.URI), SGURIString(((SPTPlayerTrack *)s.future.firstObject).URI),
                                      SGTransitionKindCrossfade, YES, 14, 16, 0, 2));
    };
    void (^expect)(NSString *, NSArray *, SPTPlayerState *) = ^(NSString *name, NSArray *published, SPTPlayerState *last) {
        check(@"reports", name, [trace isEqual:published] && SGPlayerState() == last &&
              [SGAutoMixCurrentTransition().fromURI isEqual:SGURIString(last.track.URI)] &&
              [SGAutoMixCurrentTransition().toURI isEqual:SGURIString(((SPTPlayerTrack *)last.future.firstObject).URI)],
              [NSString stringWithFormat:@"%lu publications, current %@", (unsigned long)trace.count, last.track.URI]);
        [trace removeAllObjects];
    };
    void (^drain)(NSUInteger) = ^(NSUInteger i) {
        dispatch_block_t apply = pending[i];
        [pending removeObjectAtIndex:i];
        apply();
    };
    stepOnFrame(^{
        SGAddPlayerStateObserver(observer);
        SGRHarnessDeferReports(^(dispatch_block_t apply) { [pending addObject:[apply copy]]; });
        SGRHarnessSourceReport(source, @"invalid", YES);
        SGRHarnessSourceReport(unavailable, a3700, NO);
        backgroundCommand(^{ SGRHarnessSourceReport(unavailable, a3700, NO); });
        SGRHarnessSourceReport(source, b100, YES);
        drain(0);
        expect(@"platform takeover discards queued fallback", @[a3700,b100], b100);
        SGRHarnessSourceReport(unavailable, b100, YES);
        SGRHarnessSourceReport(unavailable, a19, YES);
        expect(@"unavailable player falls back to newer ingress on rollback", @[b100,a19], a19);
        SGRHarnessSourceReport(source, b100, YES);
        expect(@"replacement player starts a fresh domain", @[b100], b100);
        source.snapshot = b100;
        backgroundCommand(^{ SGRHarnessSourceReport(source, a3700, YES); });
        SPTPlayerState *reset = state(b, 100);
        SGRHarnessSourceReport(source, reset, YES);
        drain(0);
        expect(@"pre-reset high stamp cannot undo the authoritative clock", @[reset,b100], b100);
        SGRHarnessSourceReport(source, a19, YES);
        source.snapshot = a19;
        SGRHarnessSourceReport(source, a19, YES);
        expect(@"snapshot permits a genuine backward return", @[a19], a19);
        backgroundCommand(^{ SGRHarnessSourceReport(source, a19, YES); });
        SGRHarnessSourceReport(source, b20, YES);
        drain(0);
        expect(@"overtaken older A publishes nothing", @[b20], b20);
        source.snapshot = b20;
        SGRHarnessSourceReport(source, a19, YES);
        expect(@"late stale A publishes nothing", @[], b20);

        // An older ticket has the later stamp; neither callback is the actual snapshot.
        source.snapshot = a19;
        SGRHarnessSourceReport(source, a19, YES);
        expect(@"backward return reaches every observer", @[a19], a19);
        backgroundCommand(^{ SGRHarnessSourceReport(source, b20, YES); });
        SGRHarnessSourceReport(source, state(a,19), YES);
        SPTPlayerState *mainA = SGPlayerState();
        backgroundCommand(^{ SGRHarnessSourceReport(source, a3700, YES); });
        source.snapshot = bRead;
        __weak SGRHarnessReportSource *weakSource = source;
        source.onRead = ^{ backgroundCommand(^{ SGRHarnessSourceReport(weakSource, a101, YES); }); };
        drain(0);
        source.onRead = nil;
        expect(@"conflict publishes the snapshot not the winning callback", @[mainA,bRead], bRead);
        drain(0);
        expect(@"fence suppresses outstanding reports", @[], bRead);
        drain(0);
        expect(@"report entering during snapshot read survives", @[a101], a101);

        SPTPlayerState *equal = state(b,101), *missing = state(a,NAN);
        backgroundCommand(^{ SGRHarnessSourceReport(source, a101, YES); });
        backgroundCommand(^{ SGRHarnessSourceReport(source, equal, YES); });
        drain(1); drain(0);
        expect(@"equal stamps from two background callers follow ingress", @[equal], equal);
        backgroundCommand(^{ SGRHarnessSourceReport(source, equal, YES); });
        SGRHarnessSourceReport(source, missing, YES);
        drain(0);
        expect(@"missing stamp follows ingress", @[missing], missing);
        SGRHarnessSourceReport(source, a19, YES);
        expect(@"finite stamp following missing does not use the old wall", @[a19], a19);
        backgroundCommand(^{ SGRHarnessSourceReport(source, a3700, YES); });
        SGRHarnessSourceReport(unavailable, b100, YES);
        drain(0);
        expect(@"old player cannot publish after replacement", @[b100], b100);
        SGRHarnessPlatformCallback(source, a3700, ^{
            SGRHarnessSourceReport(unavailable, b20, YES);
        });
        expect(@"replacement during the original callback keeps platform authority", @[b20], b20);
        SGRHarnessSourceReport(source, b100, YES);
        source.snapshot = nil;
        SGRHarnessSourceReport(source, a19, YES);
        expect(@"invalid snapshot falls back to ingress", @[b100,a19], a19);
        SGRHarnessDeferReports(nil);
        observer.refresh = nil;
        SGRHarnessSetTransition(nil);
    });
}

static void runSteps(void) {
    if (!sg_steps.count) return;
    NSArray *next = sg_steps.firstObject;
    [sg_steps removeObjectAtIndex:0];
    SGRHarnessFrameStep *frame = [SGRHarnessFrameStep new];
    if (next.count == 3) {
        const NSTimeInterval preconditionDeadlineSeconds = 45;
        frame.ready = next[1];
        frame.precondition = next[2];
        frame.deadline = CACurrentMediaTime() + preconditionDeadlineSeconds;
    }
    frame.action = ^{
        ((dispatch_block_t)next[0])();
        runSteps();
    };
    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:frame selector:@selector(frame:)];
    [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

static NSArray<UIView *> *viewsOf(UIView *root, NSString *className) {
    NSMutableArray<UIView *> *found = [NSMutableArray array];
    if ([NSStringFromClass(root.class) isEqualToString:className]) [found addObject:root];
    for (UIView *sub in root.subviews) [found addObjectsFromArray:viewsOf(sub, className)];
    return found;
}

static NSArray<UILabel *> *labelsIn(UIView *root) {
    NSMutableArray<UILabel *> *found = [NSMutableArray array];
    for (UIView *sub in root.subviews) {
        if ([sub isKindOfClass:UILabel.class]) [found addObject:(UILabel *)sub];
        [found addObjectsFromArray:labelsIn(sub)];
    }
    return found;
}

static CAShapeLayer *layerNamed(CALayer *root, NSString *name) {
    if ([root.name isEqualToString:name] && [root isKindOfClass:CAShapeLayer.class]) return (CAShapeLayer *)root;
    for (CALayer *sub in root.sublayers) {
        CAShapeLayer *found = layerNamed(sub, name);
        if (found) return found;
    }
    return nil;
}

static void collectPoint(void *info, const CGPathElement *element) {
    NSMutableArray<NSValue *> *points = (__bridge NSMutableArray<NSValue *> *)info;
    if (element->type == kCGPathElementMoveToPoint || element->type == kCGPathElementAddLineToPoint) {
        [points addObject:[NSValue valueWithCGPoint:element->points[0]]];
    }
}

static NSArray<NSValue *> *pointsOf(CAShapeLayer *layer) {
    NSMutableArray<NSValue *> *points = [NSMutableArray array];
    if (layer.path) CGPathApply(layer.path, (__bridge void *)points, collectPoint);
    return points;
}

// Each element of a path as [kind, end] or, for a curve, ["curve", end, the corner it rounds (its control point)].
static void collectElement(void *info, const CGPathElement *element) {
    NSMutableArray<NSArray *> *elements = (__bridge NSMutableArray<NSArray *> *)info;
    NSValue *(^point)(int) = ^NSValue *(int i) { return [NSValue valueWithCGPoint:element->points[i]]; };
    switch (element->type) {
        case kCGPathElementMoveToPoint: [elements addObject:@[@"move", point(0)]]; break;
        case kCGPathElementAddLineToPoint: [elements addObject:@[@"line", point(0)]]; break;
        case kCGPathElementAddQuadCurveToPoint: [elements addObject:@[@"curve", point(1), point(0)]]; break;
        case kCGPathElementAddCurveToPoint: [elements addObject:@[@"curve", point(2), point(1)]]; break;
        case kCGPathElementCloseSubpath: break;
    }
}

static NSArray<NSArray *> *elementsOf(CAShapeLayer *layer) {
    NSMutableArray<NSArray *> *elements = [NSMutableArray array];
    if (layer.path) CGPathApply(layer.path, (__bridge void *)elements, collectElement);
    return elements;
}

// The incoming curve read from its path, in seconds of the plot (`seconds` turns an x into them). Its corners are
// where it turns: its start, each rounded corner's own corner, and the end of each straight segment not rounded
// into the next. From them: where it starts, where it first reaches the top, its steps straight up (each on a beat
// or not) and its sloped segments. Sharp counts the corners where a straight segment turns square into another.
typedef struct {
    double from, to;
    NSUInteger steps, slopes, sharp;
    BOOL onBeats;
} SGRRise;

static BOOL square(CGPoint a, CGPoint b, CGPoint c) {
    BOOL firstAcross = fabs(b.y - a.y) < 0.01 && fabs(b.x - a.x) >= 0.01, firstUp = fabs(b.x - a.x) < 0.01 && fabs(b.y - a.y) >= 0.01;
    BOOL thenAcross = fabs(c.y - b.y) < 0.01 && fabs(c.x - b.x) >= 0.01, thenUp = fabs(c.x - b.x) < 0.01 && fabs(c.y - b.y) >= 0.01;
    return (firstAcross && thenUp) || (firstUp && thenAcross);
}

static SGRRise riseOf(CAShapeLayer *layer, double (^seconds)(CGFloat)) {
    NSArray<NSArray *> *elements = elementsOf(layer);
    NSMutableArray<NSValue *> *corners = [NSMutableArray array];
    SGRRise rise = {0, -1, 0, 0, 0, YES};
    for (NSUInteger i = 0; i < elements.count; i++) {
        NSArray *element = elements[i], *next = i + 1 < elements.count ? elements[i + 1] : nil;
        if ([element[0] isEqualToString:@"curve"]) [corners addObject:element[2]];
        else if (![next[0] isEqualToString:@"curve"]) [corners addObject:element[1]];
        if ([element[0] isEqualToString:@"line"] && [next[0] isEqualToString:@"line"] && i > 0
            && square([elements[i - 1][1] CGPointValue], [element[1] CGPointValue], [next[1] CGPointValue])) rise.sharp++;
    }
    if (!corners.count) return rise;
    CGFloat top = CGFLOAT_MAX;
    for (NSValue *corner in corners) top = MIN(top, corner.CGPointValue.y);
    rise.from = seconds(corners.firstObject.CGPointValue.x);
    for (NSUInteger i = 0; i < corners.count; i++) {
        CGPoint corner = corners[i].CGPointValue;
        if (rise.to < 0 && corner.y <= top + 0.01) rise.to = seconds(corner.x);
        if (!i) continue;
        CGPoint before = corners[i - 1].CGPointValue;
        BOOL across = fabs(corner.y - before.y) < 0.01, up = fabs(corner.x - before.x) < 0.01 && !across;
        if (up) {
            rise.steps++;
            double at = seconds(corner.x);
            rise.onBeats = rise.onBeats && fabs(at * 2 - round(at * 2)) < 0.01;
        } else if (!across) {
            rise.slopes++;
        }
    }
    return rise;
}

static void imageColorAt(UIImage *image, CGPoint point, CGFloat rgb[3]) {
    CGImageRef pixel = CGImageCreateWithImageInRect(image.CGImage, CGRectMake(point.x, point.y, 1, 1));
    uint8_t px[4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(px, 1, 1, 8, 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(context, CGRectMake(0, 0, 1, 1), pixel);
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    CGImageRelease(pixel);
    for (int i = 0; i < 3; i++) rgb[i] = px[i] / 255.0;
}

static void colorAt(UIWindow *window, CGPoint point, CGFloat rgb[3]) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 1;
    UIImage *shot = [[[UIGraphicsImageRenderer alloc] initWithSize:window.bounds.size format:format] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [window drawViewHierarchyInRect:window.bounds afterScreenUpdates:YES];
    }];
    imageColorAt(shot, point, rgb);
}

#pragma mark - the app made to report inactive

static BOOL sg_inactive;

static void reportInactiveWhenAsked(void) {
    Method method = class_getInstanceMethod(UIApplication.class, @selector(applicationState));
    UIApplicationState (*original)(id, SEL) = (UIApplicationState (*)(id, SEL))method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^UIApplicationState(UIApplication *app) {
        return sg_inactive ? UIApplicationStateInactive : original(app, @selector(applicationState));
    }));
}

extern void SGRHarnessSetReduceMotion(BOOL reduced);

#pragma mark - layouts and band moves, counted

// The layout passes a check asks for, one per slider each, and what more the facts' change, a pair's one insertion
// and main.m's once-a-second layout of the units may add to them.
static const NSUInteger kLayoutPasses = 5, kLayoutSlack = 3;
// A slider laid out this often since its count began is in a loop: the count goes on, but the slider's hook is no
// longer called, so the loop ends and the check can say so instead of the run hanging.
static const NSUInteger kLayoutBreaker = 200;
static NSMapTable<UIView *, NSNumber *> *sg_layouts;  // each progress slider's layoutSubviews since the count began
static NSMapTable<UIView *, NSNumber *> *sg_moves;    // each band's moves to a superview over its life

static NSUInteger countOf(NSMapTable<UIView *, NSNumber *> *table, UIView *view) {
    return [table objectForKey:view].unsignedIntegerValue;
}

static void countLayoutsAndMoves(Class sliderClass) {
    sg_layouts = [NSMapTable weakToStrongObjectsMapTable];
    sg_moves = [NSMapTable weakToStrongObjectsMapTable];
    Method layout = class_getInstanceMethod(sliderClass, @selector(layoutSubviews));
    void (*hooked)(id, SEL) = (void (*)(id, SEL))method_getImplementation(layout);
    void (*plain)(id, SEL) = (void (*)(id, SEL))class_getMethodImplementation(UISlider.class, @selector(layoutSubviews));
    method_setImplementation(layout, imp_implementationWithBlock(^(UIView *me) {
        NSUInteger count = countOf(sg_layouts, me) + 1;
        [sg_layouts setObject:@(count) forKey:me];
        (count > kLayoutBreaker ? plain : hooked)(me, @selector(layoutSubviews));
    }));
    void (*moved)(id, SEL) = (void (*)(id, SEL))class_getMethodImplementation(UIView.class, @selector(didMoveToSuperview));
    class_addMethod(NSClassFromString(@"SGRMixBand"), @selector(didMoveToSuperview), imp_implementationWithBlock(^(UIView *me) {
        [sg_moves setObject:@(countOf(sg_moves, me) + 1) forKey:me];
        moved(me, @selector(didMoveToSuperview));
    }), "v@:");
}

#pragma mark - the scenario

void SGRHarnessRunAutoMix(UIWindow *window, UIViewController *durationUnit, UIView *initialTilt, UIViewController *background) {
    sg_scriptedClock = YES;
    setOption(SGKeyAutoMixShowIndicator, NO);
    __block UIView *tilt = initialTilt;
    sg_steps = [NSMutableArray array];
    reportInactiveWhenAsked();
    Class sliderClass = NSClassFromString(@"_TtCO17NowPlaying_ECMKit11ProgressBar6Slider");
    countLayoutsAndMoves(sliderClass);
    NSString *const P = @"progress", *const Q = @"queue", *const D = @"preview", *const A = @"artwork";

    // The duration unit's slider, as the seek scenario makes it.
    UIView *unit = durationUnit.view;
    CGFloat W = unit.bounds.size.width;
    UISlider *slider = [[sliderClass alloc] initWithFrame:CGRectMake(24, 0, W - 48, 20)];
    [slider setThumbImage:[UIImage new] forState:UIControlStateNormal];
    slider.accessibilityIdentifier = @"SPTNowPlayingSliderV2";
    // The tree's drawn bar gives way to the slider, which Spotify moves as the song plays (here by hand).
    for (UIView *drawn in unit.subviews) drawn.hidden = YES;
    [unit addSubview:slider];
    [durationUnit viewDidLayoutSubviews];
    // The phone's other two (.mixdog/review-shots/phone-v100/trees/player-sliders-annotated.txt), of the same class and
    // identifier on the same player: the now playing bar's under its hidden bar, and the sticky header's under its
    // hidden stack at the top of the player.
    CGFloat screenWidth = window.bounds.size.width;
    UIView *barHost = [[UIView alloc] initWithFrame:CGRectMake(0, window.bounds.size.height - 147, screenWidth, 64)];
    barHost.hidden = YES;
    UISlider *barSlider = [[sliderClass alloc] initWithFrame:CGRectMake(6, 48, screenWidth - 12, 14)];
    barSlider.accessibilityIdentifier = @"SPTNowPlayingSliderV2";
    [barHost addSubview:barSlider];
    [window addSubview:barHost];
    UIView *stickyHost = [[UIView alloc] initWithFrame:CGRectMake(0, 47, screenWidth, 70)];
    stickyHost.hidden = YES;
    UISlider *stickySlider = [[sliderClass alloc] initWithFrame:CGRectMake(-2, 56, screenWidth + 4, 14)];
    stickySlider.accessibilityIdentifier = @"SPTNowPlayingSliderV2";
    [stickyHost addSubview:stickySlider];
    [window.rootViewController.view addSubview:stickyHost];
    NSArray<UISlider *> *sliders = @[slider, barSlider, stickySlider];

    SPTPlayerTrack *a = song(@"spotify:track:mixA", @"Loose Canon", picture(@"a1a1")), *b = song(@"spotify:track:mixB", @"Low Tide", picture(@"b2b2"));
    SPTPlayerTrack *c = song(@"spotify:track:mixC", @"Third Song", picture(@"c3c3")), *x = song(@"spotify:track:mixX", @"Someone Else", nil);
    SPTPlayerTrack *d = song(@"spotify:track:mixD", @"Fourth Song", picture(@"d4d4"));
    SGRHarnessSetMixTracks(@[a,b,c,d]);
    NSString *fromAlbum = @"spotify:album:0000000000000000000001";
    NSString *toAlbum = @"spotify:album:0000000000000000000002";
    [a setValue:@{@"album_uri":fromAlbum, @"image_xlarge_url":picture(@"a1a1")} forKey:@"metadata"];
    [b setValue:@{@"album_uri":toAlbum, @"image_xlarge_url":picture(@"b2b2")} forKey:@"metadata"];
    sg_reportSource = [SGRHarnessReportSource new];
    sharedReports(a,b,c);
    SGRHarnessServe(picture(@"a1a1"), solid(UIColor.redColor));
    SGRHarnessServe(picture(@"b2b2"), solid(UIColor.greenColor));
    SGRHarnessServe(picture(@"c3c3"), solid(UIColor.blueColor));
    SGRHarnessSetSpotifySettings((SGTransitionSettings){NO, YES, 5000});

    NSArray<UIView *> *(^bands)(void) = ^NSArray<UIView *> *{
        NSMutableArray<UIView *> *shown = [NSMutableArray array];
        for (UIView *band in viewsOf(slider, @"SGRMixBand")) if (!band.hidden) [shown addObject:band];
        return shown;
    };
    void (^layOut)(void) = ^{
        [slider setNeedsLayout];
        [slider layoutIfNeeded];
    };
    CGFloat (^knobAt)(double) = ^CGFloat(double share) {
        CGRect bounds = slider.bounds;
        return CGRectGetMidX([slider thumbRectForBounds:bounds trackRect:[slider trackRectForBounds:bounds] value:(float)share]);
    };
    CGRect (^track)(void) = ^CGRect { return [slider trackRectForBounds:slider.bounds]; };
    NSString *(^frames)(void) = ^NSString *{
        NSMutableArray *list = [NSMutableArray array];
        for (UIView *band in bands()) [list addObject:NSStringFromCGRect(band.frame)];
        return list.count ? [list componentsJoinedByString:@", "] : @"none";
    };
    // The band's look: the track's own thickness, a faint white, and rounded only at the end `caps` names (0 none,
    // -1 the bar's start, 1 the bar's end), as round as the bar's cap.
    BOOL (^flat)(UIView *, NSInteger) = ^BOOL(UIView *band, NSInteger caps) {
        CGFloat white = 0, alpha = 0;
        [band.backgroundColor getWhite:&white alpha:&alpha];
        CACornerMask start = kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner, end = kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner;
        CACornerMask mask = caps < 0 ? start : caps > 0 ? end : 0;
        CGFloat radius = caps ? track().size.height / 2 : 0;
        BOOL rounded = caps ? band.layer.maskedCorners == mask && fabs(band.layer.cornerRadius - radius) < 0.01 : band.layer.cornerRadius == 0;
        return fabs(band.frame.size.height - track().size.height) < 0.01 && fabs(CGRectGetMinY(band.frame) - CGRectGetMinY(track())) < 0.01
            && white == 1 && alpha >= 0.18 && alpha <= 0.22 && rounded;
    };
    NSString *(^bandLook)(UIView *) = ^NSString *(UIView *band) {
        CGFloat white = 0, alpha = 0;
        [band.backgroundColor getWhite:&white alpha:&alpha];
        return [NSString stringWithFormat:@"height %.1f on a %.1f track, white %.2f alpha %.2f, corners %lu radius %.1f", band.frame.size.height,
                track().size.height, white, alpha, (unsigned long)band.layer.maskedCorners, band.layer.cornerRadius];
    };

    #pragma mark progress

    // The facts measured on the phone for a Crossfade of 5 s: [177.609, 182.609] -> [0, 5].
    SGTransitionFacts *measured = facts(@"spotify:track:mixA", @"spotify:track:mixB", SGTransitionKindCrossfade, YES, 177.609, 182.609, 0, 5);
    stepOnFrame(^{
        report(a, 60, 182.609, @[b, c], NO, kPlaylist);
        slider.value = 60 / 182.609;
        SGRHarnessSetTransition(measured);
        layOut();
        check(P, @"option off", bands().count == 0, [NSString stringWithFormat:@"the options at their standard: bands %@", frames()]);
        for (NSString *key in @[SGKeyAutoMixShowProgress, SGKeyAutoMixShowQueue, SGKeyAutoMixArtwork]) setOption(key, YES);
    });
    __block CGRect knownFrame;
    stepOnFrame(^{
        layOut();
        NSArray<UIView *> *shown = bands();
        UIView *band = shown.firstObject;
        CGFloat start = knobAt(177.609 / 182.609), end = CGRectGetMaxX(track());
        NSUInteger index = band ? [slider.subviews indexOfObject:band] : NSNotFound;
        BOOL behind = index != NSNotFound;
        for (NSUInteger i = 0; behind && i < index; i++) behind = [NSStringFromClass(slider.subviews[i].class) isEqualToString:@"SGRMixBand"];
        knownFrame = band.frame;
        check(P, @"a known window", shown.count == 1 && fabs(CGRectGetMinX(band.frame) - start) < 0.5 && fabs(CGRectGetMaxX(band.frame) - end) < 0.5
              && behind,
              [NSString stringWithFormat:@"%@, from the knob at 177.609 s (%.1f) to the bar's end (%.1f), behind every part of the slider %d", frames(), start, end, behind]);
        check(P, @"a flat, faint segment capped at the bar's end", band && flat(band, 1), bandLook(band));
        slider.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
        layOut();
        check(P, @"reversed travel ends on the left", fabs(CGRectGetMinX(band.frame) - CGRectGetMinX(track())) < 0.5 &&
              fabs(CGRectGetMaxX(band.frame) - (CGRectGetMinX(track()) + track().size.width * 5 / 182.609)) < 0.5 &&
              flat(band, -1), frames());
        [slider beginTrackingWithTouch:[UITouch new] withEvent:nil];
        layOut();
        CGFloat held = CGRectGetMaxX(band.frame);
        [slider endTrackingWithTouch:[UITouch new] withEvent:nil];
        layOut();
        CGFloat split = CGRectGetMinX(track()) + track().size.width * 5 / 182.609;
        check(P, @"holding and releasing preserves the painted split", fabs(held - split) < 0.5 &&
              fabs(CGRectGetMaxX(band.frame) - split) < 0.5, [NSString stringWithFormat:@"held %.2f, released %@",held,frames()]);
        slider.semanticContentAttribute = UISemanticContentAttributeUnspecified;
        layOut();
    });
    stepOnFrame(^{
        report(a, 150, 182.609, @[b, c], NO, kPlaylist);
        slider.value = 150 / 182.609;
        layOut();
        check(P, @"a seek inside the song", bands().count == 1 && CGRectEqualToRect(bands().firstObject.frame, knownFrame),
              [NSString stringWithFormat:@"after a seek to 150 s: %@", frames()]);
        SGRHarnessSetTransition(facts(@"spotify:track:mixA", @"spotify:track:mixB", SGTransitionKindCrossfade, YES, 170, 175, 0, 5));
        layOut();
        check(P, @"a window short of the end is square at both ends", bands().count == 1 && flat(bands().firstObject, 0), bandLook(bands().firstObject));
        SGRHarnessSetTransition(facts(@"spotify:track:mixA", @"spotify:track:mixB", SGTransitionKindSpotifyAutomix, NO, 100, 110, 0, 5));
        layOut();
        check(P, @"unknown times draw nothing", bands().count == 0, [NSString stringWithFormat:@"Spotify AutoMix with timesKnown NO (times 100 to 110 left in): %@", frames()]);
        SGRHarnessSetTransition(facts(@"spotify:track:mixA", @"spotify:track:mixB", SGTransitionKindCrossfade, YES, 182, 177, 0, 5));
        layOut();
        check(P, @"an inverted window draws nothing", bands().count == 0, [NSString stringWithFormat:@"182 to 177 s: %@", frames()]);
        SGRHarnessSetTransition(nil);
        layOut();
        check(P, @"no facts draw nothing", bands().count == 0, frames());
    });
    stepOnFrame(^{
        // The blend: the song plays into its window, then the next one comes and the facts move on to it.
        report(a, 180, 182.609, @[b, c], NO, kPlaylist);
        SGRHarnessSetTransition(measured);
        report(b, 0.3, 200, @[c], NO, kPlaylist);
        SGRHarnessSetTransition(nil);
        layOut();
        UIView *band = bands().firstObject;
        CGFloat start = CGRectGetMinX(track()), end = knobAt(5.0 / 200);
        check(P, @"the next song's incoming window", bands().count == 1 && fabs(CGRectGetMinX(band.frame) - start) < 0.5 && fabs(CGRectGetMaxX(band.frame) - end) < 0.5
              && flat(band, -1), [NSString stringWithFormat:@"%@, from the bar's start (%.1f) to the knob at 5 s (%.1f); %@", frames(), start, end, bandLook(band)]);
        report(b, 7, 200, @[c], NO, kPlaylist);
        layOut();
        check(P, @"gone once playback passes it", bands().count == 0, [NSString stringWithFormat:@"at 7 s: %@", frames()]);
        // A skip to the next song in the middle of the first is no blend.
        report(a, 60, 182.609, @[b, c], NO, kPlaylist);
        SGRHarnessSetTransition(measured);
        report(b, 0.3, 200, @[c], NO, kPlaylist);
        SGRHarnessSetTransition(nil);
        layOut();
        check(P, @"a skip shows no incoming window", bands().count == 0, [NSString stringWithFormat:@"skipped at 60 s: %@", frames()]);
    });
    // The phone's hang: the three sliders, one shown, laid out again and again around a change of facts with known
    // times, then left to the run loop for half a second. Each slider is laid out only for the passes asked and what
    // the change adds, each band goes into its slider once and stays there, and only a shown slider has bands.
    NSArray<UIView *> *(^bandsIn)(UISlider *, BOOL) = ^NSArray<UIView *> *(UISlider *owner, BOOL shownOnly) {
        NSMutableArray<UIView *> *found = [NSMutableArray array];
        for (UIView *band in viewsOf(owner, @"SGRMixBand")) if (!shownOnly || !band.hidden) [found addObject:band];
        return found;
    };
    void (^passes)(void) = ^{
        for (NSUInteger i = 0; i < kLayoutPasses; i++) {
            for (UISlider *each in sliders) {
                [each setNeedsLayout];
                [each layoutIfNeeded];
            }
        }
    };
    BOOL (^settled)(void) = ^BOOL {
        for (UISlider *each in sliders) if (countOf(sg_layouts, each) > kLayoutPasses + kLayoutSlack) return NO;
        for (UIView *band in sg_moves.keyEnumerator) if (countOf(sg_moves, band) > 1) return NO;
        return YES;
    };
    NSString *(^layoutsSaid)(void) = ^NSString *{
        NSMutableArray<NSString *> *moves = [NSMutableArray array];
        for (UIView *band in sg_moves.keyEnumerator) [moves addObject:@(countOf(sg_moves, band)).stringValue];
        return [NSString stringWithFormat:@"layouts: player %lu, bar %lu, sticky %lu (at most %lu each); band moves %@ (at most 1 each)",
                (unsigned long)countOf(sg_layouts, slider), (unsigned long)countOf(sg_layouts, barSlider), (unsigned long)countOf(sg_layouts, stickySlider),
                (unsigned long)(kLayoutPasses + kLayoutSlack), [moves componentsJoinedByString:@" "]];
    };
    // A band of `owner`'s over the outgoing window of `measured`, placed by that slider's own bounds.
    BOOL (^ownWindow)(UISlider *) = ^BOOL(UISlider *owner) {
        NSArray<UIView *> *shown = bandsIn(owner, YES);
        CGRect bounds = owner.bounds, bar = [owner trackRectForBounds:bounds];
        CGFloat start = CGRectGetMidX([owner thumbRectForBounds:bounds trackRect:bar value:(float)(177.609 / 182.609)]);
        return shown.count == 1 && shown.firstObject.superview == owner && fabs(CGRectGetMinX(shown.firstObject.frame) - start) < 0.5
            && fabs(CGRectGetMaxX(shown.firstObject.frame) - CGRectGetMaxX(bar)) < 0.5;
    };
    stepOnFrame(^{
        [sg_layouts removeAllObjects];
        report(a, 60, 182.609, @[b, c], NO, kPlaylist);
        SGRHarnessSetTransition(measured);
        passes();
    });
    // Allow more unsolicited layout passes than the slack before judging a loop.
    for (NSUInteger i = 0; i <= kLayoutSlack; ++i) stepOnFrame(^{});
    stepOnFrame(^{
        check(P, @"three sliders, one shown: layout settles", settled(), layoutsSaid());
        check(P, @"hidden sliders do nothing", ownWindow(slider) && bandsIn(barSlider, NO).count == 0 && bandsIn(stickySlider, NO).count == 0,
              [NSString stringWithFormat:@"player %@; bands made in the bar's %lu, the sticky header's %lu", frames(),
               (unsigned long)bandsIn(barSlider, NO).count, (unsigned long)bandsIn(stickySlider, NO).count]);
    });
    // The sticky header shown while the player's slider stays in place: two sliders shown at once, each with its own.
    stepOnFrame(^{
        [sg_layouts removeAllObjects];
        stickyHost.hidden = NO;
        SGRHarnessSetTransition(facts(@"spotify:track:mixA", @"spotify:track:mixB", SGTransitionKindCrossfade, YES, 177.609, 182.609, 0, 5));
        passes();
    });
    for (NSUInteger i = 0; i <= kLayoutSlack; ++i) stepOnFrame(^{});
    stepOnFrame(^{
        check(P, @"two sliders shown: each its own bands, layout settles", settled() && ownWindow(slider) && ownWindow(stickySlider),
              [NSString stringWithFormat:@"%@; the player's %@, the sticky header's %@", layoutsSaid(), frames(),
               bandsIn(stickySlider, YES).count ? NSStringFromCGRect(bandsIn(stickySlider, YES).firstObject.frame) : @"none"]);
        barHost.hidden = NO;
        for (UISlider *other in @[stickySlider, barSlider]) {
            other.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
            [other setNeedsLayout];
            [other layoutIfNeeded];
            UIView *band = bandsIn(other, YES).firstObject;
            CGRect rail = [other trackRectForBounds:other.bounds];
            check(P, @"an unmarked band keeps its physical end", band && fabs(CGRectGetMaxX(band.frame) - CGRectGetMaxX(rail)) < 0.5 &&
                  band.layer.maskedCorners == (kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner), NSStringFromCGRect(band.frame));
        }
        barHost.hidden = YES;
    });
    stepOnFrame(^{
        stickyHost.hidden = YES;
        [stickySlider setNeedsLayout];
        SGRHarnessSetTransition(nil);
    });

    #pragma mark queue

    __block UITableViewController *queue;
    UIView *(^blendLine)(void) = ^UIView *{
        UIView *header = [queue tableView:queue.tableView viewForHeaderInSection:2];
        UIView *line = viewsOf(header, @"SGRQueueBlendView").firstObject;
        return line.hidden ? nil : line;
    };
    NSString *(^blendText)(void) = ^NSString *{ return labelsIn(blendLine()).firstObject.text; };
    stepOnFrame(^{
        SGRHarnessSetSpotifySettings((SGTransitionSettings){NO, YES, 6000});
        report(a, 60, 182.609, @[b, c], NO, kPlaylist);
        SGRHarnessSetTransition(facts(@"spotify:track:mixA", @"spotify:track:mixB", SGTransitionKindCrossfade, YES, 176.609, 182.609, 0, 6));
        [SGPlayerState() setValue:@[x] forKey:@"reverse"];
        SGRPlayerShowQueue(tilt, NO);
    });
    stepUntil(@"Up Next sheet presented", ^BOOL {
        UIViewController *sheet = window.rootViewController.presentedViewController;
        return sheet.view.window && !sheet.transitionCoordinator;
    }, ^{
        UINavigationController *sheet = (UINavigationController *)window.rootViewController.presentedViewController;
        queue = [sheet isKindOfClass:UINavigationController.class] ? (UITableViewController *)sheet.topViewController : nil;
        UIView *line = blendLine();
        UIView *upNextHeader = [queue tableView:queue.tableView viewForHeaderInSection:2];
        check(Q, @"transition belongs to Up Next after History and current",
              [queue.tableView numberOfRowsInSection:0] == 1 &&
              [line isDescendantOfView:upNextHeader] &&
              !queue.tableView.tableHeaderView &&
              CGRectGetMinY([upNextHeader convertRect:upNextHeader.bounds toView:queue.tableView]) >= CGRectGetMaxY([queue.tableView rectForSection:1]),
              @"History, Now Playing, then Up Next with its transition");
        BOOL glyph = NO;
        for (UIView *view in viewsOf(line, @"UIImageView")) glyph = glyph || ((UIImageView *)view).image.isSymbolImage;
        check(Q, @"Crossfade with its length", [blendText() isEqualToString:@"Crossfade, 6 s"] && [line.accessibilityLabel isEqualToString:@"Crossfade, 6 s"]
              && line.isAccessibilityElement && glyph,
              [NSString stringWithFormat:@"line \"%@\", read out \"%@\", glyph %d", blendText(), line.accessibilityLabel, glyph]);
        // A quiet note, not a control: the secondary label's white (65 %, 80 % with Increase Contrast) for both the
        // glyph and the text, at the footnote size in the regular weight.
        UILabel *text = labelsIn(line).firstObject;
        UIImageView *mark = (UIImageView *)viewsOf(line, @"UIImageView").firstObject;
        CGFloat textWhite = 0, textAlpha = 0, markWhite = 0, markAlpha = 0;
        BOOL grey = [text.textColor getWhite:&textWhite alpha:&textAlpha] && [mark.tintColor getWhite:&markWhite alpha:&markAlpha];
        double weight = [[text.font.fontDescriptor objectForKey:UIFontDescriptorTraitsAttribute][UIFontWeightTrait] doubleValue];
        CGFloat footnote = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote].pointSize;
        check(Q, @"a quiet line", grey && textWhite == 1 && markWhite == 1 && textAlpha == markAlpha && (fabs(textAlpha - 0.65) < 0.001 || fabs(textAlpha - 0.8) < 0.001)
              && text.font.pointSize == footnote && fabs(weight - UIFontWeightRegular) < 0.01,
              [NSString stringWithFormat:@"text %@, glyph %@, %.1f pt (footnote %.1f) weight %.2f", text.textColor, mark.tintColor, text.font.pointSize, footnote, weight]);
        check(Q, @"the rows are the songs", [queue.tableView numberOfRowsInSection:2] == 2,
              [NSString stringWithFormat:@"%ld rows under the line", (long)[queue.tableView numberOfRowsInSection:2]]);
    });
    stepOnFrame(^{
        SGRHarnessSetTransition(facts(@"spotify:track:mixA", @"spotify:track:mixB", SGTransitionKindSpotifyAutomix, NO, 0, 0, 0, 0));
        [queue.view layoutIfNeeded];
        check(Q, @"Spotify AutoMix updates Up Next annotation", [blendText() isEqualToString:@"Spotify AutoMix"] && [blendLine().accessibilityLabel isEqualToString:@"Spotify AutoMix"],
              [NSString stringWithFormat:@"line \"%@\"", blendText()]);
        SGRHarnessSetTransition(facts(@"spotify:track:mixA", @"spotify:track:mixC", SGTransitionKindCrossfade, YES, 176.609, 182.609, 0, 6));
        check(Q, @"facts for another pair", blendLine() == nil, [NSString stringWithFormat:@"facts into the second row: line %@", blendText() ?: @"none"]);
        SGRHarnessSetTransition(nil);
        check(Q, @"no facts", blendLine() == nil, [NSString stringWithFormat:@"line %@", blendText() ?: @"none"]);
        SGRHarnessSetTransition(facts(@"spotify:track:mixA", @"spotify:track:mixB", SGTransitionKindCrossfade, YES, 176.609, 182.609, 0, 6));
        setOption(SGKeyAutoMixShowQueue, NO);
        check(Q, @"option off", blendLine() == nil, [NSString stringWithFormat:@"line %@", blendText() ?: @"none"]);
        setOption(SGKeyAutoMixShowQueue, YES);
        check(Q, @"option on again", [blendText() isEqualToString:@"Crossfade, 6 s"], [NSString stringWithFormat:@"line \"%@\"", blendText()]);
        NSUInteger commands = SGRHarnessPlayerCommands();
        [queue tableView:queue.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:2]];
        check(Q, @"a row still skips to its song", SGRHarnessPlayerCommands() == commands + 1,
              [NSString stringWithFormat:@"%lu commands for the tap", (unsigned long)(SGRHarnessPlayerCommands() - commands)]);
        [window.rootViewController dismissViewControllerAnimated:NO completion:nil];
    });

    #pragma mark preview

    __block UITableViewController *page;
    __block UIView *preview;
    UIView *(^findPreview)(void) = ^UIView *{ return viewsOf(page.tableView, @"SGAutoMixPreview").firstObject; };
    NSString *(^said)(void) = ^NSString *{
        NSArray<UILabel *> *labels = labelsIn(preview);
        return [NSString stringWithFormat:@"\"%@\" / \"%@\", read out \"%@\"", labels.firstObject.text, labels.count > 1 ? labels[1].text : nil, preview.accessibilityLabel];
    };
    BOOL (^says)(NSString *, NSString *) = ^BOOL(NSString *title, NSString *subtitle) {
        NSArray<UILabel *> *labels = labelsIn(preview);
        return labels.count >= 2 && [labels[0].text isEqualToString:title] && [labels[1].text isEqualToString:subtitle]
            && [preview.accessibilityLabel isEqualToString:[NSString stringWithFormat:@"AutoMix, %@, %@", title, subtitle]];
    };
    // The plot's seconds at x, over the 16 s the card spans.
    double (^seconds)(CGFloat) = ^double(CGFloat x) {
        return x / layerNamed(preview.layer, @"incoming").superlayer.bounds.size.width * 16;
    };
    SGRRise (^rise)(void) = ^SGRRise { return riseOf(layerNamed(preview.layer, @"incoming"), seconds); };
    NSString *(^riseSaid)(SGRRise) = ^NSString *(SGRRise r) {
        return [NSString stringWithFormat:@"rises %.2f to %.2f s, %lu steps (on beats %d), %lu slopes, %lu sharp corners", r.from, r.to,
                (unsigned long)r.steps, r.onBeats, (unsigned long)r.slopes, (unsigned long)r.sharp];
    };
    // The divider in the middle: its x in seconds, and whether its line runs the plot's height in a neutral gray.
    NSString *(^dividerSaid)(void) = ^NSString *{
        CAShapeLayer *divider = layerNamed(preview.layer, @"divider");
        NSArray<NSValue *> *points = pointsOf(divider);
        const CGFloat *rgba = CGColorGetComponents(divider.strokeColor);
        return [NSString stringWithFormat:@"divider %@ in %@", points.count ? [NSString stringWithFormat:@"at %.2f s, %.0f to %.0f pt",
                seconds(points.firstObject.CGPointValue.x), points.firstObject.CGPointValue.y, points.lastObject.CGPointValue.y] : @"none",
                CGColorGetNumberOfComponents(divider.strokeColor) == 4 ? [NSString stringWithFormat:@"%.2f %.2f %.2f", rgba[0], rgba[1], rgba[2]] : @"?"];
    };
    BOOL (^greyDividerAt8)(void) = ^BOOL {
        CAShapeLayer *divider = layerNamed(preview.layer, @"divider");
        NSArray<NSValue *> *points = pointsOf(divider);
        if (points.count != 2 || CGColorGetNumberOfComponents(divider.strokeColor) != 4) return NO;
        const CGFloat *rgba = CGColorGetComponents(divider.strokeColor);
        CGFloat high = MAX(rgba[0], MAX(rgba[1], rgba[2])), low = MIN(rgba[0], MIN(rgba[1], rgba[2]));
        CGPoint a = points[0].CGPointValue, b = points[1].CGPointValue;
        return fabs(seconds(a.x) - 8) < 0.01 && fabs(seconds(b.x) - 8) < 0.01 && fabs(a.y - b.y) >= divider.superlayer.bounds.size.height - 0.01
            && high - low < 0.06;
    };
    NSArray<NSString *> *(^rowTitles)(NSInteger) = ^NSArray<NSString *> *(NSInteger section) {
        NSMutableArray<NSString *> *titles = [NSMutableArray array];
        UITableView *table = page.tableView;
        for (NSInteger row = 0; row < [table numberOfRowsInSection:section]; row++) {
            UITableViewCell *cell = [table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:section]];
            [titles addObject:labelsIn(cell).firstObject.text ?: @"?"];
        }
        return titles;
    };
    __block NSUInteger writes;
    stepUntil(@"queue sheet dismissed", ^BOOL { return !window.rootViewController.presentedViewController; }, ^{
        [window.rootViewController dismissViewControllerAnimated:NO completion:nil];
        UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:SGAutoMixSettingsPage()];
        navigation.modalPresentationStyle = UIModalPresentationFullScreen;
        navigation.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        page = (UITableViewController *)navigation.topViewController;
        [window.rootViewController presentViewController:navigation animated:NO completion:nil];
    });
    stepUntil(@"preview card visible", ^BOOL { return findPreview().window != nil; }, ^{
        preview = findPreview();
        SGRRise r = rise();
        check(D, @"off", says(@"Every song plays to its end", @"AutoMix is off") && r.from == 8 && r.to == 8 && r.steps == 0,
              [NSString stringWithFormat:@"%@, the incoming curve %@", said(), riseSaid(r)]);
        check(D, @"off: a gray divider in the middle", greyDividerAt8(), dividerSaid());
        check(D, @"the rows around it, off", [rowTitles(0) isEqualToArray:@[@"AutoMix", @"Style", @"Blend length"]] && rowTitles(1).count == 0,
              [NSString stringWithFormat:@"%@ then %@", rowTitles(0), rowTitles(1)]);
        writes = SGRHarnessSettingWrites();
    });
    stepOnFrame(^{
        // The page's own switch, flipped.
        SGRHarnessSetSpotifySettings((SGTransitionSettings){YES, YES, 5000});
        UISwitch *toggle = (UISwitch *)viewsOf([page.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]], @"UISwitch").firstObject
            ?: (UISwitch *)viewsOf([page.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]], @"SGGlowSwitch").firstObject;
        toggle.on = YES;
        [toggle sendActionsForControlEvents:UIControlEventValueChanged];
        check(D, @"the switch still applies AutoMix", SGFlag(SGKeyAutoMix, NO) && SGRHarnessSettingWrites() == writes + 1,
              [NSString stringWithFormat:@"stored %d, %lu writes", SGFlag(SGKeyAutoMix, NO), (unsigned long)(SGRHarnessSettingWrites() - writes)]);
        writes = SGRHarnessSettingWrites();
    });
    stepUntil(@"beat-matched preview", ^BOOL { return says(@"Beat-matched mix", @"5 s blend, on the beat"); }, ^{
        SGRRise r = rise();
        check(D, @"beat-matched, on the beats", says(@"Beat-matched mix", @"5 s blend, on the beat") && fabs(r.from - 5.5) < 0.01 && fabs(r.to - 10.5) < 0.01
              && r.onBeats && r.steps == 10 && r.slopes == 0, [NSString stringWithFormat:@"%@, %@", said(), riseSaid(r)]);
        check(D, @"beat-matched: every corner rounded", r.sharp == 0 && pointsOf(layerNamed(preview.layer, @"divider")).count == 0,
              [NSString stringWithFormat:@"%@, %@", riseSaid(r), dividerSaid()]);
        check(D, @"the rows around it, on", [rowTitles(1) isEqualToArray:@[@"Transitions in the progress bar", @"Transitions in the queue", @"Artwork moves with the mix"]],
              [NSString stringWithFormat:@"%@ then %@", rowTitles(0), rowTitles(1)]);
    });
    for (NSNumber *length in @[@1, @12, @5]) {
        // Away to another page, the settings changed there as Spotify's Playback page would, and back.
        stepOnFrame(^{
            [page.navigationController pushViewController:[UIViewController new] animated:NO];
            SGRHarnessSetSpotifySettings((SGTransitionSettings){NO, YES, length.integerValue * 1000});
        });
        stepOnFrame(^{ [page.navigationController popViewControllerAnimated:NO]; });
        stepUntil(@"crossfade preview after returning", ^BOOL {
            return says([NSString stringWithFormat:@"%@ s crossfade", length], @"A plain fade, the same length both ways");
        }, ^{
            double half = length.doubleValue / 2;
            SGRRise r = rise();
            NSArray<NSValue *> *falling = pointsOf(layerNamed(preview.layer, @"outgoing"));
            double fallFrom = falling.count >= 2 ? seconds(falling[falling.count - 2].CGPointValue.x) : -1, fallTo = seconds(falling.lastObject.CGPointValue.x);
            NSString *title = [NSString stringWithFormat:@"%ld s crossfade", (long)length.integerValue];
            check(D, [NSString stringWithFormat:@"crossfade %@ s, changed in Spotify's settings", length],
                  says(title, @"A plain fade, the same length both ways") && fabs(r.from - (8 - half)) < 0.01 && fabs(r.to - (8 + half)) < 0.01
                  && r.slopes == 1 && r.steps == 0 && fabs(fallFrom - r.from) < 0.01 && fabs(fallTo - r.to) < 0.01,
                  [NSString stringWithFormat:@"%@, %@, falls %.2f to %.2f s", said(), riseSaid(r), fallFrom, fallTo]);
        });
    }
    // Spotify's Playback page while the page shows, with facts that do not change (Spotify's AutoMix, times unknown):
    // the settings' own change reaches the card.
    stepOnFrame(^{
        SGRHarnessSetTransition(facts(@"spotify:track:mixA", @"spotify:track:mixB", SGTransitionKindSpotifyAutomix, NO, 0, 0, 0, 0));
        SGRHarnessSetSpotifySettings((SGTransitionSettings){NO, YES, 9000});
    });
    stepUntil(@"blend length notification", ^BOOL { return says(@"9 s crossfade", @"A plain fade, the same length both ways"); }, ^{
        check(D, @"Blend length changed in Spotify's page while the page shows", says(@"9 s crossfade", @"A plain fade, the same length both ways"), said());
        SGRHarnessSetSpotifySettings((SGTransitionSettings){YES, YES, 5000});
    });
    stepUntil(@"beat-matched settings notification", ^BOOL { return says(@"Beat-matched mix", @"5 s blend, on the beat"); }, ^{
        check(D, @"changed while the page shows", says(@"Beat-matched mix", @"5 s blend, on the beat"), said());
        check(D, @"the card writes no setting", SGRHarnessSettingWrites() == writes,
              [NSString stringWithFormat:@"%lu writes while the card was read again", (unsigned long)(SGRHarnessSettingWrites() - writes)]);
        // The page's switch off again.
        UITableViewCell *first = [page.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
        UISwitch *toggle = (UISwitch *)(viewsOf(first, @"UISwitch").firstObject ?: viewsOf(first, @"SGGlowSwitch").firstObject);
        toggle.on = NO;
        [toggle sendActionsForControlEvents:UIControlEventValueChanged];
    });
    stepUntil(@"preview switched off", ^BOOL { return says(@"Every song plays to its end", @"AutoMix is off"); }, ^{
        check(D, @"off again from the switch", says(@"Every song plays to its end", @"AutoMix is off") && rowTitles(1).count == 0,
              [NSString stringWithFormat:@"%@, the player's rows %@", said(), rowTitles(1)]);
    });
    stepOnFrame(^{
        [window.rootViewController dismissViewControllerAnimated:NO completion:nil];
        SGRHarnessSetTransition(nil);
    });

    #pragma mark artwork

    __block UIView *cover;
    __block __weak UIView *weakStage;
    __block BOOL wasOn;
    UIView *(^stage)(void) = ^UIView *{ return viewsOf(window, @"SGRMixStageView").firstObject; };
    BOOL (^coverBack)(void) = ^BOOL { return stage() == nil && !cover.hidden && cover.alpha == 1; };
    NSString *(^coverState)(void) = ^NSString *{
        UIView *on = stage();
        return [NSString stringWithFormat:@"stage %@, cover alpha %.2f", on ? [NSString stringWithFormat:@"on (outgoing %.2f, incoming %.2f)",
                on.subviews.firstObject.alpha, on.subviews.lastObject.alpha] : @"none", cover.alpha];
    };
    // A long blend, 14 to 20 s of A (20 s long) into the first 6 s of B, for the run from start to end; a short one, 14 to
    // 16 s of A (16 s long) into the first 2 s of B, for the stops and holds. Each new object is a new blend to plan.
    SGTransitionFacts *(^longBlend)(void) = ^SGTransitionFacts *{
        return facts(@"spotify:track:mixA", @"spotify:track:mixB", SGTransitionKindCrossfade, YES, 14, 20, 0, 6);
    };
    SGTransitionFacts *(^blend)(void) = ^SGTransitionFacts *{
        return facts(@"spotify:track:mixA", @"spotify:track:mixB", SGTransitionKindCrossfade, YES, 14, 16, 0, 2);
    };
    void (^playA)(double, double) = ^(double at, double length) { report(a, at, length, @[b, c], NO, kPlaylist); };
    __block UICollectionView *pager = (UICollectionView *)SGRPlayerCoverList();
    __block CGRect slot;
    UIView *(^native)(NSInteger) = ^UIView *(NSInteger item) {
        return viewsOf([pager cellForItemAtIndexPath:[NSIndexPath indexPathForItem:item inSection:0]], @"SGRHarnessMixCover").firstObject;
    };
    void (^freshPager)(void) = ^{
        pager = SGRHarnessNewMixPager(pager);
        cover = native(0);
        tilt = cover.superview;
        [tilt layoutIfNeeded];
    };
    void (^watchA)(SGTransitionFacts *, double, double) = ^(SGTransitionFacts *plan, double at, double length) {
        report(x, 0, length, @[], NO, kPlaylist);
        SGRHarnessSetTransition(nil);
        playA(8, length);
        freshPager();
        SGRHarnessSetTransition(plan);
        playA(at, length);
    };
    BOOL (^pixels)(CGFloat, CGFloat) = ^BOOL(CGFloat red, CGFloat green) {
        for (NSNumber *x in @[@(CGRectGetMidX(slot)), @(CGRectGetMinX(slot) + 12)]) {
            CGFloat rgb[3];
            colorAt(window, CGPointMake(x.doubleValue, CGRectGetMidY(slot)), rgb);
            if (fabs(rgb[0] - red) > 0.12 || fabs(rgb[1] - green) > 0.12 || rgb[2] > 0.12) return NO;
        }
        return YES;
    };
    void (^movePager)(CGFloat) = ^(CGFloat fraction) {
        pager.contentOffset = CGPointMake(fraction * pager.bounds.size.width, 0);
        [pager layoutIfNeeded];
        if (fraction == 0) {
            cover = native(0);
            tilt = cover.superview;
            [tilt setNeedsLayout];
            [tilt layoutIfNeeded];
        }
    };
    __block UIImageView *prefetched;
    __block NSUInteger shotsBeforePrefetch;
    stepUntil(@"player cover after preview dismissal", ^BOOL { return !window.rootViewController.presentedViewController && SGRPlayerShowingCover().window; }, ^{
        cover = SGRPlayerShowingCover();
        slot = [cover convertRect:cover.bounds toView:window];
        setOption(SGKeyAutoMixArtwork, YES);
        shotsBeforePrefetch = SGRHarnessSnapshots();
        SGRHarnessSetTransition(nil);
        playA(8, 16);
        UIView *host = pager.superview;
        UIView *offscreen = [[UIView alloc] initWithFrame:host.bounds];
        [offscreen addSubview:pager];
        SGRHarnessObserveNextMixDelivery(^(UIImageView *bitmap) {
            HARNESS_CHECK(!bitmap.window);
            prefetched = bitmap;
        });
        freshPager();
        HARNESS_CHECK(prefetched && [prefetched isDescendantOfView:pager] && !prefetched.window);
        [host addSubview:pager];
        [pager layoutIfNeeded];
        SGRHarnessSetTransition(blend());
    });
    stepOnFrame(^{ playA(13.5, 16); });
    stepUntil(@"prefetched page reached its first cut", ^BOOL { return !!stage() || !SGRPlayerObservePage(pager); }, ^{
        check(A, @"a fresh off-window cell supplies its first outgoing snapshot",
              prefetched.window == window && [prefetched isDescendantOfView:cover] && stage() && cover.hidden &&
              pixels(1,0) && SGRHarnessSnapshots() == shotsBeforePrefetch + 1, coverState());
        prefetched = nil;
        setOption(SGKeyAutoMixArtwork, NO);
        playA(14.2, 16);
        freshPager();
        SGRHarnessSetTransition(blend());
    });
    stepOnFrame(^{
        check(A, @"held back: the option off", cover && coverBack(), coverState());
        SGRMixPage *page = SGRPlayerObservePage(pager);
        UIView *first = [UIView new], *second = [UIView new];
        SGRArtworkLease *old = SGRPlayerAcquireArtwork(page, first);
        BOOL exclusive = old && !SGRPlayerAcquireArtwork(page, second);
        SGRPlayerReleaseArtwork(old);
        SGRArtworkLease *fresh = SGRPlayerAcquireArtwork(page, second);
        SGRPlayerUpdateArtwork(old, SGURIString(b.URI), nil, nil);
        SGRPlayerReleaseArtwork(old);
        check(A, @"stale release leaves the new lease visible", exclusive && fresh && second.window && cover.hidden && !first.window, coverState());
        SGRPlayerReleaseArtwork(fresh);
        SPTPlayerTrack *earlyA = song(a.URI, a.trackTitle, picture(@"a1a1"));
        SPTPlayerTrack *earlyB = song(b.URI, b.trackTitle, picture(@"b2b2"));
        report(earlyA, 12, 20, @[earlyB, c], NO, kPlaylist);
        SGRHarnessSetTransition(longBlend());
        setOption(SGKeyAutoMixArtwork, YES);
    });
    stepOnFrame(^{ sg_playbackTime += 14.6 - playing(); });
    stepUntil(@"stage at 14.6 s", ^BOOL { return stage() != nil; }, ^{
        UIView *on = stage();
        weakStage = on;
        SGRHarnessSetTransitionActive(YES);
        check(A, @"indicator option off hides the active pill", viewsOf(window, @"SGRMixTransitionPill").count == 0,
              @"the transition is active but the option is off");
        setOption(SGKeyAutoMixShowIndicator, YES);
        UIView *pill = viewsOf(window, @"SGRMixTransitionPill").firstObject;
        check(A, @"active known window shows the player pill", pill && !pill.hidden &&
              [pill.accessibilityLabel isEqualToString:@"AutoMix transition in progress"],
              pill ? [NSString stringWithFormat:@"pill hidden %d, label %@", pill.hidden, pill.accessibilityLabel] : @"no pill");
        SGRHarnessSetTransitionActive(NO);
        check(A, @"ended window hides the player pill", pill.hidden, @"transition-ended notification");
        setOption(SGKeyAutoMixShowIndicator, NO);
        CGFloat out = on.subviews.firstObject.alpha, in = on.subviews.lastObject.alpha;
        check(A, @"starts with the outgoing window", on && cover.hidden && in > 0 && in < 0.5 && out == 1,
              [NSString stringWithFormat:@"at %.2f s: %@", playing(), coverState()]);
        extern NSString *SGFixtureAlbum;
        extern NSURL *SGFixtureStill;
        SGFixtureAlbum = toAlbum;
        SGFixtureStill = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
        UIImage *custom = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(23, 23)] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [UIColor.purpleColor setFill]; UIRectFill(CGRectMake(0, 0, 23, 23));
        }];
        HARNESS_CHECK([UIImagePNGRepresentation(custom) writeToURL:SGFixtureStill atomically:YES]);
        SPTPlayerTrack *albumA = song(a.URI, a.trackTitle, nil), *albumB = song(b.URI, b.trackTitle, nil);
        [albumA setValue:@{@"album_uri":fromAlbum} forKey:@"metadata"];
        [albumB setValue:@{@"album_uri":toAlbum} forKey:@"metadata"];
        report(albumA, playing(), 20, @[albumB, c], NO, kPlaylist);
    });
    stepUntil(@"same plan reads the late incoming album's selected cover", ^BOOL {
        UIImage *image = ((UIImageView *)stage().subviews.lastObject).image;
        return image && CGImageGetWidth(image.CGImage) == 23 * window.traitCollection.displayScale;
    }, ^{
        check(A, @"a cover replacement keeps the running stage", stage() == weakStage, coverState());
        extern NSString *SGFixtureAlbum;
        SGFixtureAlbum = fromAlbum;
        [NSNotificationCenter.defaultCenter postNotificationName:SGAlbumCoverChanged object:fromAlbum];
    });
    stepUntil(@"outgoing stage reads the newly selected cover", ^BOOL {
        UIView *outView = stage().subviews.firstObject;
        UIImage *image = [outView isKindOfClass:UIImageView.class] ? ((UIImageView *)outView).image : nil;
        return image && CGImageGetWidth(image.CGImage) == 23 * window.traitCollection.displayScale;
    }, ^{
        check(A, @"replacing the outgoing cover updates the running stage", stage() == weakStage, coverState());
        UIImageView *out = (id)stage().subviews.firstObject, *in = (id)stage().subviews.lastObject;
        UIImage *outPixels = out.image, *inPixels = in.image;
        [NSNotificationCenter.defaultCenter postNotificationName:SGAlbumCoverChanged object:nil
            userInfo:@{SGAlbumCoverChangedURIsKey:@[@"spotify:album:unrelated"]}];
        check(A, @"removing unrelated covers preserves both running transition images",
              outPixels && inPixels && ((UIImageView *)stage().subviews.firstObject).image == outPixels && in.image == inPixels, coverState());
        extern NSURL *SGFixtureStill;
        HARNESS_CHECK([NSFileManager.defaultManager removeItemAtURL:SGFixtureStill error:nil]);
        SGFixtureStill = nil;
        [NSNotificationCenter.defaultCenter postNotificationName:SGAlbumCoverChanged object:nil
            userInfo:@{SGAlbumCoverChangedURIsKey:@[fromAlbum]}];
        check(A, @"removing only the outgoing choice leaves the incoming image intact",
              in.image == inPixels, coverState());
    });
    stepUntil(@"outgoing Spotify fallback after album-only report and removal", ^BOOL {
        UIImage *image = ((UIImageView *)stage().subviews.firstObject).image;
        return image && CGImageGetWidth(image.CGImage) == 300;
    }, ^{
        CGFloat rgb[3];
        imageColorAt(((UIImageView *)stage().subviews.firstObject).image, CGPointZero, rgb);
        check(A, @"the outgoing side restores its red Spotify cover", rgb[0] > 0.9 && rgb[1] < 0.1 && rgb[2] < 0.1, coverState());
        [NSNotificationCenter.defaultCenter postNotificationName:SGAlbumCoverChanged object:toAlbum];
    });
    stepUntil(@"incoming Spotify fallback after album-only report and removal", ^BOOL {
        UIImage *image = ((UIImageView *)stage().subviews.lastObject).image;
        return image && CGImageGetWidth(image.CGImage) == 300;
    }, ^{
        CGFloat rgb[3];
        imageColorAt(((UIImageView *)stage().subviews.lastObject).image, CGPointZero, rgb);
        check(A, @"the incoming side restores its green Spotify cover", rgb[1] > 0.9 && rgb[0] < 0.1 && rgb[2] < 0.1, coverState());
        sg_playbackTime += 16.7 - playing();
    });
    stepOnFrame(^{
        // A cross-dissolve with no edge: both covers whole over the stage's full bounds, untransformed, their alphas
        // blending over opaque outgoing artwork inside the cover's rounded shape only.
        UIView *on = stage();
        UIView *out = on.subviews.firstObject, *in = on.subviews.lastObject;
        BOOL whole = on.subviews.count == 2;
        for (UIView *view in on.subviews) {
            whole = whole && CGRectEqualToRect(view.frame, on.bounds) && CGAffineTransformIsIdentity(view.transform);
        }
        BOOL clipped = on.clipsToBounds && on.layer.cornerRadius > 0 && on.layer.cornerRadius == cover.layer.cornerRadius;
        check(A, @"a cross-dissolve with no edge", on && whole && clipped && out.alpha == 1 && in.alpha > 0.2 && in.alpha < 0.8,
              [NSString stringWithFormat:@"at %.2f s: %@; covers %@ and %@ in %@, transforms identity %d %d, clipped %d at radius %.1f (the cover's %.1f)",
               playing(), coverState(), NSStringFromCGRect(out.frame), NSStringFromCGRect(in.frame), NSStringFromCGRect(on.bounds),
               CGAffineTransformIsIdentity(out.transform), CGAffineTransformIsIdentity(in.transform), on.clipsToBounds, on.layer.cornerRadius, cover.layer.cornerRadius]);
    });
    // B comes 0.15 s before its incoming window ends, which is when A's outgoing one does.
    stepOnFrame(^{
        sg_playbackTime += 19.85 - playing();
        report(b, 5.85, 200, @[c], NO, kPlaylist);
        SGRHarnessSetTransition(nil);
    });
    stepOnFrame(^{
        UIView *on = stage();
        check(A, @"still mixing as the window nears its end", on && on.subviews.lastObject.alpha > 0.9 && on.subviews.lastObject.alpha < 1,
              [NSString stringWithFormat:@"at %.2f s of B: %@", playing(), coverState()]);
        sg_arrivalTime = 1000;
        sg_playbackTime += 6.2 - playing();
    });
    stepOnFrame(^{
        check(A, @"holds opaque B over a late pager", stage() && pixels(0, 1), coverState());
        SGRHarnessReloadMixA(pager);
        UIView *newCover = native(0);
        if (!newCover || newCover == cover) HARNESS_FAIL(@"A's cell was not replaced");
        cover = newCover;
        tilt = cover.superview;
    });
    stepOnFrame(^{
        check(A, @"reloaded A at item zero never flashes red", stage() && pixels(0, 1), coverState());
        movePager(0.5);
    });
    __block CGRect resizedB;
    stepOnFrame(^{
        check(A, @"holds opaque B until paging settles", stage() && pixels(0, 1), coverState());
        UIView *incoming = native(1);
        [UIView performWithoutAnimation:^{ SGRPlayerReserveCover(incoming.superview, 250); }];
        resizedB = [incoming convertRect:incoming.bounds toView:window];
        resizedB.origin.x = CGRectGetMidX(slot) - resizedB.size.width / 2;
        UIView *on = stage(), *plate = on.superview;
        check(A, @"B geometry stays stationary before settlement", on && resizedB.size.width == 250 &&
              CGRectEqualToRect(resizedB, [on convertRect:on.bounds toView:window]) &&
              CGRectEqualToRect(resizedB, [plate convertRect:plate.bounds toView:window]), NSStringFromCGRect(resizedB));
        movePager(1);
    });
    stepOnFrame(^{
        UIView *incoming = native(1);
        CGRect frame = [incoming convertRect:incoming.bounds toView:window];
        CGFloat rgb[3];
        colorAt(window, CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame)), rgb);
        check(A, @"hands off to settled B", rgb[1] > 0.9 && CGRectEqualToRect(frame, resizedB) && coverBack() && weakStage == nil,
              [NSString stringWithFormat:@"at %.2f s of B: %@, stage kept %d", playing(), coverState(), weakStage != nil]);
        CGPoint middle = [pager convertPoint:CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame)) fromView:window];
        check(A, @"B stays swipeable after replacing A", !incoming.hidden && pager.panGestureRecognizer.enabled &&
              [[pager hitTest:middle withEvent:nil] isDescendantOfView:pager], coverState());
        sg_arrivalTime = 0;
        [UIView performWithoutAnimation:^{ SGRPlayerReserveCover(nil, 0); }];
        movePager(0);
    });

    __block NSUInteger shotsBeforeReload;
    UICollectionViewCell *(^cellAt)(NSInteger) = ^UICollectionViewCell *(NSInteger item) {
        return [pager cellForItemAtIndexPath:[NSIndexPath indexPathForItem:item inSection:0]];
    };
    UIImageView *(^innerImage)(NSInteger) = ^UIImageView *(NSInteger item) {
        return (id)viewsOf(native(item), @"UIImageView").firstObject;
    };
    void (^configure)(NSInteger, SPTPlayerTrack *) = ^(NSInteger item, SPTPlayerTrack *track) {
        [cellAt(item) setValue:track forKey:@"currentTrack"];
    };
    BOOL (^proven)(SPTPlayerTrack *) = ^BOOL(SPTPlayerTrack *track) {
        return SGRPlayerPageMatches(SGRPlayerObservePage(pager), SGURIString(track.URI), SGRPlayerTrackUID(track));
    };
    NSDictionary *metadataA = a.metadata, *metadataB = b.metadata;
    stepOnFrame(^{
        NSMutableDictionary *sizesA = metadataA.mutableCopy, *sizesB = metadataB.mutableCopy;
        sizesA[@"image_url"] = @"spotify:image:ab67616d00001e02a1a100000000000000000000";
        sizesB[@"image_url"] = @"spotify:image:ab67616d00001e02b2b200000000000000000000";
        [a setValue:sizesA forKey:@"metadata"];
        [b setValue:sizesB forKey:@"metadata"];
        sg_arrivalTime = 1000;
        watchA(blend(), 8,16);
    });
    stepOnFrame(^{
        check(A, @"300px cell write proves A despite distinct xlarge artwork", proven(a) && pixels(1,0), coverState());
        playA(15,16);
    });
    stepUntil(@"300px outgoing sleeve starts the ordinary mix", ^BOOL { return !!stage(); }, ^{
        check(A, @"300px outgoing sleeve blends with the full-size incoming artwork", native(0).hidden && pixels(.5,.5), coverState());
        report(b, 1,16,@[c],NO,kPlaylist);
        movePager(1);
        SGRHarnessImageRequest(native(1), a, solid(UIColor.redColor))();
        report(b, 2,16,@[c],NO,kPlaylist);
    });
    stepOnFrame(^{
        check(A, @"another track's 300px URL cannot authorize B handback", !proven(b) && stage() && pixels(0,1), coverState());
        SGRHarnessImageRequest(native(1), b, solid(UIColor.greenColor))();
    });
    stepUntil(@"300px B is visible before the frozen deadline", ^BOOL { return !stage(); }, ^{
        check(A, @"300px incoming sleeve gets early native handback", proven(b) && !native(1).hidden && pixels(0,1), coverState());
        [a setValue:metadataA forKey:@"metadata"];
        [b setValue:metadataB forKey:@"metadata"];
        sg_arrivalTime = 0;
    });
    SPTPlayerTrack *sharedURL = song(x.URI, x.trackTitle, picture(@"a1a1"));
    SPTPlayerTrack *otherUID = song(a.URI, a.trackTitle, picture(@"a1a1"));
    [otherUID setValue:@"different-entry" forKey:@"UID"];
    for (SPTPlayerTrack *wrong in @[sharedURL, otherUID]) {
        stepOnFrame(^{
            if (wrong == otherUID) [a setValue:@"playing-entry" forKey:@"UID"];
            watchA(blend(), 15,16);
        });
        stepUntil(@"pair ready before replacing its configured track", ^BOOL { return !!stage(); }, ^{
            playA(8,16);
            configure(0, wrong);
            SGRHarnessImageRequest(cover, wrong, solid(UIColor.redColor))();
            shotsBeforeReload = SGRHarnessSnapshots();
            playA(15, 16);
        });
        stepOnFrame(^{
            check(A, wrong == sharedURL ? @"shared artwork URL cannot identify another track" : @"matching URI cannot identify a different queue entry",
                  !stage() && SGRHarnessSnapshots() == shotsBeforeReload, coverState());
            if (wrong == otherUID) [a setValue:nil forKey:@"UID"];
        });
    }
    __block dispatch_block_t oldDelivery, finalDelivery;
    stepOnFrame(^{ watchA(blend(), 15, 16); });
    stepUntil(@"pair ready before losing the rendered A", ^BOOL { return !!stage(); }, ^{ playA(8,16); });
    stepOnFrame(^{
        HARNESS_CHECK(proven(a));
        shotsBeforeReload = SGRHarnessSnapshots();
        configure(0, a);
        finalDelivery = SGRHarnessImageRequest(cover, a, solid(UIColor.redColor));
        playA(15, 16);
        check(A, @"proof lost before the snapshot takes no pixels", !stage() && SGRHarnessSnapshots() == shotsBeforeReload, coverState());
        finalDelivery();
        finalDelivery = nil;
    });
    stepOnFrame(^{
        check(A, @"a late render cannot revive the missed cut", proven(a) && !stage() && SGRHarnessSnapshots() == shotsBeforeReload, coverState());
    });
    stepOnFrame(^{
        watchA(nil, 8, 16);
        oldDelivery = SGRHarnessImageRequest(cover, a, solid(UIColor.redColor));
        configure(0, b);
        innerImage(0).image = nil;
        check(A, @"empty host is not rendered B", !proven(b), coverState());
        oldDelivery();
        check(A, @"A delivered under its old URL is not B", !proven(b), coverState());
        oldDelivery = SGRHarnessImageRequest(cover, a, solid(UIColor.redColor));
        finalDelivery = SGRHarnessImageRequest(cover, b, solid(UIColor.greenColor));
        innerImage(0).image = nil;
        oldDelivery();
        check(A, @"cancelled A completion cannot populate B", !innerImage(0).image && !proven(b), coverState());
        report(b, 8, 16, @[c], NO, kPlaylist);
        SGRHarnessSetTransition(facts(b.URI,c.URI,SGTransitionKindCrossfade,YES,14,16,0,2));
        shotsBeforeReload = SGRHarnessSnapshots();
        report(b, 15, 16, @[c], NO, kPlaylist);
        finalDelivery();
        oldDelivery = finalDelivery = nil;
    });
    stepOnFrame(^{
        check(A, @"B delivered after its missed cut stays native", proven(b) && pixels(0,1) && !stage() && SGRHarnessSnapshots() == shotsBeforeReload, coverState());
        configure(0, b);
        check(A, @"same-track reset needs a later image write", !proven(b), coverState());
        finalDelivery = SGRHarnessImageRequest(cover, b, solid(UIColor.greenColor));
        finalDelivery();
        HARNESS_CHECK(proven(b));
        [cellAt(0) prepareForReuse];
        finalDelivery();
        check(A, @"old completion after reuse cannot restore proof", !proven(b), coverState());
        finalDelivery = nil;
        configure(0, b);
        SGRHarnessImageRequest(cover, b, solid(UIColor.greenColor))();
        UIView *holder = innerImage(0).superview, *proxy = holder.superview;
        UIView *replacement = [[proxy.class alloc] initWithFrame:proxy.frame];
        UIView *newHolder = [[holder.class alloc] initWithFrame:holder.frame];
        [newHolder addSubview:[UIImageView new]];
        [replacement addSubview:newHolder];
        [cover addSubview:replacement];
        [replacement removeFromSuperview];
        check(A, @"removed successor proxy cannot revive an older receipt", !proven(b), coverState());
        SGRHarnessImageRequest(cover, b, solid(UIColor.greenColor))();
        [holder removeFromSuperview];
        [proxy addSubview:holder];
        check(A, @"reattached host needs a fresh image assignment", !proven(b), coverState());
        SGRHarnessImageRequest(cover, nil, solid(UIColor.greenColor))();
        check(A, @"direct image content is not URL proof", !proven(b), coverState());
        SGRHarnessSeekCommand(8, 0);
        report(b, 8, 16, @[c], NO, kPlaylist);
        SGRHarnessImageRequest(cover, b, solid(UIColor.greenColor))();
    });
    stepOnFrame(^{ report(b, 15,16,@[c],NO,kPlaylist); });
    stepUntil(@"verified B snapshots at its own next cut", ^BOOL { return !!stage(); }, ^{
        CGFloat rgb[3];
        colorAt(window, CGPointMake(CGRectGetMidX(slot), CGRectGetMidY(slot)), rgb);
        check(A, @"B's own final image supplies its outgoing pixels", cover.hidden && rgb[0] < .1 &&
              fabs(rgb[1] - .5) < .12 && fabs(rgb[2] - .5) < .12, coverState());
    });
    stepOnFrame(^{
        watchA(nil, 8, 16);
        movePager(2);
        configure(2, a);
        SGRHarnessImageRequest(native(2), a, solid(UIColor.redColor))();
    });
    stepOnFrame(^{
        SGRHarnessSetTransition(blend());
        playA(15,16);
    });
    stepUntil(@"A owns from its actual nonzero item", ^BOOL { return stage() != nil; }, ^{
        check(A, @"real A at item two supplies the outgoing artwork", native(2).hidden && pixels(.5,.5), coverState());
        sg_arrivalTime = 1000;
        report(b, 1,16,@[c],NO,kPlaylist);
        SGRHarnessWithholdMixArt(YES);
        [UIView performWithoutAnimation:^{
            [pager reloadSections:[NSIndexSet indexSetWithIndex:0]];
            [pager layoutIfNeeded];
        }];
        SGRHarnessWithholdMixArt(NO);
        configure(2, b);
        report(b, 2,16,@[c],NO,kPlaylist);
    });
    stepOnFrame(^{
        check(A, @"empty section reload keeps the opaque incoming plate", stage() && pixels(0,1), coverState());
        SGRHarnessImageRequest(native(2), a, solid(UIColor.redColor))();
        [UIView performWithoutAnimation:^{
            [pager reconfigureItemsAtIndexPaths:@[[NSIndexPath indexPathForItem:2 inSection:0]]];
            [pager layoutIfNeeded];
        }];
        configure(2, b);
        SGRHarnessImageRequest(native(2), a, solid(UIColor.redColor))();
        report(b, 2,16,@[c],NO,kPlaylist);
        check(A, @"reconfigured wrong image cannot authorize handback", stage() && pixels(0,1), coverState());
        SGRHarnessImageRequest(native(2), b, solid(UIColor.greenColor))();
        SGRHarnessFinishImageTask(innerImage(2));
    });
    stepOnFrame(^{
        check(A, @"B at item two hands back after its image task is cleared", !stage() && !native(2).hidden && pixels(0,1), coverState());
        sg_arrivalTime = 0;
    });

    __block BOOL animationFinished;
    stepOnFrame(^{ sg_arrivalTime = 1000; watchA(blend(), 15,16); });
    stepUntil(@"lease before the animated reload", ^BOOL { return !!stage(); }, ^{
        report(b, 1,16,@[c],NO,kPlaylist);
        CALayer *layer = pager.layer;
        CFTimeInterval now = [layer convertTime:CACurrentMediaTime() fromLayer:nil];
        layer.speed = 0;
        layer.timeOffset = now;
        SGRHarnessAnimateMixB(pager, ^{ animationFinished = YES; });
    });
    stepOnFrame(^{
        UICollectionViewCell *incoming = cellAt(0);
        HARNESS_CHECK([incoming valueForKey:@"currentTrack"] == b && !animationFinished &&
                      fabs(CGRectGetMidX(incoming.frame) - CGRectGetMidX(pager.bounds)) < 1);
        report(b, 2,16,@[c],NO,kPlaylist);
    });
    stepOnFrame(^{
        check(A, @"animated replacement cannot hand back over departing A", stage() && pixels(0,1), coverState());
        pager.layer.speed = 1;
        pager.layer.timeOffset = 0;
    });
    stepUntil(@"animated replacement settled on the frozen deadline", ^BOOL { return animationFinished && !stage(); }, ^{
        check(A, @"settled animated replacement hands back to native B", !native(0).hidden && pixels(0,1), coverState());
        sg_arrivalTime = 0;
    });

    for (NSNumber *replace in @[@YES,@NO]) {
        stepOnFrame(^{ sg_arrivalTime = 1000; watchA(blend(), 15,16); });
        stepUntil(@"lease before nonanimated batch", ^BOOL { return !!stage(); }, ^{
            report(b, 1,16,@[c],NO,kPlaylist);
            movePager(1);
        });
        stepUntil(@"old B has a visible receipt", ^BOOL { return proven(b); }, ^{
            animationFinished = NO;
            SGRHarnessBatchReloadMixB(pager, replace.boolValue, ^{
                report(b, 2,16,@[c],NO,kPlaylist);
                check(A, @"nonanimated outer batch holds B after its inner reload returns", !proven(b) && stage() && pixels(0,1), coverState());
            }, ^{
                check(A, @"batch completion alone cannot hand back", !!stage(), coverState());
                animationFinished = YES;
            });
        });
        stepUntil(@"replacement is presented after batch completion", ^BOOL {
            return animationFinished && proven(replace.boolValue ? a : b);
        }, ^{});
        stepOnFrame(^{
            check(A, replace.boolValue ? @"batch replacement A remains covered by B" : @"committed batch B hands back before the deadline",
                  replace.boolValue ? (stage() && native(1).hidden && pixels(0,1)) : (!stage() && !native(1).hidden && pixels(0,1)), coverState());
            sg_arrivalTime = 0;
        });
    }
    stepOnFrame(^{ sg_arrivalTime = 1000; watchA(blend(), 15,16); });
    stepUntil(@"lease before round-trip holder content", ^BOOL { return !!stage(); }, ^{
        report(b, 1,16,@[c],NO,kPlaylist);
        movePager(1);
    });
    stepUntil(@"B rendered before its holder changes away and back", ^BOOL { return proven(b); }, ^{
        SGRHarnessFinishImageTask(innerImage(1));
        SGRHarnessImageRequest(native(1), c, solid(UIColor.blueColor));
        finalDelivery = SGRHarnessImageRequest(native(1), b, solid(UIColor.greenColor));
        report(b, 2,16,@[c],NO,kPlaylist);
    });
    stepOnFrame(^{
        check(A, @"B to C to B without a bitmap write cannot hand back", stage() && pixels(0,1) && !proven(b), coverState());
        finalDelivery(); finalDelivery = nil;
    });
    stepUntil(@"fresh B after round-trip hands back", ^BOOL { return !stage(); }, ^{
        HARNESS_CHECK(proven(b) && !native(1).hidden && pixels(0,1));
        sg_arrivalTime = 0;
    });
    for (NSNumber *afterSnapshot in @[@NO, @YES]) {
        stepOnFrame(^{ watchA(blend(), 15, 16); });
        stepUntil(@"incoming image ready before the torn snapshot", ^BOOL { return stage() != nil; }, ^{ playA(8,16); });
        stepOnFrame(^{
            dispatch_block_t replace = ^{
                configure(0, a);
                if (afterSnapshot.boolValue) SGRHarnessImageRequest(cover, a, solid(UIColor.redColor))();
            };
            if (afterSnapshot.boolValue) SGRHarnessAfterSnapshot(replace);
            else SGRHarnessDuringNextSnapshot(replace);
        });
        stepOnFrame(^{
            NSUInteger before = SGRHarnessMountedPlates(), shots = SGRHarnessSnapshots();
            playA(15,16);
            check(A, afterSnapshot.boolValue ? @"proof replaced before install never mounts a plate" : @"equal A setter inside snapshot invalidates old pixels",
                  SGRHarnessSnapshots() == shots + 1 && SGRHarnessMountedPlates() == before && coverBack(), coverState());
        });
    }
    for (NSNumber *reported in @[@YES, @NO]) {
        stepOnFrame(^{
            sg_arrivalTime = 1000;
            watchA(blend(), 15, 16);
        });
        stepUntil(@"lease before replacing the incoming item", ^BOOL { return stage() != nil; }, ^{
            shotsBeforeReload = SGRHarnessSnapshots();
            if (reported.boolValue) {
                report(b, 1, 16, @[c], NO, kPlaylist);
                SGRHarnessSetCoverAnimating(YES);
                movePager(1);
            }
        });
        stepOnFrame(^{
            __block BOOL heldInsideReload = NO;
            SGRHarnessReplaceMixB(pager, ^{
                SGRHarnessSetCoverAnimating(NO);
                if (reported.boolValue) HARNESS_CHECK(native(1).window);
                report(b, 2, 16, @[c], NO, kPlaylist);
                heldInsideReload = !SGRPlayerObservePage(pager) && stage() && stage().subviews.lastObject.alpha == 1;
            });
            check(A, @"reloading B cannot hand back inside the reload", heldInsideReload, coverState());
            if (!reported.boolValue) movePager(1);
        });
        stepOnFrame(^{
            check(A, @"replaced B stays covered by opaque incoming artwork", stage() && native(1).hidden && pixels(0, 1), coverState());
            sg_arrivalTime += 3;
        });
        stepOnFrame(^{
            check(A, @"replaced B is native only at the deadline", !stage() && pixels(1, 0), coverState());
            report(b, 8, 16, @[c], NO, kPlaylist);
            SGRHarnessSetTransition(facts(SGURIString(b.URI), SGURIString(c.URI), SGTransitionKindCrossfade, YES, 14, 16, 0, 2));
        });
        stepOnFrame(^{ report(b, 15, 16, @[c], NO, kPlaylist); });
        stepOnFrame(^{
            check(A, @"replaced B cannot seed a subsequent mix", !stage() && SGRHarnessSnapshots() == shotsBeforeReload && pixels(1, 0), coverState());
            sg_arrivalTime = 0;
        });
    }

    stepOnFrame(^{ watchA(blend(), 15, 16); });
    stepUntil(@"images ready on the bound pager before reordering", ^BOOL { return stage() != nil; }, ^{
        playA(8, 16);
        shotsBeforeReload = SGRHarnessSnapshots();
        SGRHarnessSwapMixAB(pager);
    });
    stepUntil(@"different green item centered on the reordered pager", ^BOOL {
        return SGRPlayerObservePage(pager) && pixels(0, 1);
    }, ^{ playA(8, 16); });
    for (NSString *attempt in @[@"reordered center is not the bound track", @"fresh facts cannot identify the reordered center",
                                 @"confirmed seek cannot identify the reordered center", @"another occurrence cannot identify the reordered center"]) {
        stepOnFrame(^{
            if ([attempt hasPrefix:@"fresh"]) {
                playA(8, 17);
                SGRHarnessSetTransition(facts(SGURIString(a.URI), SGURIString(b.URI), SGTransitionKindCrossfade, YES, 14, 17, 0, 3));
            } else if ([attempt hasPrefix:@"confirmed"]) {
                SGRHarnessSeekCommand(8, 0);
                playA(8, 17);
            } else if ([attempt hasPrefix:@"another"]) {
                report(x, 0, 16, @[], NO, kPlaylist);
                playA(8, 16);
                SGRHarnessSetTransition(blend());
            }
        });
        stepOnFrame(^{ playA(15, 16); });
        stepOnFrame(^{
            check(A, attempt, !stage() && pixels(0, 1) && SGRHarnessSnapshots() == shotsBeforeReload, coverState());
        });
    }
    stepOnFrame(^{
        SGRHarnessSeekCommand(8, 0);
        playA(8, 16);
        freshPager();
    });
    stepOnFrame(^{ playA(15, 16); });
    stepUntil(@"new pager after the quarantined binding", ^BOOL { return stage() != nil; }, ^{
        check(A, @"new pager binds the real outgoing red artwork", pixels(0.5, 0.5) && SGRHarnessSnapshots() == shotsBeforeReload + 1, coverState());
    });

    enum { SkipThenReload, EditWhileMoving, LayoutBeforeReport };
    for (NSInteger order = SkipThenReload; order <= LayoutBeforeReport; order++) {
        stepOnFrame(^{ watchA(blend(), 15, 16); });
        stepUntil(@"verified A before the pager edit", ^BOOL { return !!stage(); }, ^{
            shotsBeforeReload = SGRHarnessSnapshots();
            if (order == LayoutBeforeReport) playA(8,16);
            else {
                SGRHarnessSkipCommand();
                report(c, 8, 16, @[d], NO, kPlaylist);
                SGRHarnessSetTransition(facts(c.URI,d.URI,SGTransitionKindCrossfade,YES,14,16,0,2));
            }
            if (order == SkipThenReload) SGRHarnessSwapMixAB(pager);
            else {
                SGRHarnessSetCoverAnimating(YES);
                movePager(order == EditWhileMoving ? .5 : 1);
                SGRHarnessEditMixSuccessor(pager);
                movePager(2);
                SGRHarnessSetCoverAnimating(NO);
            }
        });
        stepUntil(@"edited pager displays B before the cut", ^BOOL { return proven(b) && pixels(0,1); }, ^{
            if (order == LayoutBeforeReport) playA(15,16);
            else report(c, 15,16,@[d],NO,kPlaylist);
        });
        stepOnFrame(^{
            check(A, (@[@"reload after skip cannot label B as C", @"unsettled successor edit cannot label B as C",
                        @"layout before report cannot anchor the pre-edit B as A"])[order],
                  !stage() && SGRHarnessSnapshots() == shotsBeforeReload, coverState());
        });
    }

    __block UIView *liveDisc;
    BOOL (^morphAlone)(void) = ^BOOL {
        for (UIView *view in pager.superview.subviews)
            if ([view isKindOfClass:NSClassFromString(@"SGRShadowPlate")] || [view isKindOfClass:NSClassFromString(@"SGRPlayerCoverCDView")]) return NO;
        UIView *shadow = viewsOf(tilt, @"SGRShadowPlate").firstObject;
        return !stage() && cover && cover.alpha == 0 && shadow && shadow.alpha == 0 && liveDisc.alpha == 0;
    };
    stepOnFrame(^{
        watchA(blend(), 8, 16);
        SGSetEnabled(SGRKeyPlayerCoverCD, YES);
        SGRPlayerCoverStyleChanged();
        [tilt layoutIfNeeded];
        liveDisc = viewsOf(tilt, @"SGRPlayerCoverCDView").firstObject;
        SGRHarnessDuringDiscAttachment(^{
            SGRPlayerSetCoverHidden(YES);
            BOOL atReturn = morphAlone();
            [tilt layoutSubviews];
            playA(14.5, 16);
            check(A, @"morph removes an attaching plate and disc synchronously", atReturn && morphAlone(), coverState());
        });
    });
    stepOnFrame(^{ playA(14.5, 16); });
    stepUntil(@"attachment interrupted by the morph", ^BOOL { return SGRPlayerMorphHoldsCover(); }, ^{
        check(A, @"interrupted attachment cannot conceal the sleeve after teardown", morphAlone() && !cover.hidden && !liveDisc.hidden, coverState());
        SGRPlayerSetCoverHidden(NO);
        SGRHarnessSeekCommand(8, 0);
        playA(8, 16);
    });
    stepOnFrame(^{ playA(14.5, 16); });
    stepUntil(@"settled CD sleeve leased before native paging", ^BOOL { return stage() != nil; }, ^{
        check(A, @"CD lease conceals the live sleeve and disc without moving their layers",
              cover.hidden && liveDisc.hidden && liveDisc.superview == tilt && ![stage() isDescendantOfView:pager], coverState());
        report(b, 1, 16, @[c], NO, kPlaylist);
    });
    stepOnFrame(^{
        UIView *standIn = nil;
        for (UIView *v in pager.superview.subviews)
            if ([v isKindOfClass:NSClassFromString(@"SGRPlayerCoverCDView")]) standIn = v;
        UIImage *print = [standIn valueForKey:@"artwork"];
        CGFloat rgb[3] = {0};
        if (print) imageColorAt(print, CGPointZero, rgb);
        check(A, @"CD print switches to B while native A remains centered",
              stage() && standIn.window && rgb[1] > 0.9 && rgb[0] < 0.1 && standIn.subviews.firstObject.layer.mask, coverState());
        movePager(1);
        report(b, 2, 16, @[c], NO, kPlaylist);
    });
    stepUntil(@"CD hands back to settled B", ^BOOL { return !stage(); }, ^{
        UIView *disc = viewsOf(native(1).superview, @"SGRPlayerCoverCDView").firstObject;
        check(A, @"CD handback restores native B and its spindle mask",
              !native(1).hidden && disc.window && !disc.hidden && disc.subviews.firstObject.layer.mask, coverState());
        watchA(blend(), 8, 16);
        [tilt layoutIfNeeded];
        liveDisc = viewsOf(tilt, @"SGRPlayerCoverCDView").firstObject;
    });
    stepOnFrame(^{ playA(14.5, 16); });
    stepUntil(@"active disc before morph takeover", ^BOOL { return stage() && liveDisc.hidden; }, ^{
        report(b, 1, 16, @[c], NO, kPlaylist);
        SGRPlayerSetCoverHidden(YES);
        check(A, @"morph removes an active plate and disc synchronously", morphAlone(), coverState());
        NSUInteger before = SGRHarnessSnapshots();
        SGRPlayerSetCoverHidden(NO);
        check(A, @"unhide does not snapshot inline", SGRHarnessSnapshots() == before, coverState());
    });
    stepOnFrame(^{
        check(A, @"unhide does not restart B's interrupted blend as A", !stage() && !cover.hidden, coverState());
        SGSetEnabled(SGRKeyPlayerCoverCD, NO);
        SGRPlayerCoverStyleChanged();
        movePager(0);
    });

    enum { ReplacePager, InsertNext, UnstampedSeek, AppendTail };
    NSArray *recoveries = @[@"replacement pager on A", @"Play Next on A", @"seek after an unstamped A report", @"tail insertion"];
    for (NSInteger recovery = ReplacePager; recovery <= AppendTail; recovery++) {
        stepOnFrame(^{
            watchA(blend(), 8, 16);
            if (recovery == InsertNext) {
                report(a, 8, 16, @[c], NO, kPlaylist);
                SGRHarnessSetTransition(facts(SGURIString(a.URI), SGURIString(c.URI), SGTransitionKindCrossfade, YES, 14, 16, 0, 2));
            }
        });
        stepOnFrame(^{
            if (recovery == ReplacePager) freshPager();
            if (recovery == InsertNext) {
                NSIndexPath *tail = [NSIndexPath indexPathForItem:[pager numberOfItemsInSection:0] - 1 inSection:0];
                [UIView performWithoutAnimation:^{
                    [pager performBatchUpdates:^{
                        [pager deleteItemsAtIndexPaths:@[tail]];
                        [pager insertItemsAtIndexPaths:@[[NSIndexPath indexPathForItem:1 inSection:0]]];
                    } completion:nil];
                    [pager layoutIfNeeded];
                }];
                playA(8, 16);
                SGRHarnessSetTransition(blend());
            }
            if (recovery == UnstampedSeek) {
                sample(a, 15, 16, @[b,c], NO, kPlaylist, 1, NAN);
                SGRHarnessSeekCommand(10, 0);
                playA(10, 16);
            }
        });
        stepOnFrame(^{ playA(15, 16); });
        stepUntil([recoveries[recovery] stringByAppendingString:@": artwork acquired"], ^BOOL { return stage() != nil; }, ^{
            check(A, [recoveries[recovery] stringByAppendingString:@" blends on the current pager"],
                  stage() && native(0).hidden && pixels(0.5, 0.5), coverState());
            if (recovery == AppendTail) {
                sg_arrivalTime = 1000;
                SGRHarnessAppendMixItem(pager);
                check(A, @"tail edit leaves the owned pixels in place", stage() && pixels(.5,.5), coverState());
            }
            report(b, 1, 16, @[c], NO, kPlaylist);
            movePager(1);
        });
        stepOnFrame(^{ report(b, 2, 16, @[c], NO, kPlaylist); });
        stepOnFrame(^{
            check(A, recovery == AppendTail ? @"tail insertion permits settled B handback" : [recoveries[recovery] stringByAppendingString:@" hands back to native B"],
                  !stage() && !native(1).hidden && pager.panGestureRecognizer.enabled && pixels(0,1), coverState());
            sg_arrivalTime = 0;
            movePager(0);
        });
    }

    void (^intentCase)(NSString *, BOOL, dispatch_block_t, dispatch_block_t) =
        ^(NSString *name, BOOL restarts, dispatch_block_t issue, dispatch_block_t settled) {
        stepOnFrame(^{ watchA(blend(), 15, 16); });
        stepUntil([name stringByAppendingString:@": A owns the cover"], ^BOOL { return stage() != nil; }, ^{
            weakStage = stage();
            issue();
        });
        stepOnFrame(^{ if (settled) settled(); });
        stepOnFrame(^{ playA(15, 16); });
        stepOnFrame(^{
            check(A, name, !weakStage && (restarts ? stage() && pixels(0.5, 0.5) : coverBack() && pixels(1, 0)), coverState());
        });
    };
    intentCase(@"intervening restart report cannot drop the subsequent forward command", NO, ^{
        backgroundCommand(^{ SGRHarnessSeekCommand(13.5, 0); });
    }, ^{
        backgroundCommand(^{ SGRHarnessSeekCommand(15, 0); });
        playA(13.5, 16);
    });
    intentCase(@"older queued block cannot revive its superseded restart", NO, ^{
        backgroundCommand(^{ SGRHarnessSeekCommand(13.5, 0); });
        SGRHarnessSeekCommand(15, 0);
    }, ^{ playA(13.5, 16); });
    stepOnFrame(^{ watchA(blend(), 14.5, 16); });
    stepUntil(@"stage before same-occurrence facts disappear", ^BOOL { return stage() != nil; }, ^{
        backgroundCommand(^{ SGRHarnessSeekCommand(15, 0); });
        SGRHarnessSetTransition(nil);
    });
    stepOnFrame(^{
        sg_runningSince = CACurrentMediaTime();
        playA(12, 17);
        SGRHarnessSetTransition(facts(@"spotify:track:mixA", @"spotify:track:mixB", SGTransitionKindCrossfade, YES, 14, 17, 0, 3));
    });
    stepUntil(@"revised window after command delivered without facts", ^BOOL { return playing() >= 14.5; }, ^{
        check(A, @"cancellation survives same-occurrence fact loss and revision", coverBack() && pixels(1, 0), coverState());
        sg_playbackTime = playbackTime();
        sg_runningSince = 0;
    });
    intentCase(@"late delivery of a pre-command target sample cannot restart", NO, ^{
        double issueWall = SGRHarnessAdvanceWall(500);
        backgroundCommand(^{ SGRHarnessSeekCommand(13.5, 0); });
        sample(a, 13.5, 16, @[b,c], NO, kPlaylist, 1, issueWall - 0.1);
    }, nil);
    intentCase(@"fresh but incompatible pre-seek trajectory cannot restart", NO, ^{
        backgroundCommand(^{ SGRHarnessSeekCommand(13.25, 0); });
        playA(13.8, 16);
    }, nil);
    intentCase(@"consistent forward sample before main delivery restarts", YES, ^{
        backgroundCommand(^{ SGRHarnessSeekCommand(13.25, 0); });
        sample(a, 13.55, 16, @[b,c], NO, kPlaylist, 1, SGRHarnessAdvanceWall(500));
    }, nil);
    intentCase(@"relative target is not counted twice after its report", YES, ^{
        playA(12, 16);
        backgroundCommand(^{ SGRHarnessSeekCommand(1, 2); });
        playA(13, 16);
    }, nil);
    intentCase(@"relative target does not drift while its main block waits", YES, ^{
        playA(15, 16);
        backgroundCommand(^{ SGRHarnessSeekCommand(-1.1, 2); });
        sg_playbackTime += 0.2;
        SGRHarnessAdvanceWall(200);
    }, ^{ playA(13.9, 16); });
    intentCase(@"relative projection uses the sampled double speed", YES, ^{
        playA(12, 16);
        sample(a, 12, 16, @[b,c], NO, kPlaylist, 2, SGHarnessWallTime());
        sg_playbackTime += 0.5;
        SGRHarnessAdvanceWall(500);
        backgroundCommand(^{ SGRHarnessSeekCommand(0.7, 2); });
        playA(13.7, 16);
    }, nil);
    intentCase(@"elapsed media time does not advance a paused seek base", YES, ^{
        playA(13.6, 16);
        sample(a, 13.6, 16, @[b,c], YES, kPlaylist, 1, SGHarnessWallTime());
        sg_playbackTime += 2;
        SGRHarnessAdvanceWall(2000);
        backgroundCommand(^{ SGRHarnessSeekCommand(-0.1, 2); });
        playA(13.5, 16);
    }, nil);
    intentCase(@"end-relative target uses the duration at ingress", YES, ^{
        backgroundCommand(^{ SGRHarnessSeekCommand(-2.5, 1); });
        playA(13.5, 20);
    }, nil);
    intentCase(@"invalidated duration cannot supply an end-relative target", NO, ^{
        playA(15, 0);
        backgroundCommand(^{ SGRHarnessSeekCommand(-2.5, 1); });
        playA(13.5, 16);
    }, nil);
    intentCase(@"a second relative seek has no base before a report", NO, ^{
        backgroundCommand(^{
            SGRHarnessSeekCommand(-1.2, 2);
            SGRHarnessSeekCommand(-1.5, 2);
        });
    }, ^{ playA(13.5, 16); });

    stepOnFrame(^{ watchA(blend(), 15, 16); });
    stepUntil(@"active lease before the clock rollback", ^BOOL { return stage() != nil; }, ^{
        SGRHarnessAdvanceWall(-3600000);
        playA(14.5, 16);
        check(A, @"clock rollback advances the active mix", stage() && pixels(0.75, 0.25), coverState());
        backgroundCommand(^{ SGRHarnessSeekCommand(13.5, 0); });
        playA(13.5, 16);
        SGRHarnessAdvanceWall(-3600000);
        playA(13.5, 16);
    });
    stepOnFrame(^{
        playA(15, 16);
        check(A, @"rollback revokes undelivered seek evidence", coverBack(), coverState());
        SGRHarnessSeekCommand(-1.5, 2);
        playA(13.5, 16);
    });
    stepOnFrame(^{ playA(15, 16); });
    stepOnFrame(^{
        check(A, @"new relative seek qualifies on rebased clock", stage() && pixels(0.5, 0.5), coverState());
    });

    stepOnFrame(^{
        watchA(longBlend(), 14.5, 20);
    });
    stepUntil(@"incoming image ready for pre-cut acquisition", ^BOOL { return stage() != nil; }, ^{
        playA(10, 14);
        check(A, @"a seek back hands the cover back", coverBack(), coverState());
    });
    stepOnFrame(^{ SGRHarnessStressAcquisition(); playA(13.5, 14); });
    stepOnFrame(^{
        check(A, @"acquires before outStart", stage() && playing() == 13.5, coverState());
        check(A, @"pre-cut still matches A", stage() && stage().subviews.lastObject.alpha == 0 && pixels(1, 0), coverState());
        check(A, @"one acquisition survives synchronous cover layouts", !SGRHarnessLayoutSnapshots() && viewsOf(window, @"SGRMixStageView").count == 1 && pixels(1, 0), coverState());
        UIView *preview = viewsOf(tilt.superview, @"_TtC22Lyrics_NPVContainerKit19LyricsContainerView").firstObject;
        CGPoint middle = CGPointMake(CGRectGetMidX(slot), CGRectGetMidY(slot));
        CGPoint line = [preview convertPoint:CGPointMake(CGRectGetMidX(preview.bounds), CGRectGetMidY(preview.bounds)) toView:window];
        UIView *coverHit = [window hitTest:middle withEvent:nil], *lineHit = [window hitTest:line withEvent:nil];
        check(A, @"active mix leaves the cover and preview touchable", stage() && [coverHit isDescendantOfView:tilt] &&
              preview.bounds.size.height > 0 && [lineHit isDescendantOfView:preview], [NSString stringWithFormat:@"cover %@, preview %@", coverHit, lineHit]);
        [UIView performWithoutAnimation:^{ SGRPlayerReserveCover(tilt, 250); }];
        UIView *on = stage(), *plate = on.superview;
        CGRect resized = [cover convertRect:cover.bounds toView:window];
        check(A, @"stage and shadow track the resized cover", on && resized.size.width == 250 &&
              CGRectEqualToRect(resized, [on convertRect:on.bounds toView:window]) &&
              CGRectEqualToRect(resized, [plate convertRect:plate.bounds toView:window]), NSStringFromCGRect(resized));
        [UIView performWithoutAnimation:^{ SGRPlayerReserveCover(nil, 0); }];
        movePager(0.5);
    });
    stepOnFrame(^{
        check(A, @"stationary during native paging", pixels(1, 0), coverState());
        movePager(0);
        backgroundCommand(^{ SGRHarnessSkipCommand(); });
        report(b, 0, 200, @[c], NO, kPlaylist);
        SGRHarnessSetTransition(nil);
    });
    stepOnFrame(^{
        check(A, @"no flash of landed B", pixels(1, 0), coverState());
        report(b, 3, 200, @[c], NO, kPlaylist);
    });
    stepOnFrame(^{
        check(A, @"stale A command leaves B advancing over native A", stage() && pixels(0.5, 0.5), coverState());
        movePager(1);
    });
    stepOnFrame(^{
        check(A, @"opaque midpoint over the new page", pixels(0.5, 0.5), coverState());
        report(b, 6, 200, @[c], NO, kPlaylist);
    });
    stepOnFrame(^{
        CGPoint middle = [pager convertPoint:CGPointMake(CGRectGetMidX(slot), CGRectGetMidY(slot)) fromView:window];
        check(A, @"settled B takes swipes", pixels(0, 1) && coverBack() && pager.panGestureRecognizer.enabled &&
              [[pager hitTest:middle withEvent:nil] isDescendantOfView:pager], coverState());
        movePager(0);
    });
    stepOnFrame(^{
        watchA(longBlend(), 14.5, 20);
    });
    stepUntil(@"images ready before missed acquisition", ^BOOL { return stage() != nil; }, ^{ playA(10, 14); });
    stepOnFrame(^{
        movePager(1);
    });
    stepOnFrame(^{
        sg_runningSince = CACurrentMediaTime();
        playA(13.2, 14);
    });
    stepUntil(@"A reaches its cut with B already centered", ^BOOL { return playing() >= 13.8; }, ^{
        check(A, @"wake on settled B cannot relabel it A", !stage() && pixels(0, 1), coverState());
        sg_playbackTime = playbackTime();
        sg_runningSince = 0;
        report(b, 0, 200, @[c], NO, kPlaylist);
    });
    stepOnFrame(^{
        check(A, @"native B has landed before facts advance", pixels(0, 1) && coverBack(), coverState());
        SGRHarnessSetTransition(nil);
    });
    stepOnFrame(^{
        check(A, @"missed acquisition never replays A", pixels(0, 1) && coverBack(), coverState());
        movePager(0);
    });
    stepOnFrame(^{
        playA(10, 14);
        freshPager();
        SGRHarnessSetTransition(longBlend());
        backgroundCommand(^{ SGRHarnessSkipCommand(); });
        report(b, 0, 14, @[c], NO, kPlaylist);
        SGRHarnessSetTransition(facts(@"spotify:track:mixB", @"spotify:track:mixC", SGTransitionKindCrossfade, YES, 14, 20, 0, 6));
    });
    stepOnFrame(^{
        movePager(1);
    });
    stepOnFrame(^{
        report(b, 8, 14, @[c], NO, kPlaylist);
        SGRHarnessSetCoverDragging(YES);
        report(b, 13.5, 14, @[c], NO, kPlaylist);
    });
    stepOnFrame(^{
        check(A, @"no acquisition during a drag", !stage() && pixels(0, 1), coverState());
        SGRHarnessSetCoverDragging(NO);
    });
    SGRHarnessFactsObserver *factsObserver = [SGRHarnessFactsObserver new];
    __block double currentBWall;
    stepUntil(@"B owns its next cut after paging and drag release", ^BOOL { return stage() != nil; }, ^{
        check(A, @"B acquired its own cover", pixels(0, 1), coverState());
        weakStage = stage();
        factsObserver.refresh = ^(SPTPlayerState *state) {
            NSString *from = SGURIString(state.track.URI), *to = SGURIString(((SPTPlayerTrack *)state.future.firstObject).URI);
            if (from && to) SGRHarnessSetTransition(facts(from, to, SGTransitionKindCrossfade, YES, 14, 20, 0, 6));
        };
        SGAddPlayerStateObserver(factsObserver);
        currentBWall = SGRHarnessAdvanceWall(500);
        SPTPlayerState *earlierIngress = sampleState(a, 15, 20, @[b,c], NO, kPlaylist, 1, currentBWall);
        backgroundCommand(^{ SGRHarnessSourceReport(sg_reportSource, earlierIngress, YES); });
        sample(b, 17, 20, @[c], NO, kPlaylist, 1, currentBWall);
        CGFloat rgb[3];
        colorAt(window, CGPointMake(CGRectGetMidX(slot), CGRectGetMidY(slot)), rgb);
        check(A, @"equivalent B-to-C facts keep the acquired stage", stage() && stage() == weakStage &&
              rgb[0] < 0.1 && fabs(rgb[1] - 0.5) < 0.12 && fabs(rgb[2] - 0.5) < 0.12, coverState());
    });
    stepOnFrame(^{
        check(A, @"earlier queued ingress cannot replace shared B or its facts", SGPlayerState().track == b &&
              [SGAutoMixCurrentTransition().fromURI isEqual:@"spotify:track:mixB"] && stage() == weakStage && stage(), coverState());
        SGRHarnessSetTransition(longBlend());
        check(A, @"facts still naming A do not cancel B's current plan", stage() && stage() == weakStage, coverState());
        factsObserver.refresh(SGPlayerState());
        SGRHarnessSourceReport(sg_reportSource, sampleState(a, 15, 20, @[b,c], NO, kPlaylist, 1, currentBWall - 0.1), YES);
        sg_playbackTime += 0.5;
    });
    stepOnFrame(^{
        CGFloat rgb[3];
        colorAt(window, CGPointMake(CGRectGetMidX(slot), CGRectGetMidY(slot)), rgb);
        check(A, @"old A cannot refresh the shared B-to-C facts", SGPlayerState().track == b &&
              [SGAutoMixCurrentTransition().toURI isEqual:@"spotify:track:mixC"] && stage() == weakStage && stage() &&
              rgb[0] < 0.1 && rgb[1] > 0.2 && rgb[1] < 0.5 && rgb[2] > 0.5, coverState());
        factsObserver.refresh = nil;
        movePager(2);
        report(c, 6, 200, @[], NO, kPlaylist);
        SGRHarnessSetTransition(nil);
    });
    stepOnFrame(^{
        CGFloat rgb[3];
        colorAt(window, CGPointMake(CGRectGetMidX(slot), CGRectGetMidY(slot)), rgb);
        check(A, @"second mix hands off to native C", coverBack() && rgb[2] > 0.9 && rgb[0] < 0.1 && rgb[1] < 0.1, coverState());
        movePager(0);
    });
    stepOnFrame(^{
        SGRHarnessSetCoverAnimating(YES);
        sg_runningSince = CACurrentMediaTime();
        watchA(blend(), 11.5, 16);
    });
    stepUntil(@"playing into the final second before the lead", ^BOOL { return playing() >= 12.2; }, ^{
        SGRHarnessSetCoverAnimating(NO);
    });
    stepUntil(@"playback inside the lead after silent settlement", ^BOOL { return playing() >= 13.6; }, ^{
        check(A, @"silently settled A anchors before the lead", stage() && pixels(1, 0), coverState());
        sg_playbackTime = playbackTime();
        sg_runningSince = 0;
        playA(8, 16);
    });
    stepOnFrame(^{ check(A, @"native A restored before visibility layout", coverBack(), coverState()); });
    stepOnFrame(^{
        SGRHarnessStressAcquisition();
        sg_playbackTime += 13.5 - playing();
        SGRHarnessVisibilityLayout(pager.superview);
        check(A, @"visibility layout never takes a snapshot", SGRHarnessLayoutSnapshots() == 0 && !stage(), coverState());
    });
    stepUntil(@"coalesced visibility wake owns the cover", ^BOOL { return stage() != nil; }, ^{ playA(8, 16); });
    stepOnFrame(^{ check(A, @"native A restored before replacement", coverBack(), coverState()); });
    stepOnFrame(^{
        UIView *old = cover;
        SGRHarnessRebuildMixSleeve(pager);
        cover = native(0);
        tilt = cover.superview;
        NSUInteger before = SGRHarnessSnapshots();
        playA(13.5, 16);
        check(A, @"replacement A is not snapshotted in its first frame", cover && cover != old && before == SGRHarnessSnapshots() && !stage(), coverState());
    });
    stepUntil(@"replacement A has rendered", ^BOOL { return stage() != nil; }, ^{
        check(A, @"committed replacement supplies the outgoing art", pixels(1, 0), coverState());
        playA(8, 16);
        movePager(1);
    });
    stepOnFrame(^{
        sg_runningSince = CACurrentMediaTime();
        playA(12, 17);
        SGRHarnessSetTransition(facts(@"spotify:track:mixA", @"spotify:track:mixB", SGTransitionKindCrossfade, YES, 15, 17, 0, 2));
    });
    stepUntil(@"revised outgoing window approaches on A", ^BOOL { return playing() >= 14.6; }, ^{
        check(A, @"revised facts never establish B as A", !stage() && pixels(0, 1), coverState());
        sg_playbackTime = playbackTime();
        sg_runningSince = 0;
        movePager(0);
    });
    SPTPlayerTrack *identifiedB = song(@"spotify:track:mixB", @"Low Tide", picture(@"b2b2"));
    [identifiedB setValue:@"playing-b" forKey:@"UID"];
    SGRHarnessServe(picture(@"d4d4"), solid(UIColor.purpleColor));
    __block double bWall;
    stepOnFrame(^{ watchA(blend(), 14, 16); });
    stepUntil(@"A owns before the out-of-order report", ^BOOL { return stage() != nil; }, ^{
        report(b, 1, 200, @[c], NO, kPlaylist);
        bWall = SGHarnessWallTime();
        SGRHarnessSetTransition(nil);
    });
    stepOnFrame(^{
        check(A, @"B is blending before the late A report", stage() && pixels(0.5, 0.5), coverState());
        SGRHarnessSourceReport(sg_reportSource, sampleState(a, 0, 16, @[b,c], NO, kPlaylist, 1, bWall - 0.1), YES);
        sg_playbackTime += 0.25;
    });
    stepOnFrame(^{
        check(A, @"older A report cannot interrupt B's advancing dissolve", stage() && pixels(0.316, 0.684), coverState());
        playA(0, 16);
        check(A, @"newer return to A releases B's lease", coverBack() && pixels(1, 0), coverState());
    });

    __block NSUInteger shotsAtSkip;
    stepOnFrame(^{ watchA(blend(), 14, 16); });
    stepUntil(@"A owns before reload and immediate skip", ^BOOL { return stage() != nil; }, ^{
        shotsAtSkip = SGRHarnessSnapshots();
        [pager reloadData];
        SGRHarnessSkipCommand();
        report(b, 12, 16, @[c], NO, kPlaylist);
        SGRHarnessSetTransition(facts(SGURIString(b.URI), SGURIString(c.URI), SGTransitionKindCrossfade, YES, 14, 16, 0, 2));
        sg_runningSince = CACurrentMediaTime();
    });
    stepUntil(@"B reaches its fade with A still centered", ^BOOL { return playing() >= 15; }, ^{
        sg_playbackTime = playbackTime();
        sg_runningSince = 0;
        check(A, @"skip before the reload wake keeps B native", !stage() && pixels(1,0) && SGRHarnessSnapshots() == shotsAtSkip, coverState());
    });

    enum { CleanPagerFirst, CleanReportFirst, CutBeforePage, ReloadA, ReloadB, ReloadLateB, JumpToC, SkipBackToC, NewContext,
           ReportsBeforePage, ReportsThenBPage, CutWithAStillCentered, CutWithBStillCentered, DoubleSkipBack };
    for (NSInteger order = CleanPagerFirst; order <= DoubleSkipBack; order++) {
    BOOL jump = order >= JumpToC;
    BOOL reload = order >= ReloadA && !jump;
    NSString *context = order == NewContext ? @"spotify:playlist:another" : kPlaylist;
    __block NSUInteger shots;
    if (jump) {
        BOOL doubleBack = order == DoubleSkipBack;
        NSInteger departing = order == SkipBackToC ? 3 : (order == NewContext || doubleBack) ? 2 : 0;
        SPTPlayerTrack *afterC = doubleBack ? b : d;
        stepOnFrame(^{
            watchA(nil, 8, 16);
            SGRHarnessSetCoverAnimating(YES);
            freshPager();
            movePager(departing);
            SGRHarnessSetCoverAnimating(NO);
        });
        if (doubleBack) stepUntil(@"A settled at item two before double skip-back", ^BOOL {
            return [SGRPlayerObservePage(pager).item isEqual:[NSIndexPath indexPathForItem:2 inSection:0]];
        }, ^{ report(a, 8, 16, @[d], NO, context); });
        else stepOnFrame(^{ playA(8, 16); });
        stepOnFrame(^{
            shots = SGRHarnessSnapshots();
            if (order >= ReportsBeforePage) report(b, 1, 16, @[doubleBack ? a : c], NO, context);
            if (order == CutWithAStillCentered) report(x, 1, 16, @[c], NO, context);
            report(c, 12, 16, @[afterC], NO, context);
            SGRHarnessSetTransition(facts(SGURIString(c.URI), SGURIString(afterC.URI), SGTransitionKindCrossfade, YES, 14, 16, 0, 2));
            if (order == CutWithAStillCentered) sg_runningSince = CACurrentMediaTime();
        });
        BOOL cutOnB = order == CutWithBStillCentered || doubleBack;
        if (order == ReportsThenBPage || cutOnB) {
            stepOnFrame(^{ movePager(1); });
            stepUntil(@"green B settles after C has reported", ^BOOL {
                return [SGRPlayerObservePage(pager).item isEqual:[NSIndexPath indexPathForItem:1 inSection:0]] && pixels(0,1);
            }, ^{
                report(c, 12, 16, @[afterC], NO, context);
                if (cutOnB) sg_runningSince = CACurrentMediaTime();
            });
        }
        if (order == CutWithAStillCentered || cutOnB) {
            stepUntil(@"C reaches its fade before its own page arrives", ^BOOL { return playing() >= 15; }, ^{
                sg_playbackTime = playbackTime();
                sg_runningSince = 0;
                NSString *name = doubleBack ? @"double skip-back leaves delayed green B native through C's cut" :
                    cutOnB ? @"C never snapshots the superseded green B" : @"successive unsettled reports never snapshot A as C";
                check(A, name, !stage() && pixels(cutOnB ? 0 : 1, cutOnB ? 1 : 0) && SGRHarnessSnapshots() == shots, coverState());
            });
            continue;
        }
        stepOnFrame(^{
            if (order == NewContext) {
                [pager reloadData];
                [pager layoutIfNeeded];
            } else movePager(2);
        });
    } else {
    stepOnFrame(^{
        SGRHarnessSetMixTracks(@[a,identifiedB,c,d]);
        sg_arrivalTime = 1000;
        watchA(blend(), 13.7, 16);
    });
    stepUntil(@"A owns before B gains its UID", ^BOOL { return stage() != nil; }, ^{
        report(identifiedB, 1, 200, @[c], NO, kPlaylist);
        SGRHarnessSetTransition(nil);
    });
    stepOnFrame(^{
        check(A, @"incoming UID supplied at playback keeps the blend", stage() && pixels(0.5, 0.5), coverState());
        shots = SGRHarnessSnapshots();
        if (order == ReloadB) movePager(1);
    });
    if (reload) stepOnFrame(^{
        SGRHarnessWithholdMixArt(YES);
        [pager reloadData];
        [pager layoutIfNeeded];
        check(A, @"reloadData during the blend never uncovers A", stage() && pixels(0.5, 0.5), coverState());
    });
    stepOnFrame(^{
        if (!reload) movePager(1);
        report(order == CleanReportFirst ? b : identifiedB, 2, 200, @[c], NO, kPlaylist);
    });
    if (reload) {
    stepOnFrame(^{
        check(A, @"invalidated mapping holds opaque B over A", stage() && pixels(0, 1), coverState());
        if (order == ReloadA) movePager(1);
        sg_arrivalTime += 2.9;
        [pager setNeedsLayout];
        [pager layoutIfNeeded];
    });
    stepOnFrame(^{
        check(A, @"reindexed item alone cannot prove handback", stage() && pixels(0, 1), coverState());
        sg_arrivalTime = 1003;
        [pager setNeedsLayout];
        [pager layoutIfNeeded];
    });
    stepOnFrame(^{
        check(A, @"unknown mapping releases at the bounded deadline", !stage() && (order == ReloadLateB ? pixels(1, 0) : pixels(0, 1)), coverState());
        sg_arrivalTime = 0;
        report(identifiedB, 12, 16, @[c], NO, kPlaylist);
        SGRHarnessSetTransition(facts(@"spotify:track:mixB", @"spotify:track:mixC", SGTransitionKindCrossfade, YES, 14, 16, 0, 2));
    });
    stepOnFrame(^{ report(identifiedB, 15, 16, @[c], NO, kPlaylist); });
    stepOnFrame(^{
        check(A, @"unbound B stays native beyond the deadline", !stage() && SGRHarnessSnapshots() == shots, coverState());
        if (order == ReloadLateB) movePager(1);
    });
    if (order == ReloadLateB) stepOnFrame(^{
        check(A, @"B settled after its missed cut", !stage() && pixels(0, 1), coverState());
    });
    }
    stepOnFrame(^{
        sg_arrivalTime = 0;
        if (order == CleanReportFirst)
            check(A, @"a sparse report keeps B's known queue entry for handback", !stage() && !native(1).hidden && pixels(0,1), coverState());
        if (order == CleanPagerFirst || order == ReloadB) movePager(2);
    });
    stepOnFrame(^{
        report(identifiedB, 15, 16, @[c], NO, kPlaylist);
        report(c, 12, 16, @[d], NO, kPlaylist);
        SGRHarnessSetTransition(facts(@"spotify:track:mixC", @"spotify:track:mixD", SGTransitionKindCrossfade, YES, 14, 16, 0, 2));
    });
    if (order == CutBeforePage) {
        stepOnFrame(^{ report(c, 13.7, 16, @[d], NO, kPlaylist); });
        stepOnFrame(^{
            check(A, @"C misses the lead rather than snapshot green B", pixels(0,1) && !stage() && SGRHarnessSnapshots() == shots, coverState());
            movePager(2);
        });
        stepOnFrame(^{
            report(c, 15, 16, @[d], NO, kPlaylist);
            check(A, @"late verified C cannot replay a missed cut", !stage() && SGRHarnessSnapshots() == shots, coverState());
            movePager(0);
        });
        continue;
    }
    if (order != CleanPagerFirst && order != ReloadB) stepOnFrame(^{
        check(A, @"C report cannot snapshot the green B page", !stage() && pixels(0,1) && SGRHarnessSnapshots() == shots, coverState());
        movePager(2);
    });
    }
    if (reload) {
        stepOnFrame(^{
            report(c, 13.7, 16, @[d], NO, context);
            check(A, @"unrendered C stays native after reload", !stage() && SGRHarnessSnapshots() == shots, coverState());
            SGRHarnessWithholdMixArt(NO);
            movePager(0);
        });
        continue;
    }
    stepUntil(@"native C settled before its lead", ^BOOL {
        return [SGRPlayerObservePage(pager).item isEqual:[NSIndexPath indexPathForItem:2 inSection:0]];
    }, ^{ report(c, 12, 16, @[d], NO, context); });
    stepOnFrame(^{
        sg_runningSince = CACurrentMediaTime();
        report(c, 12, 16, @[d], NO, context);
    });
    stepUntil(@"C acquires before its outgoing fade", ^BOOL { return stage() || playing() >= 14; }, ^{
        sg_playbackTime = playbackTime();
        sg_runningSince = 0;
        CGFloat rgb[3];
        colorAt(window, CGPointMake(CGRectGetMidX(slot), CGRectGetMidY(slot)), rgb);
        NSString *name = jump ? (@[@"manual jump binds the landed C", @"skip-back binds the landed C", @"new context binds C at the reloaded index",
                                   @"C binds its own page after B reports without settling", @"C binds blue after the superseded green B settles"])[order - JumpToC] :
            order == CleanPagerFirst ? @"pager-first C inherits blue after planless B" : @"report-first C inherits blue after planless B";
        check(A, name,
              stage() && native(2).hidden && rgb[2] > 0.9 && rgb[0] < 0.12 && SGRHarnessSnapshots() == shots + 1, coverState());
        report(d, 1, 16, @[], NO, context);
    });
    stepOnFrame(^{
        CGFloat rgb[3];
        colorAt(window, CGPointMake(CGRectGetMidX(slot), CGRectGetMidY(slot)), rgb);
        check(A, @"fresh C visibly blends into purple D", stage() && rgb[0] > 0.15 && rgb[0] < 0.4 && rgb[1] < 0.1 && rgb[2] > 0.6, coverState());
        movePager(3);
        report(d, 2, 16, @[], NO, context);
    });
    stepOnFrame(^{
        CGFloat rgb[3];
        colorAt(window, CGPointMake(CGRectGetMidX(slot), CGRectGetMidY(slot)), rgb);
        check(A, @"fresh C hands back to native D", !stage() && rgb[0] > 0.4 && rgb[1] < 0.1 && rgb[2] > 0.4, coverState());
        movePager(0);
    });
    }
    // Acquisition waits for the incoming image. Apply each stop only after the stage owns the slot.
    stepOnFrame(^{ SGRHarnessSetMixTracks(@[a,b,c,d]); watchA(blend(), 13.7, 16); });
    stepUntil(@"fresh pager renders after invalidation", ^BOOL { return stage() != nil; }, ^{
        check(A, @"fresh pager restores verified A artwork", stage() && pixels(1,0), coverState());
        playA(8, 16);
    });
    void (^stops)(NSString *, dispatch_block_t, dispatch_block_t) = ^(NSString *name, dispatch_block_t up, dispatch_block_t stop) {
        stepOnFrame(up);
        stepUntil([name stringByAppendingString:@": the stage up inside the window"], ^BOOL { return stage() != nil; }, ^{
            weakStage = stage();
            wasOn = weakStage != nil;
            stop();
        });
        stepOnFrame(^{
            check(A, name, wasOn && coverBack() && weakStage == nil, [NSString stringWithFormat:@"up before %d, now %@", wasOn, coverState()]);
        });
    };
    stops(@"current B command releases its active dissolve", ^{
        watchA(blend(), 14.2, 16);
    }, ^{
        report(b, 0.5, 200, @[c], NO, kPlaylist);
        SGRHarnessSkipCommand();
        SGRHarnessSetTransition(nil);
        sg_playbackTime += 1;
        [tilt layoutSubviews];
    });
    stepOnFrame(^{
        BOOL restored = coverBack();
        for (UIView *v in pager.superview.subviews) if ([v isKindOfClass:NSClassFromString(@"SGRShadowPlate")]) restored = NO;
        for (UIView *v in viewsOf(pager, @"SGRHarnessMixCover")) restored &= !v.hidden;
        check(A, @"no surviving plate or hidden cover after release", restored, coverState());
        watchA(blend(), 9, 16);
    });
    // The player stops being seen while it stays in the window: a view over the cover hidden, faded out or moved off.
    UIView *(^host)(void) = ^UIView *{ return pager; };
    stops(@"a hidden player hands the cover back", ^{ playA(14.2, 16); }, ^{ host().hidden = YES; });
    stops(@"a faded player hands the cover back", ^{
        host().hidden = NO;
        playA(14.2, 16);
    }, ^{ host().alpha = 0; });
    stops(@"a player moved off screen hands the cover back", ^{
        host().alpha = 1;
        playA(14.2, 16);
    }, ^{ host().transform = CGAffineTransformMakeTranslation(2 * window.bounds.size.width, 0); });
    // The facts change under a running stage while its song still plays: the cover comes back in the same turn.
    __block BOOL handedBack;
    void (^factsChange)(NSString *, dispatch_block_t) = ^(NSString *name, dispatch_block_t change) {
        stepOnFrame(^{
            host().transform = CGAffineTransformIdentity;
            watchA(blend(), 14.2, 16);
        });
        stepUntil([name stringByAppendingString:@": the stage visibly owns the sleeve"], ^BOOL { return stage().window && cover.hidden && pixels(0.9, 0.1); }, ^{
            weakStage = stage();
            change();
            handedBack = coverBack();
        });
        stepOnFrame(^{
            check(A, name, handedBack && weakStage == nil, [NSString stringWithFormat:@"back in the same turn %d, old stage kept %d",
                                                             handedBack, weakStage != nil]);
            playA(9, 16);
        });
    };
    factsChange(@"a new next song hands the cover back", ^{
        report(a, playing(), 16, @[c], NO, kPlaylist);
        SGRHarnessSetTransition(facts(@"spotify:track:mixA", @"spotify:track:mixC", SGTransitionKindCrossfade, YES, 14, 16, 0, 2));
    });
    factsChange(@"facts whose times are no longer known hand the cover back", ^{
        SGRHarnessSetTransition(facts(@"spotify:track:mixA", @"spotify:track:mixB", SGTransitionKindSpotifyAutomix, NO, 0, 0, 0, 0));
    });
    factsChange(@"facts gone hand the cover back", ^{ SGRHarnessSetTransition(nil); });
    stops(@"another song hands the cover back", ^{
        watchA(blend(), 14.2, 16);
    }, ^{
        report(x, 0, 200, @[], NO, kPlaylist);
        SGRHarnessSetTransition(nil);
    });
    stops(@"same URI with a different known UID is not B", ^{
        SGTransitionFacts *plan = blend();
        [plan setValue:@"other-queue-entry" forKey:@"toUID"];
        watchA(plan, 13.5, 16);
    }, ^{
        report(identifiedB, 0.5, 200, @[c], NO, kPlaylist);
    });
    stops(@"user drag gives the pager back", ^{
        watchA(blend(), 13.7, 14);
    }, ^{ SGRHarnessSetCoverDragging(YES); });
    stepOnFrame(^{ SGRHarnessSetCoverDragging(NO); });
    stepOnFrame(^{
        check(A, @"ended drag does not reacquire", coverBack(), coverState());
        watchA(blend(), 13.7, 14);
    });
    stepUntil(@"stage before skip command", ^BOOL { return stage() != nil; }, ^{
        BOOL forwarded = SGRHarnessSkipCommand();
        check(A, @"skip command yields before B reports", forwarded && coverBack(), coverState());
        watchA(blend(), 13.7, 14);
    });
    stepUntil(@"pre-cut stage before the forward seek", ^BOOL { return stage() != nil; }, ^{
        backgroundCommand(^{ SGRHarnessSeekCommand(15, 0); });
        playA(13.8, 16);
    });
    stepOnFrame(^{ playA(15, 16); });
    stepOnFrame(^{
        check(A, @"forward seek ignores the in-flight pre-cut report", coverBack() && pixels(1, 0), coverState());
        watchA(blend(), 13.5, 16);
    });
    stepUntil(@"stage before seek command", ^BOOL { return stage() != nil; }, ^{
        playA(15, 16);
        SGRHarnessSeekCommand(13.5, 0);
        check(A, @"seek command restores A before its report", coverBack(), coverState());
        playA(13.5, 16);
    });
    stepUntil(@"seek into the lead acquires after native A redraws", ^BOOL { return stage() != nil; }, ^{
        check(A, @"seek back into the lead reacquires", stage() && pixels(1, 0), coverState());
        playA(15, 16);
        backgroundCommand(^{ SGRHarnessSeekCommand(13.6, 0); });
        SGRHarnessStressAcquisition();
        playA(13.6, 16);
    });
    stepUntil(@"reported restart reacquired after deferred command", ^BOOL { return stage() != nil; }, ^{
        check(A, @"a qualifying report before command delivery rearms once", pixels(1, 0) && !SGRHarnessLayoutSnapshots() &&
              viewsOf(window, @"SGRMixStageView").count == 1, coverState());
        SGRHarnessPreviousCommand();
        check(A, @"previous command yields before restart", coverBack(), coverState());
        playA(0, 16);
        playA(13.5, 16);
    });
    stepUntil(@"restart acquires after native A redraws", ^BOOL { return stage() != nil; }, ^{
        check(A, @"restarted A mixes on the same plan", stage() && pixels(1, 0), coverState());
        playA(15, 16);
        backgroundCommand(^{
            SGRHarnessSeekCommand(13.5, 0);
            SGRHarnessSeekCommand(15, 0);
        });
        playA(13.5, 16);
    });
    stepOnFrame(^{ playA(15, 16); });
    stepOnFrame(^{
        check(A, @"queued forward seek supersedes queued seek-back", coverBack() && pixels(1, 0), coverState());
        watchA(blend(), 15, 16);
    });
    stepUntil(@"relative seek starts on A at 15 seconds", ^BOOL { return stage() != nil; }, ^{
        backgroundCommand(^{ SGRHarnessSeekCommand(-1.5, 2); });
    });
    stepOnFrame(^{
        check(A, @"relative seek releases before its report", coverBack(), coverState());
        playA(13.5, 16);
    });
    stepOnFrame(^{ playA(14, 16); });
    stepOnFrame(^{
        check(A, @"off-main relative seek-back rearms A", stage() && pixels(1, 0), coverState());
        report(b, 1, 200, @[c], NO, kPlaylist);
        SGRHarnessSetTransition(nil);
    });
    stepOnFrame(^{
        check(A, @"relative seek-back continues into B", stage() && pixels(0.5, 0.5), coverState());
        movePager(1);
        report(b, 2, 200, @[c], NO, kPlaylist);
    });
    stepOnFrame(^{
        check(A, @"relative seek-back hands off to B", coverBack() && pixels(0, 1), coverState());
        movePager(0);
    });
    stepOnFrame(^{ watchA(blend(), 14.2, 16); });
    stepUntil(@"incoming cover ready before render-wait command", ^BOOL { return stage() != nil; }, ^{ playA(8, 16); });
    stepOnFrame(^{ check(A, @"native A restored before render-wait command", coverBack(), coverState()); });
    stepOnFrame(^{
        SGRHarnessRebuildMixSleeve(pager);
        cover = native(0);
        tilt = cover.superview;
        backgroundCommand(^{ SGRHarnessSkipCommand(); });
        playA(13.5, 16);
    });
    stepOnFrame(^{ playA(15, 16); });
    stepOnFrame(^{
        check(A, @"render wait preserves an in-flight skip", coverBack() && pixels(1, 0), coverState());
    });

    NSString *repeatURI = @"spotify:track:mixA";
    SGRHarnessMixTrack *first = (id)song(repeatURI, @"First entry", picture(@"a1a1"));
    SGRHarnessMixTrack *second = (id)song(repeatURI, @"Second entry", picture(@"b2b2"));
    SGRHarnessMixTrack *third = (id)song(repeatURI, @"Third entry", picture(@"c3c3"));
    first.UID = @"entry-a"; second.UID = @"entry-b"; third.UID = @"entry-c";
    for (NSNumber *known in @[@YES, @NO]) {
        stepOnFrame(^{
            SGRHarnessSetMixTracks(@[first,second,third,d]);
            report(x, 0, 16, @[], NO, kPlaylist);
            SGRHarnessSetTransition(nil);
            report(first, 8, 16, @[second, third], NO, kPlaylist);
            freshPager();
            SGTransitionFacts *plan = facts(repeatURI, repeatURI, SGTransitionKindCrossfade, YES, 14, 16, 0, 2);
            if (known.boolValue) [plan setValue:second.UID forKey:@"toUID"];
            SGRHarnessSetTransition(plan);
            report(first, 14.1, 16, @[second, third], NO, kPlaylist);
        });
        stepUntil(@"first repeated entry owns the cut", ^BOOL { return stage() != nil; }, ^{
            report(second, 1, 16, @[third], NO, kPlaylist);
            SGRHarnessSetTransition(nil);
        });
        stepOnFrame(^{
            check(A, known.boolValue ? @"second occurrence of the same URI advances the dissolve" : @"UID-less facts follow the second occurrence",
                  stage() && pixels(0.5, 0.5), coverState());
            if (known.boolValue) {
                movePager(1);
                report(second, 2, 16, @[third], NO, kPlaylist);
            } else report(third, 0.5, 16, @[], NO, kPlaylist);
        });
        stepOnFrame(^{
            check(A, known.boolValue ? @"second repeated entry gets native handback" : @"third occurrence cannot keep the repeated-pair lease",
                  coverBack() && (known.boolValue ? pixels(0, 1) : pixels(1, 0)), coverState());
            movePager(0);
        });
    }
    stepOnFrame(^{
        SGRHarnessSetMixTracks(@[a,b,c,d]);
        watchA(blend(), 13.5, 16);
    });
    __block SGRArtworkLease *retired;
    stepUntil(@"images ready before the interrupted snapshot", ^BOOL { return stage() != nil; }, ^{
        playA(8, 16);
        retired = SGRPlayerAcquireArtwork(SGRPlayerObservePage(pager), [UIView new]);
        HARNESS_CHECK(retired);
        SGRPlayerReleaseArtwork(retired);
        SGRHarnessDuringNextSnapshot(^{
            SGRPlayerSetCoverHidden(YES);
            playA(14.5, 16);
        });
    });
    stepOnFrame(^{ playA(14.5, 16); });
    stepUntil(@"morph interrupted the outgoing snapshot", ^BOOL { return SGRPlayerMorphHoldsCover(); }, ^{
        check(A, @"interrupted acquisition leaves the morph in control", !stage() && cover.alpha == 0, coverState());
        SGRHarnessWithholdMixArt(YES);
        SGRHarnessRebuildMixSleeve(pager);
        SGRHarnessWithholdMixArt(NO);
        cover = native(0);
        tilt = cover.superview;
        [tilt layoutIfNeeded];
        finalDelivery = SGRHarnessImageRequest(cover, a, solid(UIColor.yellowColor));
        shotsBeforeReload = SGRHarnessSnapshots();
        SGRPlayerSetCoverHidden(NO);
        check(A, @"cancelled drag cannot snapshot inline on unhide", SGRHarnessSnapshots() == shotsBeforeReload && !stage(), coverState());
    });
    stepOnFrame(^{
        check(A, @"cancelled drag waits for the replacement's actual write", SGRHarnessSnapshots() == shotsBeforeReload && !stage(), coverState());
        finalDelivery();
        finalDelivery = nil;
    });
    stepOnFrame(^{ HARNESS_CHECK(proven(a)); });
    stepOnFrame(^{
        check(A, @"unhide rearms once from the replacement pixels without a report", stage() && pixels(.84,1) &&
              SGRHarnessSnapshots() == shotsBeforeReload + 1, coverState());
        weakStage = stage();
        SGRPlayerReleaseArtwork(retired);
        SGRPlayerUpdateArtwork(retired, SGURIString(b.URI), nil, nil);
        retired = nil;
        check(A, @"stale token leaves the reacquired blend visible", cover.hidden && pixels(.84,1), coverState());
        playA(8, 16);
        SGRHarnessImageRequest(cover, a, solid(UIColor.redColor))();
    });
    stepOnFrame(^{ check(A, @"native sleeve redrawn before same-turn morph", coverBack() && pixels(1, 0), coverState()); });
    stepOnFrame(^{
        SGRHarnessDuringNextSnapshot(^{
            SGRPlayerSetCoverHidden(YES);
            [tilt layoutSubviews];
        });
        playA(14.5, 16);
        check(A, @"hide inside snapshot cannot install its plate", SGRPlayerMorphHoldsCover() && !stage(), coverState());
    });
    stepOnFrame(^{
        HARNESS_CHECK(((CALayer *)cover.layer.presentationLayer).opacity == 0);
        SGRHarnessDuringNextSnapshot(^{
            check(A, @"snapshot after cancelled drag sees committed sleeve alpha",
                  ((CALayer *)cover.layer.presentationLayer).opacity == 1, coverState());
        });
        SGRPlayerSetCoverHidden(NO);
    });
    stepUntil(@"fresh stage before the delayed seek", ^BOOL { return stage() != nil; }, ^{
        weakStage = stage();
        backgroundCommand(^{ SGRHarnessSeekCommand(8, 0); });
        report(b, 1, 16, @[c], NO, kPlaylist);
        movePager(0.5);
    });
    stepOnFrame(^{
        NSUInteger plates = 0;
        for (UIView *v in pager.superview.subviews) if ([v isKindOfClass:NSClassFromString(@"SGRShadowPlate")]) plates++;
        check(A, @"old seek leaves one stationary advancing plate", plates == 1 && stage() == weakStage &&
              native(0).hidden && native(1).hidden && pixels(0.5, 0.5) &&
              CGRectEqualToRect([stage() convertRect:stage().bounds toView:window], slot), coverState());
        SGRPlayerSetCoverHidden(YES);
        for (NSInteger i = 0; i < 2; i++) {
            UIView *sleeve = native(i), *shadow = viewsOf(sleeve.superview, @"SGRShadowPlate").firstObject;
            check(A, @"mid-page morph keeps each leased sleeve and shadow concealed", sleeve && shadow &&
                  (sleeve.hidden || sleeve.alpha == 0) && (shadow.hidden || shadow.alpha == 0), coverState());
        }
    });
    stepUntil(@"morph owns the cover alone", ^BOOL { return !stage(); }, ^{
        UIView *plate = viewsOf(tilt, @"SGRShadowPlate").firstObject;
        check(A, @"teardown preserves morph concealment", (cover.hidden || cover.alpha == 0) && (plate.hidden || plate.alpha == 0), coverState());
        playA(9, 16);
        SGRPlayerSetCoverHidden(NO);
        HARNESS_CHECK(!native(0).hidden && !native(1).hidden);
        movePager(0);
    });
    enum { NativeDrag, NativeTap, FlyingTap };
    __block CompactContext *closeContext;
    __block _TtC19MainUI_TabBarUIImpl24CompactOverlayTransition *closeTransition;
    __block UIView *playerPage, *originalParent, *oldNeighbor;
    void (^prepareClose)(BOOL) = ^(BOOL interactive) {
        playerPage = background.view.superview.superview;
        originalParent = playerPage.superview;
        closeContext = [CompactContext new];
        closeContext.from = (id)playerPage.nextResponder;
        HARNESS_CHECK(closeContext.from.view == playerPage);
        closeContext.to = [UIViewController new];
        closeContext.containerView = [[UIView alloc] initWithFrame:playerPage.frame];
        [originalParent insertSubview:closeContext.containerView belowSubview:playerPage];
        [closeContext.containerView addSubview:playerPage];
        closeContext.interactive = interactive;
        closeTransition = [_TtC19MainUI_TabBarUIImpl24CompactOverlayTransition new];
        atCapture = ^{ [background viewWillDisappear:YES]; };
    };
    void (^reopen)(void) = ^{
        [originalParent insertSubview:playerPage atIndex:0];
        [closeContext.containerView removeFromSuperview];
        playerPage.frame = originalParent.bounds;
        playerPage.alpha = 1;
        [background viewWillAppear:YES];
        [background viewDidAppear:YES];
        closeContext = nil;
        closeTransition = nil;
        atCapture = nil;
    };
    for (NSInteger route = NativeDrag; route <= FlyingTap; route++) {
        stepOnFrame(^{
            prepareClose(route == NativeDrag);
            if (route == FlyingTap) {
                UIView *card = [[UIView alloc] initWithFrame:CGRectMake(8,697,374,56)];
                [closeContext.containerView insertSubview:card atIndex:0];
                mixCard = card;
                UIView *picture = [[UIView alloc] initWithFrame:CGRectMake(8,8,40,40)];
                [card addSubview:picture]; mixMiniArt = picture;
                SGSetEnabled(SGRKeyPlayerCoverCD, YES);
                SGRPlayerCoverStyleChanged();
            }
            watchA(blend(), 14.5,16);
        });
        stepUntil(@"stage before Spotify starts the compact close", ^BOOL { return !!stage(); }, ^{
            if (route == FlyingTap) {
                movePager(.55);
                oldNeighbor = native(0);
                HARNESS_CHECK(oldNeighbor && native(1));
            }
            if (route == NativeDrag) [closeTransition startInteractiveTransition:closeContext];
            else {
                [closeTransition animateTransition:closeContext];
                [closeTransition->animator pauseAnimation];
            }
            closeTransition->animator.fractionComplete = .5;
        });
        stepOnFrame(^{
            CALayer *drawn = playerPage.layer.presentationLayer;
            HARNESS_CHECK(drawn.opacity > 0 && drawn.opacity < 1 && SGRPlayerClosePending() && !stage());
            if (route != FlyingTap) {
                check(A, route == NativeDrag ? @"native half drag displays the released sleeve" : @"non-morph tap displays the released sleeve",
                      !SGRPlayerMorphHoldsCover() && !cover.hidden && cover.alpha == 1 && innerImage(0).image, coverState());
            } else {
                SGRHarnessReloadMixA(pager);
                UIView *neighbor = native(0);
                HARNESS_CHECK(neighbor && neighbor != oldNeighbor);
                [neighbor.superview layoutIfNeeded];
                UIView *flyer = nil;
                for (UIView *v in closeContext.containerView.subviews) if ([v isKindOfClass:UIImageView.class]) flyer = v;
                BOOL concealed = YES;
                for (NSInteger i = 0; i < 2; i++) {
                    UIView *sleeve = native(i), *shadow = viewsOf(sleeve.superview, @"SGRShadowPlate").firstObject;
                    UIView *disc = viewsOf(sleeve.superview, @"SGRPlayerCoverCDView").firstObject;
                    concealed &= sleeve && shadow && disc && sleeve.alpha == 0 && shadow.alpha == 0 && disc.alpha == 0;
                }
                check(A, @"flying cover alone survives a half-page neighbor replacement",
                      flyer.window && !flyer.hidden && flyer.alpha > 0 && concealed, coverState());
            }
            [closeTransition releaseCancelling:route != NativeTap];
        });
        stepUntil(@"Spotify finished or reversed the compact close", ^BOOL {
            return closeContext.completed && !SGRPlayerMorphHoldsCover();
        }, ^{
            if (route == FlyingTap) {
                UIView *sleeve = native(0);
                UIView *shadow = viewsOf(sleeve.superview, @"SGRShadowPlate").firstObject, *disc = viewsOf(sleeve.superview, @"SGRPlayerCoverCDView").firstObject;
                check(A, @"cancelled flying close restores the replacement sleeve shadow and disc",
                      sleeve.window && !sleeve.hidden && sleeve.alpha == 1 && shadow.alpha == 1 && disc.alpha == 1, coverState());
                SGSetEnabled(SGRKeyPlayerCoverCD, NO);
                SGRPlayerCoverStyleChanged();
            } else if (route == NativeDrag) {
                check(A, @"reversed native drag keeps live artwork", !closeContext.result && cover.window && coverBack(), coverState());
            } else {
                HARNESS_CHECK(closeContext.result);
                [background viewDidDisappear:YES];
            }
            reopen();
            mixCard = mixMiniArt = nil;
            oldNeighbor = nil;
        });
    }
    for (NSNumber *visibilityFirst in @[@YES,@NO]) for (NSNumber *complete in @[@NO,@YES]) {
        stepOnFrame(^{ watchA(blend(), 14.5,16); });
        stepUntil(@"active A before the close animator", ^BOOL { return !!stage(); }, ^{
            shotsBeforeReload = SGRHarnessSnapshots();
            [background viewWillDisappear:YES];
            if (!visibilityFirst.boolValue) SGRPlayerSetCoverHidden(YES);
            background.view.alpha = 0;
            HARNESS_CHECK(SGRPlayerClosePending() && !SGRPlayerIsVisible() && !stage());
            if (visibilityFirst.boolValue) SGRPlayerSetCoverHidden(YES);
            if (complete.boolValue) [background viewDidDisappear:YES];
            SGRHarnessWithholdMixArt(YES);
            SGRHarnessRebuildMixSleeve(pager);
            SGRHarnessWithholdMixArt(NO);
            cover = native(0);
            tilt = cover.superview;
            finalDelivery = SGRHarnessImageRequest(cover, a, solid(UIColor.redColor));
            SGRPlayerSetCoverHidden(NO);
            [background viewWillAppear:YES];
            background.view.alpha = 1;
            [background viewDidAppear:YES];
        });
        stepOnFrame(^{
            HARNESS_CHECK(SGRPlayerIsVisible() && !SGRPlayerClosePending() && !stage());
            finalDelivery();
            finalDelivery = nil;
        });
        stepOnFrame(^{ HARNESS_CHECK(proven(a)); });
        stepOnFrame(^{
            check(A, complete.boolValue ? @"reopened completed close cannot resurrect A" : @"reversed close rearms from the rebuilt sleeve",
                  complete.boolValue ? (!stage() && SGRHarnessSnapshots() == shotsBeforeReload) :
                  (stage() && SGRHarnessSnapshots() == shotsBeforeReload + 1 && pixels(.84,.16)), coverState());
        });
    }
    SPTPlayerTrack *lateC = song(c.URI, c.trackTitle, nil);
    NSString *lateAlbum = @"spotify:album:0000000000000000000003";
    [lateC setValue:@{@"album_uri":lateAlbum} forKey:@"metadata"];
    __block BOOL decodedC;
    extern NSString *SGFixtureAlbum;
    extern NSURL *SGFixtureStill;
    void (^deliverC)(void) = ^{
        decodedC = NO;
        SGFixtureAlbum = lateAlbum;
        SGFixtureStill = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
        HARNESS_CHECK([UIImagePNGRepresentation(solid(UIColor.blueColor)) writeToURL:SGFixtureStill atomically:YES]);
        [NSNotificationCenter.defaultCenter postNotificationName:SGAlbumCoverChanged object:lateAlbum];
        // Both file reads use the serial cover decoder; the stage receives C before this completion.
        SGRLoadTrackCover(SGFixtureStill, ^(UIImage *image) { HARNESS_CHECK(image); decodedC = YES; });
    };
    void (^removeC)(void) = ^{
        HARNESS_CHECK([NSFileManager.defaultManager removeItemAtURL:SGFixtureStill error:nil]);
        SGFixtureStill = nil;
        SGFixtureAlbum = nil;
    };
    stepOnFrame(^{
        prepareClose(YES);
        watchA(nil, 8, 16);
        movePager(1);
        report(b, 8, 16, @[lateC], NO, kPlaylist);
        SGRHarnessSetTransition(facts(b.URI, lateC.URI, SGTransitionKindCrossfade, YES, 14, 16, 0, 2));
    });
    stepUntil(@"B rendered before the cut with no incoming still", ^BOOL { return proven(b); }, ^{
        shotsBeforeReload = SGRHarnessSnapshots();
        report(b, 13.5, 16, @[lateC], NO, kPlaylist);
    });
    stepOnFrame(^{
        HARNESS_CHECK(!stage());
        [closeTransition startInteractiveTransition:closeContext];
        closeTransition->animator.fractionComplete = .5;
        [closeTransition releaseCancelling:NO];
    });
    stepUntil(@"full close while B waits for C", ^BOOL { return closeContext.completed; }, ^{
        [background viewDidDisappear:YES];
        HARNESS_CHECK(closeContext.result && !playerPage.window);
        reopen();
    });
    stepUntil(@"same rendered B visible inside its acquisition window", ^BOOL { return proven(b); }, deliverC);
    stepUntil(@"late C decoded after reopening", ^BOOL { return decodedC; }, ^{
        report(b, 15, 16, @[lateC], NO, kPlaylist);
    });
    stepOnFrame(^{
        check(A, @"a finished close cannot lend its B anchor to late C", !stage() && pixels(0,1) &&
              SGRHarnessSnapshots() == shotsBeforeReload, coverState());
        removeC();
    });
    enum { Intact, Reconfigured, Reparented, Rewritten, ContentRoundTrip, Reused, DifferentWindow, WindowThenWrite, Reordered, AttachmentWrite, ClosedTrack };
    NSArray *reopenCuts = @[@"intact B supplies its first cut after a completed drag",
        @"reconfigured B cannot snapshot after reopen", @"reparented holder cannot snapshot after reopen",
        @"a nil bitmap cannot snapshot after reopen", @"round-trip content cannot snapshot after reopen",
        @"reused B cannot snapshot after reopen", @"unchanged B survives a visit to another window",
        @"off-window reassignment after another window supplies B", @"round-trip proxy order cannot prove B",
        @"on-window B delivered during reattachment supplies the next cut", @"B configured and written while closed supplies the next cut"];
    for (NSInteger change = Intact; change <= ClosedTrack; ++change) {
        __block UIImageView *bitmap;
        __block UICollectionViewCell *cell;
        __block UIView *spare;
        BOOL eligible = change == Intact || change == AttachmentWrite || change == ClosedTrack ||
            change == DifferentWindow || change == WindowThenWrite;
        NSInteger item = change == ClosedTrack ? 0 : 1;
        stepOnFrame(^{
            sg_arrivalTime = 1000;
            prepareClose(YES);
            watchA(blend(), 15, 16);
        });
        stepUntil(@"A owns before incoming B is detached", ^BOOL { return !!stage(); }, ^{
            if (change == ClosedTrack) return;
            report(b, 1, 16, @[c], NO, kPlaylist);
            movePager(1);
            SGRHarnessImageRequest(native(1), b, solid(UIColor.greenColor))();
        });
        stepUntil(@"the current page has rendered during the first blend", ^BOOL { return stage() && proven(change == ClosedTrack ? a : b); }, ^{
            bitmap = innerImage(item);
            cell = cellAt(item);
            if (change == AttachmentWrite) {
                SGRHarnessParentFirstBitmap *front = [[SGRHarnessParentFirstBitmap alloc] initWithFrame:bitmap.frame];
                [bitmap.superview addSubview:front];
                front.image = bitmap.image;
                bitmap = front;
                HARNESS_CHECK(proven(b));
            }
            if (change == Reordered) {
                UIView *holder = bitmap.superview, *proxy = holder.superview;
                spare = [[proxy.class alloc] initWithFrame:proxy.frame];
                UIView *other = [[holder.class alloc] initWithFrame:holder.frame];
                [other addSubview:[UIImageView new]];
                [spare addSubview:other];
                [proxy.superview insertSubview:spare belowSubview:proxy];
                HARNESS_CHECK(proven(b));
            }
            shotsBeforeReload = SGRHarnessSnapshots();
            SGRHarnessWithholdMixArt(YES);
            [closeTransition startInteractiveTransition:closeContext];
            closeTransition->animator.fractionComplete = .5;
            [closeTransition releaseCancelling:NO];
        });
        stepUntil(@"drag completed and removed the intact player subtree", ^BOOL { return closeContext.completed; }, ^{
            [background viewDidDisappear:YES];
            HARNESS_CHECK(closeContext.result && !bitmap.window && [bitmap isDescendantOfView:cell] && !SGRPlayerObservePage(pager));
            UIView *sleeve = [cell valueForKey:@"coverArtView"];
            switch (change) {
                case Reconfigured: [cell setValue:b forKey:@"currentTrack"]; break;
                case Reparented: {
                    UIView *holder = bitmap.superview, *proxy = holder.superview;
                    [holder removeFromSuperview];
                    [proxy addSubview:holder];
                    break;
                }
                case Rewritten: bitmap.image = nil; break;
                case ClosedTrack:
                    report(b, 1, 16, @[c], NO, kPlaylist);
                    [cell setValue:b forKey:@"currentTrack"];
                    SGRHarnessImageRequest(sleeve, b, solid(UIColor.greenColor))();
                    break;
                case ContentRoundTrip:
                    SGRHarnessImageRequest(sleeve, c, nil);
                    SGRHarnessImageRequest(sleeve, b, nil);
                    break;
                case Reused: [cell prepareForReuse]; break;
                case DifferentWindow:
                case WindowThenWrite: {
                    UIWindow *other = [[UIWindow alloc] initWithWindowScene:window.windowScene];
                    [other addSubview:playerPage];
                    HARNESS_CHECK(bitmap.window == other);
                    [playerPage removeFromSuperview];
                    if (change == WindowThenWrite) {
                        HARNESS_CHECK(!bitmap.window);
                        UIImage *installed = bitmap.image;
                        bitmap.image = nil;
                        bitmap.image = installed;
                    }
                    break;
                }
                case Reordered: {
                    UIView *proxy = bitmap.superview.superview;
                    NSUInteger i = [sleeve.subviews indexOfObject:proxy], j = [sleeve.subviews indexOfObject:spare];
                    [sleeve exchangeSubviewAtIndex:i withSubviewAtIndex:j];
                    [sleeve exchangeSubviewAtIndex:j withSubviewAtIndex:i];
                    [spare removeFromSuperview];
                    break;
                }
                case AttachmentWrite: {
                    SGRHarnessParentFirstBitmap *front = (id)bitmap;
                    front.parentWillDeliver = YES;
                    SGRHarnessDeliverOnWindow(bitmap, ^{
                        HARNESS_CHECK(bitmap.window == window);
                        bitmap.image = solid(UIColor.yellowColor);
                        [front parentDelivered];
                    });
                    break;
                }
            }
            if (change == WindowThenWrite) {
                report(b, 8, 16, @[lateC], NO, kPlaylist);
                SGRHarnessSetTransition(facts(b.URI, c.URI, SGTransitionKindCrossfade, YES, 14, 16, 0, 2));
                deliverC();
            } else reopen();
        });
        if (change == WindowThenWrite) stepUntil(@"incoming C is ready before B reattaches", ^BOOL { return decodedC; }, ^{
            SGRHarnessSetCoverAnimating(YES);
            reopen();
        });
        stepOnFrame(^{
            HARNESS_CHECK(!stage() && SGRHarnessSnapshots() == shotsBeforeReload && cell == cellAt(item) &&
                          [bitmap isDescendantOfView:cell] && bitmap.window == window);
            SGRHarnessWithholdMixArt(NO);
            if (change == WindowThenWrite) {
                SGRHarnessSetCoverAnimating(NO);
                report(b, 8, 16, @[lateC], NO, kPlaylist);
                report(b, 13.5, 16, @[lateC], NO, kPlaylist);
                check(A, @"B rewritten off-window cannot snapshot in its first settled frame",
                      proven(b) && !stage() && SGRHarnessSnapshots() == shotsBeforeReload, coverState());
                return;
            }
            report(b, 8, 16, @[c], NO, kPlaylist);
            SGRHarnessSetTransition(facts(b.URI, c.URI, SGTransitionKindCrossfade, YES, 14, 16, 0, 2));
        });
        if (change != WindowThenWrite) stepOnFrame(^{ report(b, 13.5, 16, @[c], NO, kPlaylist); });
        stepUntil(@"first post-reopen cut staged or without rendered B", ^BOOL { return stage() || !proven(b); }, ^{
            BOOL stagedB = stage() && native(item).hidden && pixels(change == AttachmentWrite ? 1 : 0,1) && SGRHarnessSnapshots() == shotsBeforeReload + 1;
            check(A, reopenCuts[change], eligible ? stagedB : (!stage() && SGRHarnessSnapshots() == shotsBeforeReload), coverState());
            if (eligible) {
                report(c, 2, 16, @[d], NO, kPlaylist);
                movePager(2);
            } else {
                if (change == Reused) configure(1, b);
                SGRHarnessImageRequest(native(1), b, solid(UIColor.greenColor))();
                report(b, 15, 16, @[c], NO, kPlaylist);
            }
        });
        if (eligible) {
            stepUntil(@"early handback to C with the deadline frozen", ^BOOL { return !stage() && proven(c); }, ^{
                CGFloat rgb[3];
                colorAt(window, CGPointMake(CGRectGetMidX(slot), CGRectGetMidY(slot)), rgb);
                check(A, @"first post-reopen mix hands back to native blue C", !native(2).hidden && rgb[2] > .9 &&
                      rgb[0] < .1 && rgb[1] < .1 && SGRHarnessSnapshots() == shotsBeforeReload + 1, coverState());
            });
        } else {
            stepOnFrame(^{
                check(A, [reopenCuts[change] stringByAppendingString:@" even with a late render"],
                      proven(b) && !stage() && SGRHarnessSnapshots() == shotsBeforeReload, coverState());
            });
        }
        stepOnFrame(^{
            if (change == AttachmentWrite) [bitmap removeFromSuperview];
            if (change == WindowThenWrite) removeC();
            sg_arrivalTime = 0;
            movePager(0);
        });
    }
    enum { SkipInHold, CloseInHold, ReviseInHold, ExpireInHold };
    for (NSInteger lost = SkipInHold; lost <= ExpireInHold; lost++) {
        stepOnFrame(^{ watchA(blend(), 14.5,16); });
        stepUntil(@"active A before interrupted eligibility", ^BOOL { return stage() != nil; }, ^{
            shotsBeforeReload = SGRHarnessSnapshots();
            SGRPlayerSetCoverHidden(YES);
            finalDelivery = SGRHarnessImageRequest(cover, a, solid(UIColor.redColor));
            if (lost == SkipInHold) report(c, 8,16,@[d],NO,kPlaylist);
            if (lost == CloseInHold) ((UIView *)SGRPlayerField()).hidden = YES;
            if (lost == ReviseInHold) SGRHarnessSetTransition(facts(a.URI,b.URI,SGTransitionKindCrossfade,YES,13,16,0,3));
            if (lost == ExpireInHold) sg_playbackTime += 16 - playing();
            SGRPlayerSetCoverHidden(NO);
            finalDelivery();
            finalDelivery = nil;
            [tilt layoutSubviews];
        });
        stepOnFrame(^{
            check(A, (@[@"skip during morph cannot rearm A", @"completed close cannot rearm A",
                        @"revised plan cannot resume the interrupted snapshot", @"expired window cannot rearm A"])[lost],
                  !stage() && SGRHarnessSnapshots() == shotsBeforeReload, coverState());
            if (lost == CloseInHold) ((UIView *)SGRPlayerField()).hidden = NO;
        });
    }
    stops(@"the player stopping hands the cover back", ^{
        watchA(blend(), 14.2, 16);
    }, ^{ report(a, 14.8, 16, @[b, c], YES, kPlaylist); });
    // The playback clock is held at 14.2 s from here until the stage is back: the stage fetches its incoming cover
    // again before it shows, and on a slow simulator the real clock left the window first (hosted CI: 15.63 s, no stage).
    stops(@"the player closing hands the cover back", ^{
        playA(14.2, 16);
    }, ^{
        SGRHarnessSetTransitionEnds(DBL_MAX);
        [NSNotificationCenter.defaultCenter postNotificationName:SGPlayerTransitionNotification object:nil];
    });
    stepOnFrame(^{
        check(A, @"held back while it closes", coverBack(), coverState());
        SGRHarnessSetTransitionEnds(0);
    });
    stepUntil(@"the stage back once the player is still, inside the window", ^BOOL { return stage() != nil; }, ^{
        check(A, @"back once the player is still, inside the window", stage() != nil, [NSString stringWithFormat:@"at %.2f s: %@", playing(), coverState()]);
        playA(9, 16);
    });
    // The next song does not come: the stage holds the incoming cover, then gives up 3 s after the window ended.
    stepOnFrame(^{
        sg_arrivalTime = 1000;
        watchA(blend(), 15.5, 16);
    });
    stepUntil(@"stage ready before the missing-next-song case", ^BOOL { return stage() != nil; }, ^{
        sg_playbackTime += 17 - playing();
    });
    // Only the scripted clock consumes the 0.5 s left of A and its arrival grace.
    stepUntil(@"incoming artwork fully shown at the end of the window", ^BOOL {
        return stage() && stage().subviews.lastObject.alpha == 1;
    }, ^{ sg_arrivalTime += 0.5 + 2.9; });
    stepOnFrame(^{
        UIView *on = stage();
        CGRect drawn = [cover convertRect:cover.bounds toView:nil];
        CGFloat rgb[3];
        colorAt(window, CGPointMake(CGRectGetMidX(drawn), CGRectGetMidY(drawn)), rgb);
        check(A, @"waits for the next song with its cover", on && on.subviews.lastObject.alpha == 1 && rgb[1] > 0.6 && rgb[0] < 0.4,
              [NSString stringWithFormat:@"2.9 s after the window: %@, the cover's middle %.2f %.2f %.2f", coverState(), rgb[0], rgb[1], rgb[2]]);
        sg_arrivalTime += 0.2;
    });
    stepOnFrame(^{
        check(A, @"gives up when the next song does not come in 3 s", coverBack(), [NSString stringWithFormat:@"3.1 s after the window: %@", coverState()]);
        playA(9, 16);
        sg_arrivalTime = 0;
    });
    stepOnFrame(^{
        sg_arrivalTime = 1000;
        watchA(blend(), 13.5, 14);
    });
    stepUntil(@"owns A before the stalled cut", ^BOOL { return stage() != nil; }, ^{
        playA(14, 14);
        sg_playbackTime += 2;
        sg_arrivalTime += 5;
    });
    stepOnFrame(^{
        check(A, @"stalled shortened clock never advances to B", stage() && pixels(1, 0), coverState());
        sg_arrivalTime += 1;
    });
    stepOnFrame(^{
        check(A, @"stalled cut releases the snapshot", coverBack(), coverState());
        playA(9, 16);
        sg_arrivalTime = 0;
    });

    // Arm one fresh blend and prove its incoming cover loaded before checking holds;
    // Seeking before the lead returns to watching with the incoming image ready.
    stepOnFrame(^{
        watchA(blend(), 14.2, 16);
    });
    stepUntil(@"incoming artwork loaded before hold checks", ^BOOL {
        return stage() != nil && cover.hidden;
    }, ^{ playA(9, 16); });
    stepUntil(@"stage cleared after seeking back before hold checks", ^BOOL {
        return coverBack();
    }, ^{});

    // Each hold: set, then the song inside its window, then nothing over the cover, then cleared before the window.
    NSArray *holds = @[
        @[@"held back: the lyrics up", ^{ if (!SGRPlayerLyricsOpen()) SGRPlayerToggleLyrics(); }, ^{ if (SGRPlayerLyricsOpen()) SGRPlayerToggleLyrics(); }],
        @[@"held back: the app not active", ^{ sg_inactive = YES; }, ^{ sg_inactive = NO; }],
        @[@"held back: the wide layout", ^{ window.traitOverrides.verticalSizeClass = UIUserInterfaceSizeClassCompact; },
          ^{ [window.traitOverrides removeTrait:UITraitVerticalSizeClass.class]; }],
        @[@"held back: motion or lyric stage owns the cover", ^{ SGRPlayerLyricStageTakesCover(YES); }, ^{ SGRPlayerLyricStageTakesCover(NO); }],
        @[@"held back: the player not on screen", ^{ pager.hidden = YES; }, ^{ pager.hidden = NO; }],
        @[@"held back: Reduce Motion", ^{ SGRHarnessSetReduceMotion(YES); }, ^{ SGRHarnessSetReduceMotion(NO); }],
    ];
    for (NSArray *hold in holds) {
        stepOnFrame((dispatch_block_t)hold[1]);
        stepOnFrame(^{ playA(14.2, 16); });
        stepOnFrame(^{
            NSString *name = hold[0];
            BOOL set = YES;
            if ([name containsString:@"Reduce Motion"]) set = UIAccessibilityIsReduceMotionEnabled();
            if ([name containsString:@"wide"]) set = cover.traitCollection.verticalSizeClass == UIUserInterfaceSizeClassCompact;
            if ([name containsString:@"lyrics"]) set = SGRPlayerLyricsOpen();
            check(A, name, set && coverBack(), [NSString stringWithFormat:@"%@%@", set ? @"" : @"the hold did not take; ", coverState()]);
            playA(9, 16);
            ((dispatch_block_t)hold[2])();
        });
        stepUntil(@"previous playback hold cleared", ^BOOL {
            return !SGRPlayerLyricsOpen() && !SGRPlayerIsTransitioning() && cover.traitCollection.verticalSizeClass != UIUserInterfaceSizeClassCompact;
        }, ^{});
    }
    stepOnFrame(^{ report(a, 14.2, 16, @[b, c], NO, kDJ); });
    stepOnFrame(^{
        check(A, @"held back: the AI DJ", coverBack(), coverState());
        playA(9, 16);
        SGRHarnessSetTransition(facts(@"spotify:track:mixA", @"spotify:track:mixB", SGTransitionKindSpotifyAutomix, NO, 14, 16, 0, 2));
        playA(14.2, 16);
    });
    stepOnFrame(^{
        check(A, @"held back: unknown times", coverBack(), coverState());
        playA(9, 16);
    });
    // Up again with nothing holding it, then the player taken out of the window.
    stepOnFrame(^{
        // Artwork readiness is asynchronous; keep the fixture inside the outgoing window while waiting.
        watchA(blend(), 14.2, 16);
    });
    stepUntil(@"artwork stage up before removing the player", ^BOOL{
        return stage() != nil && cover.hidden;
    }, ^{
        weakStage = stage();
        wasOn = weakStage != nil;
        [window.rootViewController.view.subviews.firstObject removeFromSuperview];
    });
    stepUntil(@"removed player's stage released", ^BOOL { return !weakStage && cover.alpha == 1; }, ^{
        check(A, @"no stage kept once the player is gone", wasOn && weakStage == nil && cover.alpha == 1,
              [NSString stringWithFormat:@"up before %d, stage kept %d, cover alpha %.2f", wasOn, weakStage != nil, cover.alpha]);
    });
    stepOnFrame(^{
        BOOL pass = sg_right == sg_checks;
        NSLog(@"[harness] automix checks: %lu of %lu right -- %@", (unsigned long)sg_right, (unsigned long)sg_checks, pass ? @"PASS" : @"FAIL");
        exit(pass ? 0 : 1);
    });
    runSteps();
}
