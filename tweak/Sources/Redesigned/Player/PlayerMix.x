#import <TargetConditionals.h>
#if defined(SG_MEDIA_CLOCK) && TARGET_OS_SIMULATOR && !defined(SG_WALL_CLOCK)
#define SG_WALL_CLOCK SGHarnessWallTime
#endif
#import "Shared/SGMediaClock.h"
#import "Shared/AnimatedArtwork/SGAlbumCovers.h"
#import <os/lock.h>
#ifdef SG_WALL_CLOCK
extern CFAbsoluteTime SG_WALL_CLOCK(void);
#else
#define SG_WALL_CLOCK CFAbsoluteTimeGetCurrent
#endif
// PlayerMix.h says what this is for.
//
// The facts are read again on their notification and on every player report (reconcile). The last facts with known
// times are kept: when their next song starts playing as their song reaches its window (a skip there is no blend),
// that blend's incoming window is the new song's until playback passes it.
//
// The bands: views of the mod's at the back of Spotify's slider, behind its track and knob, each a flat segment of
// the track's own thickness in a faint white, so they lighten the unplayed bar and never show over the played part.
// Only an end that is the bar's own end is rounded, as the bar's cap is. A time of the song sits where the knob's
// center is at that time, the bar's own ends standing for the start and the end. Spotify keeps three such sliders in
// the tree at once (the full player's, the now playing bar's and the sticky header's, the last two hidden while the
// player shows), so each slider has its own pair, put into it once and never moved, and a hidden slider does nothing.
// A pair is placed again only when the facts, the options, the song's length, its slider's bounds or its track
// (thicker while scrubbed) changed, and placing it sets frames only, which lays out nothing again.
//
// A stationary lease blends the rendered outgoing cover into the prefetched next cover using the playing song's
// clock. Opaque incoming artwork stays until the expected page settles or the handback deadline expires.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/AutoMix/AutoMixPreview.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "Player.h"
#import "PlayerMix.h"

// UID is an NSString on SPTPlayerTrack (Spotify 9.1.90); older builds without it keep nil (SGTransitionFacts.m).
@interface SPTPlayerTrack (SGRMixIdentity)
@property (nonatomic, readonly) NSString *UID;
@end

static BOOL sg_progressOn, sg_queueOn, sg_artworkOn;

static void readOptions(void) {
    sg_progressOn = SGFlag(SGKeyAutoMixShowProgress, NO);
    sg_queueOn = SGFlag(SGKeyAutoMixShowQueue, NO);
    sg_artworkOn = SGFlag(SGKeyAutoMixArtwork, NO);
}

BOOL SGRMixShowsQueue(void) {
    return sg_queueOn;
}

NSString *SGRPlayerTrackUID(SPTPlayerTrack *track) {
    id value = [track respondsToSelector:@selector(UID)] ? track.UID : nil;
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}

static BOOL compatibleUID(NSString *a, NSString *b) {
    return !a.length || !b.length || [a isEqual:b];
}

BOOL SGRMixTrackIs(SPTPlayerTrack *track, NSString *uri, NSString *uid) {
    static Class trackClass;
    if (!trackClass) trackClass = NSClassFromString(@"SPTPlayerTrack");
    if (!uri || ![track isKindOfClass:trackClass] || ![SGURIString(track.URI) isEqualToString:uri]) return NO;
    return compatibleUID(SGRPlayerTrackUID(track), uid);
}

// Where playback is in the song now, read as the lyrics read it (Shared/Lyrics/KaraokeSource.x).
static double positionOf(SPTPlayerState *state) {
    return state.isPaused ? state.positionAsOfTimestamp : state.position;
}

#pragma mark - the facts

// A next song that starts this far before its blend's outgoing window was skipped to, not blended into.
static const NSTimeInterval kArrivalSlack = 1;

static SGTransitionFacts *sg_facts;     // as last read
static SGTransitionFacts *sg_arrived;   // a blend with known times whose next song is playing, until it passes its window
static SPTPlayerState *sg_fromReport;   // the last report of sg_facts' song, for where it stood when the next one came
static NSUInteger sg_generation;        // advances with every change the bands draw from
static NSHashTable<UISlider *> *sg_sliders;  // every progress slider laid out, weakly

@class SGRMixStage;
static SGRMixStage *sg_mixStage;
static void updateTransitionIndicator(void);
typedef struct {
    uint64_t epoch, sequence;
    BOOL positionValid, durationValid;
    double position, mediaTime, rate, duration, restartBefore;
} SGRCommandClock;

typedef struct {
    uint64_t epoch, serial, watermark;
    double issueMediaTime, issueWallTime, target, rate, restartBefore;
    BOOL restartable, delivered;
    uint64_t evidenceSequence;
    double evidenceWallTime, evidencePosition;
} SGRCommandIntent;

static os_unfair_lock sg_clockLock = OS_UNFAIR_LOCK_INIT;
static SGRCommandClock sg_clock = {.restartBefore = NAN};
static SGRCommandIntent sg_latest;
static NSString *sg_playURI, *sg_playUID;
static NSDate *sg_reportTime;
static double sg_reportPosition;
static void stageFollows(void);
static double sg_latestReportWall = -INFINITY;
static SPTPlayerState *sg_acceptedState;
static void acceptStageReport(void);
static void occurrenceChanged(uint64_t epoch);
static BOOL stateHolds(SPTPlayerState *state);

static BOOL playing(NSString *uri, NSString *uid) {
    return uri && [uri isEqual:sg_playURI] && compatibleUID(uid, sg_playUID);
}

static BOOL sameTransitionFacts(SGTransitionFacts *a, SGTransitionFacts *b) {
    if (a == b) return YES;
    return a && b && [a.fromURI isEqual:b.fromURI] && [a.toURI isEqual:b.toURI] &&
        (a.fromUID == b.fromUID || [a.fromUID isEqual:b.fromUID]) && (a.toUID == b.toUID || [a.toUID isEqual:b.toUID]) &&
        a.kind == b.kind && a.timesKnown == b.timesKnown && a.outStart == b.outStart && a.outEnd == b.outEnd &&
        a.inStart == b.inStart && a.inEnd == b.inEnd;
}

// Where the song of the last report stood at `state`'s time.
static double fromPositionAt(SPTPlayerState *state) {
    SPTPlayerState *last = sg_fromReport;
    double elapsed = last.isPaused ? 0 : [state.timestamp timeIntervalSinceDate:last.timestamp] * last.playbackSpeed;
    return last.positionAsOfTimestamp + elapsed;
}

static void layOutSliders(void) {
    for (UISlider *slider in sg_sliders.allObjects) [slider setNeedsLayout];
}

static void bandsChanged(void) {
    sg_generation++;
    layOutSliders();
}

static void reconcile(BOOL report) {
    SPTPlayerState *state = SGPlayerState();
    double wall = state.timestamp ? state.timestamp.timeIntervalSinceReferenceDate : NAN;
    NSString *uri = SGURIString(state.track.URI), *uid = SGRPlayerTrackUID(state.track);
    BOOL differentURI = !(uri == sg_playURI || [uri isEqual:sg_playURI]);
    BOOL changedOccurrence = differentURI || !compatibleUID(uid, sg_playUID);
    sg_acceptedState = state;
    if (changedOccurrence) {
        sg_playURI = uri.copy;
        sg_playUID = uid.copy;
        sg_reportTime = nil;
        sg_latestReportWall = -INFINITY;
    } else if (!sg_playUID && uid) sg_playUID = uid.copy;
    BOOL distinct = report && state && (![state.timestamp isEqual:sg_reportTime] || state.positionAsOfTimestamp != sg_reportPosition);
    BOOL rollback = distinct && isfinite(wall) && isfinite(sg_latestReportWall) && wall < sg_latestReportWall;
    BOOL fresh = distinct && isfinite(wall) && wall > sg_latestReportWall;
    if (distinct) {
        if (isfinite(wall)) sg_latestReportWall = wall;
        sg_reportTime = state.timestamp;
        sg_reportPosition = state.positionAsOfTimestamp;
    }
    double duration = state.duration, speed = state.playbackSpeed;
    double rate = !state || stateHolds(state) || speed <= 0 ? 0 : speed;
    double position = positionOf(state), media = SG_MEDIA_CLOCK();
    BOOL validDuration = state && isfinite(duration) && duration > 0;
    os_unfair_lock_lock(&sg_clockLock);
    if (changedOccurrence) {
        ++sg_clock.epoch;
        sg_clock.positionValid = sg_clock.durationValid = NO;
        sg_clock.restartBefore = NAN;
    }
    uint64_t epoch = sg_clock.epoch;
    BOOL currentIntent = sg_latest.serial && sg_latest.epoch == epoch;
    if (rollback && currentIntent) {
        sg_latest.restartable = NO;
        sg_latest.evidenceSequence = 0;
    }
    if (changedOccurrence || report || rate != sg_clock.rate || validDuration != sg_clock.durationValid ||
        (validDuration && duration != sg_clock.duration)) {
        sg_clock.durationValid = validDuration;
        if (validDuration) sg_clock.duration = duration;
        sg_clock.position = position;
        sg_clock.mediaTime = media;
        sg_clock.rate = rate;
        if (changedOccurrence || report)
            sg_clock.positionValid = state && isfinite(rate) && isfinite(position) && position >= 0;
    }
    if (distinct) ++sg_clock.sequence;
    if (currentIntent && sg_latest.restartable && !sg_latest.evidenceSequence &&
        sg_clock.sequence > sg_latest.watermark && fresh && wall > sg_latest.issueWallTime) {
        // Spotify transports seek targets in milliseconds.
        const double epsilon = 0.001;
        double allowance = rate > 0 && isfinite(sg_latest.rate) ? MAX(0., wall - sg_latest.issueWallTime) * sg_latest.rate : 0;
        if (sg_reportPosition >= sg_latest.target - epsilon && sg_reportPosition <= sg_latest.target + allowance + epsilon &&
            sg_reportPosition < sg_latest.restartBefore) {
            sg_latest.evidenceSequence = sg_clock.sequence;
            sg_latest.evidenceWallTime = wall;
            sg_latest.evidencePosition = sg_reportPosition;
        }
    }
    os_unfair_lock_unlock(&sg_clockLock);
    if (changedOccurrence) occurrenceChanged(epoch);
    SGTransitionFacts *now = SGAutoMixCurrentTransition();
    BOOL changed = NO;
    if ((!now || playing(now.fromURI, now.fromUID)) && !sameTransitionFacts(now, sg_facts)) {
        SGTransitionFacts *before = sg_facts;
        if (before.timesKnown && before.inEnd > before.inStart && SGRMixTrackIs(state.track, before.toURI, before.toUID)
            && sg_fromReport && fromPositionAt(state) >= before.outStart - kArrivalSlack) {
            sg_arrived = before;
        }
        sg_facts = now;
        sg_fromReport = nil;
        changed = YES;
    }
    if (sg_facts && SGRMixTrackIs(state.track, sg_facts.fromURI, sg_facts.fromUID)) sg_fromReport = state;
    if (sg_arrived && (!SGRMixTrackIs(state.track, sg_arrived.toURI, sg_arrived.toUID) || positionOf(state) >= sg_arrived.inEnd)) {
        sg_arrived = nil;
        changed = YES;
    }
    if (changed) bandsChanged();
    if (distinct) acceptStageReport();
    stageFollows();
}

#pragma mark - the bands

static const CGFloat kBandWhiteAlpha = 0.2;

@interface SGRMixBand : UIView
@end
@implementation SGRMixBand
@end

static SGRMixBand *makeBand(void) {
    SGRMixBand *band = [SGRMixBand new];
    band.userInteractionEnabled = NO;
    band.isAccessibilityElement = NO;
    band.backgroundColor = [UIColor colorWithWhite:1 alpha:kBandWhiteAlpha];
    return band;
}

// One slider's pair, in it from when it is made, and what it was last placed by.
@interface SGRMixBands : NSObject
@property (nonatomic, readonly) SGRMixBand *outgoing, *incoming;
@property (nonatomic) BOOL placed;
@property (nonatomic) BOOL reversed;
@property (nonatomic) CGRect track;
@property (nonatomic) CGFloat start, end;
@property (nonatomic) double duration;
@property (nonatomic) NSUInteger generation;
@end

@implementation SGRMixBands
- (instancetype)initIn:(UISlider *)slider {
    if (!(self = [super init])) return nil;
    _outgoing = makeBand();
    _incoming = makeBand();
    _outgoing.hidden = YES;
    _incoming.hidden = YES;
    [slider insertSubview:_outgoing atIndex:0];
    [slider insertSubview:_incoming atIndex:0];
    return self;
}

- (void)hide {
    _outgoing.hidden = YES;
    _incoming.hidden = YES;
    _placed = NO;
}
@end

static char kBandsKey;

static SGRMixBands *bandsOf(UISlider *slider) {
    return objc_getAssociatedObject(slider, &kBandsKey);
}

void SGRPlayerInsertRestingRail(UISlider *slider, UIView *rail) {
    // SponsorBlock mounts above the episode bar, or at index zero without one.
    Class marks = NSClassFromString(@"SGSponsorBlockMarks"), episode = NSClassFromString(@"_TtCO17NowPlaying_ECMKit11ProgressBar9AudioView");
    for (UIView *view in slider.subviews.reverseObjectEnumerator) {
        if ([view isKindOfClass:SGRMixBand.class] || [view isKindOfClass:marks] || [view isKindOfClass:episode]) {
            [slider insertSubview:rail aboveSubview:view];
            return;
        }
    }
    [slider insertSubview:rail atIndex:0];
}

// Hidden itself or under a hidden view, as Spotify keeps the sliders not shown (alpha is not asked: a faded player
// comes back by its alpha without laying its slider out again).
static BOOL hiddenUp(UIView *view) {
    for (UIView *v = view; v; v = v.superview) {
        if (v.hidden) return YES;
    }
    return NO;
}

static CGFloat thumbCentre(UISlider *slider, CGRect bounds, CGRect track, float value) {
    return CGRectGetMidX([slider thumbRectForBounds:bounds trackRect:track value:value]);
}

// The x of `seconds` into a song `duration` long.
static CGFloat barX(CGFloat start, CGFloat end, CGRect track, BOOL reversed, double seconds, double duration) {
    double share = seconds / duration;
    if (share <= 0) return reversed ? CGRectGetMaxX(track) : CGRectGetMinX(track);
    if (share >= 1) return reversed ? CGRectGetMinX(track) : CGRectGetMaxX(track);
    return start + share * (end - start);
}

// The band over `from` to `to` seconds of the song, at the back of its slider; hidden for a window that is not one.
static void placeBand(SGRMixBand *band, CGFloat minimum, CGFloat maximum, CGRect track, BOOL reversed, double from, double to, double duration) {
    if (!(duration > 0 && to > from)) {
        band.hidden = YES;
        return;
    }
    CGFloat start = barX(minimum, maximum, track, reversed, MAX(0, from), duration), end = barX(minimum, maximum, track, reversed, MIN(duration, to), duration);
    band.frame = CGRectMake(reversed ? end : start, CGRectGetMinY(track), reversed ? start - end : end - start, track.size.height);
    CACornerMask caps = 0;
    CACornerMask left = kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner, right = kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner;
    if (from <= 0) caps |= reversed ? right : left;
    if (to >= duration) caps |= reversed ? left : right;
    band.layer.maskedCorners = caps;
    band.layer.cornerRadius = caps ? track.size.height / 2 : 0;
    band.hidden = NO;
}

void SGRPlayerMixSliderLaidOut(UISlider *slider, BOOL fullPlayer) {
    [sg_sliders addObject:slider];
    SGRMixBands *bands = bandsOf(slider);
    if (!sg_progressOn || !slider.window || hiddenUp(slider)) {
        [bands hide];
        return;
    }
    SPTPlayerState *state = sg_acceptedState;
    SGTransitionFacts *facts = sg_facts, *arrived = sg_arrived;
    BOOL outgoing = facts.timesKnown && SGRMixTrackIs(state.track, facts.fromURI, facts.fromUID);
    // A slider gets its pair once there is a window to show.
    if (!bands && !outgoing && !arrived) return;
    CGRect bounds = slider.bounds, track = [slider trackRectForBounds:bounds];
    double duration = state.duration;
    CGFloat start = thumbCentre(slider, bounds, track, slider.minimumValue), end = thumbCentre(slider, bounds, track, slider.maximumValue);
    BOOL reversed = fullPlayer && start > end;
    if (bands.placed && bands.generation == sg_generation && bands.duration == duration && bands.start == start && bands.end == end && bands.reversed == reversed
        && CGRectEqualToRect(bands.track, track)) return;
    if (!bands) {
        bands = [[SGRMixBands alloc] initIn:slider];
        objc_setAssociatedObject(slider, &kBandsKey, bands, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    bands.placed = YES;
    bands.generation = sg_generation;
    bands.duration = duration;
    bands.start = start;
    bands.end = end;
    bands.track = track;
    bands.reversed = reversed;
    placeBand(bands.outgoing, start, end, track, reversed, outgoing ? facts.outStart : 0, outgoing ? facts.outEnd : 0, duration);
    placeBand(bands.incoming, start, end, track, reversed, arrived.inStart, arrived.inEnd, duration);
}

#pragma mark - the stage's view

// The two covers' cross-dissolve: both whole, in the cover's place, the stage's rounded shape their only clip, so no
// edge of either crosses the other.
@interface SGRMixStageView : UIView
- (void)setIncomingImage:(UIImage *)image;
@end

@interface SGRMixTransitionPill : UIView
@end

@implementation SGRMixTransitionPill {
    UIImageView *_symbol;
    UILabel *_label;
}

- (instancetype)init {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.78];
    self.layer.cornerRadius = 14;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.clipsToBounds = YES;
    self.userInteractionEnabled = NO;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitStaticText;
    self.accessibilityLabel = SGL(@"settings.automix.indicator.accessibility", @"AutoMix transition in progress");

    UIImageSymbolConfiguration *configuration =
        [UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightSemibold];
    _symbol = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"waveform" withConfiguration:configuration]];
    _symbol.tintColor = UIColor.whiteColor;
    _symbol.contentMode = UIViewContentModeScaleAspectFit;
    _label = [UILabel new];
    _label.text = SGL(@"settings.automix.indicator.label", @"AutoMix");
    _label.textColor = UIColor.whiteColor;
    _label.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleCaption1]
        scaledFontForFont:[UIFont systemFontOfSize:11 weight:UIFontWeightSemibold]];
    _label.adjustsFontForContentSizeCategory = YES;
    [self addSubview:_symbol];
    [self addSubview:_label];
    return self;
}

- (CGSize)intrinsicContentSize {
    CGSize label = [_label sizeThatFits:CGSizeMake(CGFLOAT_MAX, 20)];
    return CGSizeMake(8 + 14 + 5 + ceil(label.width) + 8, 28);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _symbol.frame = CGRectMake(8, (self.bounds.size.height - 14) / 2, 14, 14);
    CGSize label = [_label sizeThatFits:CGSizeMake(CGFLOAT_MAX, 20)];
    _label.frame = CGRectMake(27, (self.bounds.size.height - ceil(label.height)) / 2,
                              MAX(0, self.bounds.size.width - 35), ceil(label.height));
}

@end

@implementation SGRMixStageView {
    UIView *_outgoing;
    UIImageView *_incoming;
}

- (instancetype)initWithOutgoing:(UIView *)outgoing incoming:(UIImage *)incoming {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    self.clipsToBounds = YES;
    self.layer.cornerRadius = SGRRadiusArtwork;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    _outgoing = outgoing;
    _incoming = [[UIImageView alloc] initWithImage:incoming];
    SGAlbumCoverMarkOwnedImageView(_incoming);
    _incoming.contentMode = UIViewContentModeScaleAspectFill;
    _incoming.clipsToBounds = YES;
    [self addSubview:_outgoing];
    [self addSubview:_incoming];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _outgoing.frame = self.bounds;
    _incoming.frame = self.bounds;
}

// `progress` 0 is the outgoing cover alone, 1 the incoming one.
- (void)setOutgoingImage:(UIImage *)image {
    if ([_outgoing isKindOfClass:UIImageView.class]) { ((UIImageView *)_outgoing).image = image; return; }
    UIImageView *replacement = [[UIImageView alloc] initWithImage:image];
    SGAlbumCoverMarkOwnedImageView(replacement);
    replacement.contentMode = UIViewContentModeScaleAspectFill;
    replacement.clipsToBounds = YES;
    replacement.frame = _outgoing.frame;
    replacement.alpha = _outgoing.alpha;
    [self insertSubview:replacement belowSubview:_incoming];
    [_outgoing removeFromSuperview];
    _outgoing = replacement;
}
- (void)setIncomingImage:(UIImage *)image { _incoming.image = image; }

- (void)show:(CGFloat)progress {
    CGFloat eased = progress * progress * (3 - 2 * progress);
    _incoming.alpha = eased;
}

@end

#pragma mark - a track's cover

NSArray<NSURL *> *SGRPlayerNativeCoverURLs(SPTPlayerTrack *track) {
    NSDictionary *metadata = [track respondsToSelector:@selector(metadata)] ? track.metadata : nil;
    if (![metadata isKindOfClass:NSDictionary.class]) return @[];
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    for (NSString *field in @[@"image_xlarge_url", @"image_large_url", @"image_url"]) {
        id value = metadata[field];
        if (![value isKindOfClass:NSString.class] || ![value length]) continue;
        NSString *local = SGLocalFileCoverInURL(value);
        NSURL *url = nil;
        if (local) url = [NSURL fileURLWithPath:local];
        else if ([value hasPrefix:@"https://"]) url = [NSURL URLWithString:value];
        else if ([value hasPrefix:@"spotify:image:"]) url = [NSURL URLWithString:[@"https://i.scdn.co/image/" stringByAppendingString:[value substringFromIndex:14]]];
        if (url) [urls addObject:url];
    }
    return urls;
}

static NSURL *SGRPlayerNativeCoverURL(SPTPlayerTrack *track, BOOL small) {
    NSArray<NSURL *> *urls = SGRPlayerNativeCoverURLs(track);
    return small ? urls.lastObject : urls.firstObject;
}

NSURL *SGRPlayerTrackCoverURL(SPTPlayerTrack *track, NSString *album, BOOL small) {
    return SGAlbumCoverStillURL(album) ?: SGRPlayerNativeCoverURL(track, small);
}

static dispatch_queue_t coverQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("spotifyglass.redesign.player.covers", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

static NSURLSession *coverSession(void) {
    static NSURLSession *session;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.defaultSessionConfiguration;
        configuration.requestCachePolicy = NSURLRequestReturnCacheDataElseLoad;
        configuration.timeoutIntervalForRequest = 20;
        session = [NSURLSession sessionWithConfiguration:configuration];
    });
    return session;
}

NSProgress *SGRLoadTrackCover(NSURL *url, void (^done)(UIImage *image)) {
    if (!url) {
        done(nil);
        return nil;
    }
    NSProgress *progress = [NSProgress discreteProgressWithTotalUnitCount:1];
    void (^decode)(NSData *) = ^(NSData *data) {
        if (progress.cancelled) return;
        UIImage *image = [[UIImage imageWithData:data] imageByPreparingForDisplay];
        if (!image) SGLog(@"redesign player: the cover %@ did not come", url.lastPathComponent);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (progress.cancelled) return;
            progress.completedUnitCount = 1;
            done(image);
        });
    };
    if (url.isFileURL) {
        dispatch_async(coverQueue(), ^{ decode(progress.cancelled ? nil : [NSData dataWithContentsOfURL:url]); });
        return progress;
    }
    NSURLSessionDataTask *task = [coverSession() dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(coverQueue(), ^{ decode(error ? nil : data); });
    }];
    __weak NSURLSessionDataTask *weakTask = task;
    progress.cancellationHandler = ^{ [weakTask cancel]; };
    [task resume];
    return progress;
}

#pragma mark - the stage

// The next song must be playing this long after the outgoing window ended, or the stage gives up.
static const NSTimeInterval kArrivalWait = 3;
// A shortened outgoing clock switches tracks at outStart, before an arm at that position can run.
static const NSTimeInterval kAcquisitionLeadSeconds = 1;

static double acquisitionStart(SGTransitionFacts *plan) {
    return MAX(0, plan.outStart - kAcquisitionLeadSeconds);
}
// While something holds the stage back inside the window, it looks again this often.
static const NSTimeInterval kHeldRetry = 0.25;
// The AI DJ's playlist (Shared/AdBlock/DJ.x).
static NSString *const kDJContext = @"spotify:playlist:37i9dQZF1EYkqdzj48dyYq";

static BOOL wideLayout(UITraitCollection *traits) {
    return traits.verticalSizeClass == UIUserInterfaceSizeClassCompact || traits.horizontalSizeClass == UIUserInterfaceSizeClassRegular;
}

// Below this alpha UIKit treats a view as not there (it takes no touches).
static const CGFloat kUnseenAlpha = 0.01;

// Whether `view` can be seen: in a shown window, nothing from it up hidden or faded out, and some of it on screen.
static BOOL seen(UIView *view) {
    UIWindow *window = view.window;
    if (!window) return NO;
    for (UIView *v = view; v; v = v.superview) {
        if (v.hidden || v.alpha < kUnseenAlpha) return NO;
        CALayer *visible = v.layer.presentationLayer;
        if (visible && visible.opacity < kUnseenAlpha) return NO;
    }
    if (!CGRectIntersectsRect(window.bounds, [view convertRect:view.bounds toView:window])) return NO;
    CALayer *drawn = view.layer.presentationLayer, *screen = window.layer.presentationLayer;
    return !drawn || !screen || CGRectIntersectsRect(screen.bounds, [drawn convertRect:drawn.bounds toLayer:screen]);
}

// What holds the stage back, cheap enough to ask on every frame: `view` is the stage or the cover.
static BOOL heldBack(UIView *view) {
    return !sg_artworkOn || !seen(view) || SGRReduceMotion() || SGRPlayerIsTransitioning() || SGRPlayerPageOpen()
        || SGRPlayerCoverHidden() || SGRPlayerMorphHoldsCover() || UIApplication.sharedApplication.applicationState != UIApplicationStateActive || wideLayout(view.traitCollection);
}

// What the player state holds it back by: a pause or a stop, or the AI DJ.
static BOOL stateHolds(SPTPlayerState *state) {
    return state.isPaused || !state.isPlaying || [SGURIString(state.contextURI) isEqualToString:kDJContext];
}

typedef NS_ENUM(NSUInteger, SGRMixPhase) {
    MixReleased, MixWatching, MixAcquiring, MixOwningA, MixBlendingB, MixHoldingB
};

@interface SGRMixStage : NSObject
- (void)evaluate;
- (void)restart;
- (void)wake;
- (UIView *)indicatorHostForPage:(SGRMixPage *)page frame:(CGRect *)frame;
- (void)commandTarget:(SGRCommandIntent)issued;
- (void)resumeIfReported;
- (void)occurrenceChanged:(uint64_t)epoch;
@end

@implementation SGRMixStage {
    SGRMixPhase _phase;
    SGTransitionFacts *_plan;
    uint64_t _session, _cancelledSerial;
    uint64_t _occurrence, _watchOccurrence, _blendOccurrence;
    BOOL _missed;
    SGTransitionFacts *_interrupted;
    __weak SGRMixPage *_renderCandidate;
    BOOL _wakePending, _inactive, _installing, _closePending;
    NSString *_fromAlbum, *_toAlbum;
    NSURL *_fromNativeURL, *_toNativeURL, *_fromSource, *_toSource;
    NSProgress *_fromLoad, *_toLoad;
    UIImage *_toImage;
    SGRMixPage *_anchor;
    __weak SGRMixPage *_handbackPage;
    NSUInteger _handbackGeneration;
    SGRArtworkLease *_lease;
    SGRMixStageView *_view;
    CADisplayLink *_link;
    NSTimer *_arm;
    CGFloat _progress;
    CFTimeInterval _arrivalDeadline, _settleDeadline;
    NSUInteger _renderBoundaries;
    double _deadlineSpeed;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _inactive = UIApplication.sharedApplication.applicationState != UIApplicationStateActive;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(resigned) name:UIApplicationWillResignActiveNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(activated) name:UIApplicationDidBecomeActiveNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(coversChanged:) name:SGAlbumCoverChanged object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(visibilityChanged) name:SGRPlayerVisibilityDidChangeNotification object:nil];
    return self;
}

- (void)visibilityChanged {
    BOOL pending = SGRPlayerClosePending(), visible = SGRPlayerIsVisible();
    BOOL closed = _closePending && !pending && !visible;
    _closePending = pending;
    if (!visible) [self interruptArtwork];
    if (closed) {
        _anchor = nil;
        _renderCandidate = nil;
        BOOL pastStart = _phase == MixWatching && _watchOccurrence == _occurrence &&
            positionOf(sg_acceptedState) >= acquisitionStart(_plan);
        if (_interrupted || pastStart) {
            _missed = YES;
            [self endInto:MixReleased];
        }
    }
    updateTransitionIndicator();
    [self wake];
}

- (void)resigned {
    _inactive = YES;
    [self evaluate];
}

- (void)activated {
    _inactive = NO;
    [self evaluate];
}

- (void)wake {
    if (_wakePending) return;
    _wakePending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_wakePending = NO;
        [self evaluate];
    });
}

- (void)endInto:(SGRMixPhase)phase {
    if (phase == MixReleased) _interrupted = nil;
    if (_phase == MixAcquiring) ++_session;
    _phase = phase;
    [_arm invalidate];
    _arm = nil;
    [_link invalidate];
    _link = nil;
    SGRArtworkLease *lease = _lease;
    _lease = nil;
    _handbackPage = nil;
    _view = nil;
    if (lease) {
        _renderBoundaries = 2;
        SGRPlayerReleaseArtwork(lease);
    }
}

- (void)restart {
    [self endInto:MixReleased];
    _plan = nil;
    [self evaluate];
}

- (void)lostCover {
    if (_lease || _phase == MixAcquiring) [self endInto:MixReleased];
}

- (void)interruptArtwork {
    BOOL outgoing = _phase == MixOwningA || _phase == MixAcquiring;
    [self lostCover];
    if (outgoing) {
        _interrupted = _plan;
        _anchor = nil;
    }
}

- (void)morphChanged:(BOOL)hidden {
    if (hidden) [self interruptArtwork];
    else [self wake];
}

- (void)readTracks:(SPTPlayerState *)state {
    if (!sg_artworkOn || !_plan.timesKnown || _plan.kind != SGTransitionKindCrossfade) return;
    SPTPlayerTrack *incoming = nil;
    if (_occurrence == _watchOccurrence && SGRMixTrackIs(state.track, _plan.fromURI, _plan.fromUID)) {
        _fromAlbum = SGTrackAlbumURI(state.track) ?: _fromAlbum;
        _fromNativeURL = SGRPlayerNativeCoverURL(state.track, NO) ?: _fromNativeURL;
        incoming = SGPlayerUpcomingTracks(state, 1).firstObject;
    } else incoming = state.track;
    if (SGRMixTrackIs(incoming, _plan.toURI, _plan.toUID)) {
        _toAlbum = SGTrackAlbumURI(incoming) ?: _toAlbum;
        _toNativeURL = SGRPlayerNativeCoverURL(incoming, NO) ?: _toNativeURL;
    }
    [self loadImagesForAlbums:nil];
}

- (void)coversChanged:(NSNotification *)note {
    if (!_plan || [note.userInfo[SGAlbumCoverChangeKindKey] isEqual:SGAlbumCoverChangeKeys]) return;
    NSArray *albums = note.object ? @[note.object] : note.userInfo[SGAlbumCoverChangedURIsKey];
    if (albums.count) [self loadImagesForAlbums:albums];
}

- (void)loadImagesForAlbums:(NSArray<NSString *> *)albums {
    SGTransitionFacts *plan = _plan;
    BOOL from = !albums || [albums containsObject:_fromAlbum], to = !albums || [albums containsObject:_toAlbum];
    NSURL *fromURL = from ? (SGAlbumCoverStillURL(_fromAlbum) ?: _fromNativeURL) : nil;
    NSURL *toURL = to ? (SGAlbumCoverStillURL(_toAlbum) ?: _toNativeURL) : nil;
    if (from && !(_fromSource == fromURL || [_fromSource isEqual:fromURL])) {
        _fromSource = fromURL;
        [_fromLoad cancel];
        __weak SGRMixStageView *view = _view;
        if (view) _fromLoad = SGRLoadTrackCover(fromURL, ^(UIImage *image) {
            if (self->_plan != plan || !view || self->_view != view) return;
            if (!image) { [self endInto:MixReleased]; return; }
            [self->_view setOutgoingImage:image];
            if (self->_phase == MixOwningA) SGRPlayerUpdateArtwork(self->_lease, sg_playURI, sg_playUID ?: plan.fromUID, image);
        });
    }
    if (to && !(_toSource == toURL || [_toSource isEqual:toURL])) {
        _toSource = toURL;
        [_toLoad cancel];
        _toImage = nil;
        _toLoad = SGRLoadTrackCover(toURL, ^(UIImage *image) {
            if (self->_plan != plan) return;
            if (!image && self->_lease) { [self endInto:MixReleased]; return; }
            self->_toImage = image;
            [self->_view setIncomingImage:image];
            if (self->_lease && self->_phase != MixOwningA) SGRPlayerUpdateArtwork(self->_lease, sg_playURI, sg_playUID ?: plan.toUID, image);
            [self wake];
        });
    }
}

- (void)adopt:(SGTransitionFacts *)facts {
    BOOL usable = sg_artworkOn && facts.kind == SGTransitionKindCrossfade && facts.timesKnown && facts.outEnd > facts.outStart && facts.inEnd > facts.inStart;
    if (playing(facts.fromURI, facts.fromUID) && _watchOccurrence != _occurrence) {
        _watchOccurrence = _occurrence;
        _anchor = nil;
        _renderCandidate = nil;
        _missed = _cancelledSerial != 0;
    }
    [self endInto:usable && !_missed ? MixWatching : MixReleased];
    _plan = facts;
    double restartBefore = usable && _watchOccurrence == _occurrence && playing(facts.fromURI, facts.fromUID) ? facts.outStart : NAN;
    os_unfair_lock_lock(&sg_clockLock);
    sg_clock.restartBefore = restartBefore;
    os_unfair_lock_unlock(&sg_clockLock);
    [_fromLoad cancel];
    [_toLoad cancel];
    _fromAlbum = _toAlbum = nil;
    _fromNativeURL = _toNativeURL = _fromSource = _toSource = nil;
    _toImage = nil;
    if (!usable) return;
    [self resumeIfReported];
    [self readTracks:sg_acceptedState];
}

- (void)waitSeconds:(double)seconds {
    [_arm invalidate];
    _arm = [NSTimer timerWithTimeInterval:seconds target:self selector:@selector(armed) userInfo:nil repeats:NO];
    [NSRunLoop.mainRunLoop addTimer:_arm forMode:NSRunLoopCommonModes];
}

- (void)armed {
    _arm = nil;
    [self evaluate];
}

- (BOOL)eligible:(SGRMixPage *)page state:(SPTPlayerState *)state {
    return sameTransitionFacts(_plan, sg_facts) && _occurrence == _watchOccurrence && playing(_plan.fromURI, _plan.fromUID) &&
        SGRMixTrackIs(SGPlayerUpcomingTracks(state, 1).firstObject, _plan.toURI, _plan.toUID) &&
        SGRPlayerPageMatches(page, sg_playURI, sg_playUID ?: _plan.fromUID) &&
        !_inactive && SGRPlayerIsVisible() && !stateHolds(state) && state.playbackSpeed > 0 &&
        !heldBack(page.cover) && positionOf(state) >= acquisitionStart(_plan) && positionOf(state) < _plan.outEnd;
}

- (void)acquire {
    _phase = MixAcquiring;
    uint64_t token = ++_session;
    _installing = YES;
    [self install:token];
    _installing = NO;
}

- (void)install:(uint64_t)token {
    SGRMixPage *page = SGRPlayerObservePage((id)SGRPlayerCoverList());
    SPTPlayerState *state = sg_acceptedState;
    BOOL eligible = _toImage && [self eligible:page state:state];
    if (_phase != MixAcquiring || token != _session) return;
    if (eligible && (page != _renderCandidate || !page.cover.layer.presentationLayer)) {
        _renderCandidate = page;
        _renderBoundaries = 2;
        [self endInto:MixWatching];
        [self wake];
        return;
    }
    eligible = eligible && page == SGRPlayerObservePage((id)SGRPlayerCoverList());
    UIView *outgoing = eligible ? [page.cover snapshotViewAfterScreenUpdates:NO] : nil;
    if (_phase != MixAcquiring || token != _session) return;
    SGRMixPage *current = SGRPlayerObservePage((id)SGRPlayerCoverList());
    if (!outgoing || current != page || ![self eligible:current state:sg_acceptedState]) {
        BOOL missed = (outgoing && current != page) || (current && !SGRPlayerPageMatches(current, sg_playURI, sg_playUID ?: _plan.fromUID));
        if (missed) _missed = YES;
        [self endInto:missed ? MixReleased : MixWatching];
        if (!missed) [self waitSeconds:kHeldRetry];
        return;
    }
    SGRMixStageView *view = [[SGRMixStageView alloc] initWithOutgoing:outgoing incoming:_toImage];
    [view show:0];
    if (_phase != MixAcquiring || token != _session) return;
    SGRArtworkLease *lease = SGRPlayerAcquireArtwork(current, view);
    if (_phase != MixAcquiring || token != _session || !lease || heldBack(view) || !seen(current.pager) ||
        _occurrence != _watchOccurrence || !playing(_plan.fromURI, _plan.fromUID) || !sameTransitionFacts(_plan, sg_facts) || stateHolds(sg_acceptedState) || SGRPlayerObservePage(current.pager) != current) {
        SGRPlayerReleaseArtwork(lease);
        if (lease) _renderBoundaries = 2;
        if (_phase == MixAcquiring && token == _session) [self endInto:MixReleased];
        return;
    }
    _lease = lease;
    _anchor = current;
    _interrupted = nil;
    _phase = MixOwningA;
    _view = view;
    _settleDeadline = 0;
    _progress = 0;
    double position = positionOf(state);
    _deadlineSpeed = state.playbackSpeed;
    _arrivalDeadline = SG_MEDIA_CLOCK() + (_plan.outEnd - position) / _deadlineSpeed + kArrivalWait;
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(frame:)];
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    static NSUInteger logged;
    if (logged++ < 3) SGLog(@"redesign player: AutoMix's stage over the cover, %@ into %@ at %.2f s", _plan.fromURI, _plan.toURI, position);
    [self advance:state];
}

- (void)frame:(CADisplayLink *)link {
    if (link != _link) return;
    if (_renderBoundaries) {
        // A release after the previous transaction committed may not have drawn at the first callback.
        if (--_renderBoundaries) return;
        [_link invalidate];
        _link = nil;
    }
    SGRArtworkLease *lease = _lease;
    SGRMixPage *previous = _handbackPage;
    NSUInteger generation = _handbackGeneration;
    [self evaluate];
    if (previous && _phase == MixHoldingB && _lease == lease && _handbackPage == previous &&
        generation == _handbackGeneration && generation == SGRPlayerMutationGeneration(lease)) {
        [self endInto:MixReleased];
        [self wake];
    }
}

- (void)advance:(SPTPlayerState *)state {
    UICollectionView *pager = _anchor.pager;
    BOOL manual = pager.dragging || pager.decelerating;
    if (manual || heldBack(_view) || !seen(pager) || stateHolds(state) || !SGRPlayerIsVisible()) {
        if (manual) _missed = YES;
        [self endInto:!manual && _phase == MixOwningA ? MixWatching : MixReleased];
        [self wake];
        return;
    }
    double position = positionOf(state);
    CGFloat progress;
    if (_phase != MixOwningA) {
        progress = MAX(_progress, (position - _plan.inStart) / (_plan.inEnd - _plan.inStart));
    } else {
        if (position < acquisitionStart(_plan)) {
            [self endInto:MixWatching];
            [self wake];
            return;
        }
        CFTimeInterval now = SG_MEDIA_CLOCK();
        if (state.playbackSpeed > 0 && _deadlineSpeed != state.playbackSpeed) {
            _deadlineSpeed = state.playbackSpeed;
            _arrivalDeadline = now + MAX(0, _plan.outEnd - position) / _deadlineSpeed + kArrivalWait;
        }
        if (now > _arrivalDeadline) {
            _missed = YES;
            [self endInto:MixReleased];
            return;
        }
        progress = MAX(0, (MIN(position, state.duration) - _plan.outStart) / (_plan.outEnd - _plan.outStart));
    }
    if (progress >= 1) {
        if (_phase != MixOwningA) {
            _phase = MixHoldingB;
            SGRMixPage *settled = SGRPlayerObservePage(pager);
            CFTimeInterval now = SG_MEDIA_CLOCK();
            if (!_settleDeadline) _settleDeadline = now + kArrivalWait;
            _handbackPage = SGRPlayerPageMatches(settled, sg_playURI, sg_playUID ?: _plan.toUID) ? settled : nil;
            _handbackGeneration = SGRPlayerMutationGeneration(_lease);
            if (now >= _settleDeadline) {
                [self endInto:MixReleased];
                [self wake];
                return;
            }
        }
        progress = 1;
    }
    _progress = progress;
    [_view show:progress];
}

- (void)evaluate {
    if (_installing && _phase != MixAcquiring) { [self wake]; return; }
    SPTPlayerState *state = sg_acceptedState;
    if (_interrupted && (_cancelledSerial || _occurrence != _watchOccurrence || !sameTransitionFacts(_interrupted, sg_facts) ||
        positionOf(state) >= _interrupted.outEnd ||
        (!SGRPlayerMorphHoldsCover() && !SGRPlayerClosePending() && !SGRPlayerIsVisible()))) {
        [self endInto:MixReleased];
        _missed = YES;
    }
    if (SGRPlayerMorphHoldsCover() || (_interrupted && SGRPlayerClosePending())) return;
    if (_interrupted && _phase == MixReleased) {
        if (_wakePending) return;
        _phase = MixWatching;
    }
    BOOL from = playing(_plan.fromURI, _plan.fromUID);
    BOOL to = playing(_plan.toURI, _plan.toUID);
    if (_lease || _phase == MixAcquiring) {
        from = from && _occurrence == _watchOccurrence;
        to = to && _occurrence != _watchOccurrence && (_phase == MixOwningA || _occurrence == _blendOccurrence);
    }
    if (_phase == MixAcquiring) {
        if (!from || !sameTransitionFacts(_plan, sg_facts) || _inactive || stateHolds(state) || !SGRPlayerIsVisible() || SGRPlayerMorphHoldsCover() || SGRPlayerCoverHidden()) {
            [self endInto:MixReleased];
            [self wake];
        }
        return;
    }
    if (_lease) {
        if (from && _phase == MixOwningA && sameTransitionFacts(_plan, sg_facts)) {
            [self advance:state];
            return;
        }
        if (to && (_phase != MixOwningA || sameTransitionFacts(_plan, sg_arrived) || sameTransitionFacts(_plan, sg_facts) || positionOf(state) >= _plan.inEnd)) {
            if (_phase == MixOwningA) {
                _blendOccurrence = _occurrence;
                _phase = MixBlendingB;
                SGRPlayerUpdateArtwork(_lease, sg_playURI, sg_playUID ?: _plan.toUID, _toImage);
            }
            [self advance:state];
            return;
        }
        [self endInto:MixReleased];
    }
    if (!sameTransitionFacts(_plan, sg_facts) || (from && _watchOccurrence != _occurrence)) [self adopt:sg_facts];
    from = playing(_plan.fromURI, _plan.fromUID);
    if (_phase != MixWatching) return;
    [_arm invalidate];
    _arm = nil;
    double position = positionOf(state), start = acquisitionStart(_plan);
    if (!from || position >= _plan.outEnd) {
        _missed = YES;
        [self endInto:MixReleased];
        return;
    }
    UICollectionView *pager = (id)SGRPlayerCoverList();
    SGRMixPage *observed = SGRPlayerCandidatePage(pager);
    BOOL verified = SGRPlayerPageMatches(observed, sg_playURI, sg_playUID ?: _plan.fromUID);
    if ((position < start || _interrupted) && SGRPlayerIsVisible()) {
        if (!verified) observed = nil;
        if (observed != _anchor) {
            [_link invalidate];
            _link = nil;
            _anchor = observed;
            _renderCandidate = observed;
            _renderBoundaries = observed ? 2 : 0;
        }
    }
    if (!_interrupted && ((!_anchor && position >= start) ||
        (position >= _plan.outStart && seen(pager) && !SGRPlayerPagerMoving(pager) && !verified))) {
        _missed = YES;
        [self endInto:MixReleased];
        return;
    }
    if (_interrupted && !_anchor) return;
    if (_inactive || stateHolds(state) || !SGRPlayerIsVisible() || state.playbackSpeed <= 0) return;
    if (_renderBoundaries) {
        if (!_link) {
            _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(frame:)];
            [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        }
    } else if (position < start) {
        double wait = (start - position) / state.playbackSpeed;
        [self waitSeconds:_anchor ? wait : MIN(wait, kHeldRetry)];
    } else if (_toImage) [self acquire];
}

- (void)resumeIfReported {
    if (!_cancelledSerial || _occurrence != _watchOccurrence || !playing(_plan.fromURI, _plan.fromUID) ||
        !_plan.timesKnown || !sameTransitionFacts(_plan, sg_facts) || !sg_artworkOn) return;
    double outStart = _plan.outStart;
    os_unfair_lock_lock(&sg_clockLock);
    BOOL authorized = sg_latest.epoch == sg_clock.epoch && sg_latest.epoch == _occurrence &&
        sg_latest.serial == _cancelledSerial && sg_latest.delivered && sg_clock.restartBefore == outStart &&
        sg_latest.restartable && sg_latest.evidenceSequence > sg_latest.watermark && sg_latest.evidencePosition < outStart &&
        sg_latest.target < outStart;
    if (authorized) sg_latest.restartable = NO;
    os_unfair_lock_unlock(&sg_clockLock);
    if (!authorized) return;
    _cancelledSerial = 0;
    _missed = NO;
    _phase = MixWatching;
}

- (void)commandTarget:(SGRCommandIntent)issued {
    os_unfair_lock_lock(&sg_clockLock);
    BOOL current = issued.epoch == sg_clock.epoch && issued.epoch == _occurrence && issued.serial == sg_latest.serial && !sg_latest.delivered;
    if (current) sg_latest.delivered = YES;
    os_unfair_lock_unlock(&sg_clockLock);
    if (!current) return;
    _cancelledSerial = issued.serial;
    _missed = YES;
    [self endInto:MixReleased];
    [self resumeIfReported];
    [self wake];
}

- (void)occurrenceChanged:(uint64_t)epoch {
    _occurrence = epoch;
    _cancelledSerial = 0;
}

- (UIView *)indicatorHostForPage:(SGRMixPage *)page frame:(CGRect *)frame {
    if (_view && _anchor == page && _view.window && !_view.hidden && _view.alpha > 0.01 && _view.superview) {
        UIView *host = _view.superview;
        if (frame) *frame = [_view convertRect:_view.bounds toView:host];
        return host;
    }
    if (frame) *frame = page.cover.bounds;
    return page.cover;
}
@end

static void occurrenceChanged(uint64_t epoch) {
    [sg_mixStage occurrenceChanged:epoch];
}

static void acceptStageReport(void) {
    [sg_mixStage resumeIfReported];
}

static __weak UIView *sg_indicatorHost;
static SGRMixTransitionPill *sg_indicatorPill;

static void updateTransitionIndicator(void) {
    if (!SGFlag(SGKeyAutoMixShowIndicator, NO) || !SGAutoMixTransitionInProgress() || !SGRPlayerIsVisible()) {
        sg_indicatorPill.hidden = YES;
        return;
    }
    UICollectionView *pager = (id)SGRPlayerCoverList();
    SGRMixPage *page = pager ? SGRPlayerObservePage(pager) : nil;
    if (!page || !page.cover.window || !sg_mixStage) {
        sg_indicatorPill.hidden = YES;
        return;
    }
    CGRect coverFrame = CGRectZero;
    UIView *host = [sg_mixStage indicatorHostForPage:page frame:&coverFrame];
    if (!host || !host.window || CGRectIsEmpty(coverFrame)) {
        sg_indicatorPill.hidden = YES;
        return;
    }
    if (!sg_indicatorPill) sg_indicatorPill = [SGRMixTransitionPill new];
    if (sg_indicatorHost != host) {
        [sg_indicatorPill removeFromSuperview];
        sg_indicatorHost = host;
    }
    if (sg_indicatorPill.superview != host) [host addSubview:sg_indicatorPill];
    CGSize size = sg_indicatorPill.intrinsicContentSize;
    CGPoint origin = CGPointMake(CGRectGetMinX(coverFrame) + 10, CGRectGetMinY(coverFrame) + 10);
    sg_indicatorPill.frame = (CGRect){origin, size};
    sg_indicatorPill.hidden = NO;
    [host bringSubviewToFront:sg_indicatorPill];
}

static void stageFollows(void) {
    [sg_mixStage evaluate];
}

void SGRPlayerMixStageLostCover(void) {
    [sg_mixStage lostCover];
}

void SGRPlayerMixMorphChanged(BOOL hidden) {
    [sg_mixStage morphChanged:hidden];
}

void SGRPlayerMixCoverLaidOut(void) {
    updateTransitionIndicator();
    [sg_mixStage wake];
}

#pragma mark - wiring

@interface SGRMixWatcher : NSObject <SGPlayerStateObserver>
@end

@implementation SGRMixWatcher
- (void)playerStateDidReport:(SPTPlayerState *)state {
    reconcile(YES);
    [sg_mixStage readTracks:sg_acceptedState];
    updateTransitionIndicator();
}
- (void)playerStateDidChange:(SPTPlayerState *)state {
    // A new song's length, which the bands are placed by.
    layOutSliders();
    reconcile(NO);
}
@end

static SGRMixWatcher *sg_mixWatcher;

static void command(double position, long long relative) {
    os_unfair_lock_lock(&sg_clockLock);
    SGRCommandIntent issued = {.epoch = sg_clock.epoch, .serial = sg_latest.serial + 1, .watermark = sg_clock.sequence,
        .issueMediaTime = SG_MEDIA_CLOCK(), .issueWallTime = SG_WALL_CLOCK(), .rate = sg_clock.rate,
        .restartBefore = sg_clock.restartBefore, .target = NAN};
    if (isfinite(position)) {
        if (relative == 0) issued.target = position;
        if (relative == 1 && sg_clock.durationValid) issued.target = sg_clock.duration + position;
        if (relative == 2 && sg_clock.positionValid)
            issued.target = sg_clock.position + issued.rate * MAX(0., issued.issueMediaTime - sg_clock.mediaTime) + position;
    }
    issued.restartable = isfinite(issued.target) && issued.target < issued.restartBefore;
    sg_latest = issued;
    sg_clock.positionValid = NO;
    os_unfair_lock_unlock(&sg_clockLock);
    dispatch_block_t apply = ^{ [sg_mixStage commandTarget:issued]; };
    if (NSThread.isMainThread) apply();
    else dispatch_async(dispatch_get_main_queue(), apply);
}

%hook SPTEsperantoPlayer
- (id)seekTo:(double)position relative:(long long)relative options:(id)options creatorTimestampPositionMs:(double)creator {
    command(position, relative);
    return %orig;
}
- (id)skipToNextTrackWithOptions:(id)options track:(id)track loggingParams:(id)params {
    command(NAN, 0);
    return %orig;
}
- (id)skipToPreviousTrackWithOptions:(id)options track:(id)track loggingParams:(id)params {
    command(0, 0);
    return %orig;
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    readOptions();
    sg_sliders = [NSHashTable weakObjectsHashTable];
    sg_mixStage = [SGRMixStage new];
    sg_mixWatcher = [SGRMixWatcher new];
    SGAddPlayerStateObserver(sg_mixWatcher);
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    // Both are posted on the main thread.
    [center addObserverForName:SGAutoMixTransitionDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        reconcile(NO);
        updateTransitionIndicator();
    }];
    [center addObserverForName:RTAutoMixStateChanged object:nil queue:nil usingBlock:^(NSNotification *note) {
        updateTransitionIndicator();
    }];
    [center addObserverForName:SGAutoMixPlayerOptionsDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        readOptions();
        bandsChanged();
        [sg_mixStage restart];
        updateTransitionIndicator();
    }];
}
