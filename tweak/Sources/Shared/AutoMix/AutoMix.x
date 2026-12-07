// AutoMix's side of Spotify: its settings, through the preferences object Shared/SpotifyPrefs captures, its product
// state, captured as Spotify makes it, and the probe.
#import "Core/SGCore.h"
#import "Shared/AdBlock/AdBlock.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/SpotifyPrefs/SpotifyPrefs.h"
#import "Shared/WireGuard/SGWGABI.h"
#import "AutoMix.h"
#import "SGTransitionFactsInternal.h"
#import "AutoMixAdaptive.h"
#import "SGAutoMixAnalysis.h"
#import "SGAutoMixPlannedOverride.h"

@interface SPTCoreProductState : NSObject
- (NSString *)stringForKey:(NSString *)key;
@end

static __weak SPTCoreProductState *sg_productState;
static BOOL sg_transitionAPI;
static BOOL sg_planOverridePersistenceFailed;

// Made once per session, as the account is known. Its argument is the core's C++ object, not an Objective-C one.
%hook SPTCoreProductState
- (id)initWithCoreProductState:(void *)state {
    id made = %orig;
    sg_productState = made;
    return made;
}
%end

BOOL SGTransitionSettingsRead(SGTransitionSettings *settings) {
    SPTPreferences *preferences = SGSpotifyPreferences();
    if (!sg_transitionAPI || !preferences) return NO;
    *settings = (SGTransitionSettings){preferences.audioAutomix, preferences.audioCrossfade, preferences.audioCrossfadeTime};
    return YES;
}

BOOL SGTransitionSettingsWrite(SGTransitionSettings settings) {
    SPTPreferences *preferences = SGSpotifyPreferences();
    if (!sg_transitionAPI || !preferences) return NO;
    // The time first: under Spoof Premium Crossfade.x turns crossfade on or off with it.
    preferences.audioCrossfadeTime = settings.milliseconds;
    preferences.audioCrossfade = settings.crossfade;
    preferences.audioAutomix = settings.automix;
    return YES;
}

static NSString *describe(SGTransitionSettings s) {
    return [NSString stringWithFormat:@"automix %d, crossfade %d, %ld ms", s.automix, s.crossfade, (long)s.milliseconds];
}

#pragma mark - the switch

// Spotify's own default. A stored time of 0 would blend nothing; Spotify's slider never stores one (at 0 it turns
// crossfade off and keeps the time), but another client or an older version might.
static const NSInteger kDefaultMilliseconds = 5000;

// All styles keep crossfade on: Beat-matched falls back to the blend length on a song with no computed transition,
// and Adaptive to the length it chooses for the pair (its first one is this blend length, until a song changes).
// Called only once the settings have been read, so the write cannot fail.
static void applyStyle(SGAutoMixStyle style, NSInteger milliseconds) {
    SGTransitionSettings s = {style != SGAutoMixCrossfade, YES, milliseconds > 0 ? milliseconds : kDefaultMilliseconds};
    SGTransitionSettingsWrite(s);
    SGLog(@"automix: Spotify set to %@", describe(s));
}

static BOOL restorePlannedOverride(SGAutoMixOverrideRestoreReason reason,
                                   NSString *fromURI, NSString *fromUID,
                                   NSString *toURI, NSString *toUID,
                                   BOOL *restored) {
    NSError *error = nil;
    BOOL ok = SGAutoMixPlannedOverrideRestore(NSUserDefaults.standardUserDefaults, reason,
        fromURI, fromUID, toURI, toUID,
        ^BOOL(SGTransitionSettings settings) { return SGTransitionSettingsWrite(settings); },
        restored, &error);
    if (!ok) SGLog(@"automix adaptive: could not restore planned transition settings: %@", error.localizedDescription);
    return ok;
}

static void startProbe(void);
static void startAdaptive(void);

void SGAutoMixApply(BOOL on) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    SGTransitionSettings now;
    if (!SGTransitionSettingsRead(&now)) {
        SGLog(@"automix: Spotify's settings not read yet, applied once they are");
        return;
    }
    if (!restorePlannedOverride(on ? SGAutoMixOverridePairChanged : SGAutoMixOverrideDisabled,
                                nil, nil, nil, nil, NULL)) return;
    if (!SGTransitionSettingsRead(&now)) return;
    NSArray<NSNumber *> *saved = [defaults arrayForKey:SGKeyAutoMixSaved];
    if (on) {
        if (saved.count != 3) {
            [defaults setObject:@[@(now.automix), @(now.crossfade), @(now.milliseconds)] forKey:SGKeyAutoMixSaved];
            SGLog(@"automix: on, Spotify was %@", describe(now));
        }
        applyStyle(SGInt(SGKeyAutoMixStyle, SGAutoMixBeatMatched), now.milliseconds);
        startProbe();
        startAdaptive();
    } else if (saved.count == 3) {
        SGTransitionSettings before = {saved[0].boolValue, saved[1].boolValue, saved[2].integerValue};
        SGTransitionSettingsWrite(before);
        [defaults removeObjectForKey:SGKeyAutoMixSaved];
        SGLog(@"automix: off, Spotify back to %@", describe(before));
    }
    SGAutoMixAnalysisReconcile();
}

// The saved array is there exactly while the switch has taken effect, so a mismatch is a switch flipped before
// Spotify's settings were read. Reapplying an applied switch would undo a change made since in Settings > Playback.
void SGAutoMixReconcile(void) {
    if (!restorePlannedOverride(SGAutoMixOverrideStaleAtLaunch, nil, nil, nil, nil, NULL)) return;
    BOOL on = SGFlag(SGKeyAutoMix, NO);
    if (on != ([NSUserDefaults.standardUserDefaults arrayForKey:SGKeyAutoMixSaved].count == 3)) SGAutoMixApply(on);
    SGAutoMixRefreshTransition();
    SGAutoMixAnalysisReconcile();
}

SGAutoMixStyle SGAutoMixCurrentStyle(void) {
    SGTransitionSettings s;
    if (SGFlag(SGKeyAutoMix, NO) && SGTransitionSettingsRead(&s)) {
        // Adaptive and Beat-matched are the same three Spotify settings; the stored style says which one chose them.
        if (!s.automix) return SGAutoMixCrossfade;
        return SGInt(SGKeyAutoMixStyle, SGAutoMixBeatMatched) == SGAutoMixAdaptive ? SGAutoMixAdaptive : SGAutoMixBeatMatched;
    }
    return SGInt(SGKeyAutoMixStyle, SGAutoMixBeatMatched);
}

void SGAutoMixSetStyle(SGAutoMixStyle style) {
    if (!restorePlannedOverride(SGAutoMixOverrideStyleChanged, nil, nil, nil, nil, NULL)) return;
    SGSetInt(SGKeyAutoMixStyle, style);
    SGTransitionSettings s;
    if (SGFlag(SGKeyAutoMix, NO) && SGTransitionSettingsRead(&s)) applyStyle(style, s.milliseconds);
}

void SGAutoMixSetSeconds(NSInteger seconds) {
    SGTransitionSettings s;
    if (!SGTransitionSettingsRead(&s)) {
        SGLog(@"automix: Spotify's settings not read yet, %ld s not written", (long)seconds);
        return;
    }
    s.milliseconds = seconds * 1000;
    if (SGFlag(SGKeyAutoMix, NO)) s.crossfade = YES;
    SGTransitionSettingsWrite(s);
}

static NSString *productString(NSString *key, BOOL *compatible) {
    SPTCoreProductState *state = sg_productState;
    // An absent state (not loaded yet) or an absent key was always allowed. A changed API is not.
    BOOL valid = !state || SGWGMethodMatches(class_getInstanceMethod(object_getClass(state), @selector(stringForKey:)), "@", @[@"@"]);
    id value = valid ? [state stringForKey:key] : nil;
    valid = valid && (!value || [value isKindOfClass:NSString.class]);
    if (compatible) *compatible = valid;
    if (!valid) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{ SGLog(@"automix: product state string API unavailable"); });
    }
    return valid ? value : nil;
}

BOOL SGAutoMixAccountAllows(void) {
    if (SGHidden(SGKeyFakePremium)) return YES;
    BOOL compatible;
    NSString *type = productString(@"type", &compatible);
    return compatible && (!type || [type isEqualToString:@"premium"]);
}

NSString *SGAutoMixSummary(void) {
    return SGFlag(SGKeyAutoMix, NO) ? SGL(@"common.on", @"On") : SGL(@"common.off", @"Off");
}

#pragma mark - the probe

static NSString *automixKeys(id track) {
    if (![track isKindOfClass:NSClassFromString(@"SPTPlayerTrack")]) return @"no track";
    NSDictionary *metadata = ((SPTPlayerTrack *)track).metadata;
    if (![metadata isKindOfClass:NSDictionary.class]) return @"no metadata";
    NSMutableArray<NSString *> *found = [NSMutableArray array];
    for (NSString *key in [metadata.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        if (![key isKindOfClass:NSString.class] || !([key hasPrefix:@"automix."] || [key hasPrefix:@"md_"])) continue;
        NSString *value = [metadata[key] description];
        if (value.length > 160) value = [[value substringToIndex:160] stringByAppendingString:@"…"];
        [found addObject:[NSString stringWithFormat:@"%@=%@", key, value]];
    }
    return [NSString stringWithFormat:@"%lu keys, {%@}", (unsigned long)metadata.count, [found componentsJoinedByString:@", "]];
}

static NSString *trackLine(id track) {
    if (![track isKindOfClass:NSClassFromString(@"SPTPlayerTrack")]) return @"none";
    SPTPlayerTrack *t = track;
    NSDictionary *metadata = t.metadata;
    return [NSString stringWithFormat:@"%@ \"%@\" album \"%@\" provider %@, %@", SGURIString(t.URI), t.trackTitle ?: metadata[@"title"],
            metadata[@"album_title"], t.provider, automixKeys(t)];
}

// The previous state, kept from every report so the line can say how much of the old track was left at the change:
// about the blend length when the core overlapped them, about 0 when it did not.
@interface SGAutoMixProbe : NSObject <SGPlayerStateObserver>
@end

@implementation SGAutoMixProbe {
    NSString *_uri;
    NSUInteger _metadataCount;
    SPTPlayerState *_last;
}

static NSUInteger metadataCount(id track) {
    if (![track isKindOfClass:NSClassFromString(@"SPTPlayerTrack")]) return 0;
    NSDictionary *metadata = ((SPTPlayerTrack *)track).metadata;
    return [metadata isKindOfClass:NSDictionary.class] ? metadata.count : 0;
}

- (void)playerStateDidReport:(SPTPlayerState *)state {
    if (!SGFlag(SGKeyAutoMix, NO)) return;
    NSString *uri = SGURIString(state.track.URI);
    id next = state.future.firstObject;
    // Counted rather than formatted, since this runs on every report; a new count is metadata that came after its track.
    NSUInteger count = metadataCount(state.track) + metadataCount(next);
    if (uri && ![uri isEqualToString:_uri]) {
        SGTransitionSettings s;
        NSString *settings = SGTransitionSettingsRead(&s) ? describe(s) : @"not read yet";
        double left = 0;
        if (_last) {
            // Where the old track stood at this report's time, not at now, which comes later.
            double elapsed = [state.timestamp timeIntervalSinceDate:_last.timestamp] * (_last.isPaused ? 0 : _last.playbackSpeed);
            left = MAX(0, _last.duration - (_last.positionAsOfTimestamp + elapsed));
        }
        SGLog(@"automix probe: change, %.2f s of the last track left; context %@; now %@; next %@; Spotify %@", left,
              SGURIString(state.contextURI), trackLine(state.track), trackLine(next), settings);
    } else if (uri && count != _metadataCount) {
        SGLog(@"automix probe: update; now %@; next %@", trackLine(state.track), trackLine(next));
    }
    _uri = uri;
    _metadataCount = count;
    _last = state;
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
}

@end

static void startProbe(void) {
    static SGAutoMixProbe *probe;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        probe = [SGAutoMixProbe new];
        SGAddPlayerStateObserver(probe);
    });
}

#pragma mark - the Adaptive style

// While the Adaptive style is on, each time the playing song or the next one changes (or metadata for either arrives)
// the crossfade length Spotify reads at its next transition is set again. An exact analyzed pair with a known-time
// Crossfade can supply the planner's duration; otherwise the existing Spotify cue-tempo/track-length heuristic
// (AutoMixAdaptive.h) remains the fallback. No other Spotify setting, the queue, or playback is changed.
@interface SGAutoMixAdaptiveController : NSObject <SGPlayerStateObserver>
- (void)analysisStateChanged:(NSNotification *)notification;
- (void)transitionFactsChanged:(NSNotification *)notification;
@end

@interface SPTPlayerTrack (SGAutoMixAdaptiveIdentity)
@property (nonatomic, readonly) NSString *UID;
@end

static double metadataNumber(NSDictionary *metadata, NSString *key) {
    id value = metadata[key];
    if (![value isKindOfClass:NSString.class] && ![value isKindOfClass:NSNumber.class]) return 0;
    NSScanner *scanner = [NSScanner scannerWithString:[value description]];
    scanner.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    double n;
    return [scanner scanDouble:&n] && scanner.isAtEnd && isfinite(n) && n > 0 ? n : 0;
}

static NSString *trackUID(SPTPlayerTrack *track) {
    id value = [track respondsToSelector:@selector(UID)] ? track.UID : nil;
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}

static BOOL sameIdentityValue(id a, id b) {
    return a == b || [a isEqual:b];
}

static long plannedBlendMilliseconds(NSString *fromURI, NSString *fromUID, NSString *toURI, NSString *toUID) {
    SGTransitionFacts *facts = SGAutoMixCurrentTransition();
    if (!facts || facts.kind != SGTransitionKindCrossfade || !facts.timesKnown ||
        ![facts.fromURI isEqual:fromURI] || !sameIdentityValue(facts.fromUID, fromUID) ||
        ![facts.toURI isEqual:toURI] || !sameIdentityValue(facts.toUID, toUID)) return 0;
    RTMixPlan plan;
    if (!RTAutoMixPlanForTransition(fromURI, fromUID, toURI, toUID, &plan) ||
        plan.style == RTMixStyleUnavailable || plan.style == RTMixStyleGapless) return 0;
    return SGAdaptivePlanBlendMilliseconds(plan.durationSeconds);
}

@implementation SGAutoMixAdaptiveController {
    NSString *_fromURI, *_fromUID, *_toURI, *_toUID;
    NSString *_completedFromURI, *_completedFromUID, *_completedToURI, *_completedToUID;
    NSUInteger _metadataCount;
    long _plannedMilliseconds;
}

- (void)playerStateDidReport:(SPTPlayerState *)state {
    if (!SGFlag(SGKeyAutoMix, NO) || SGInt(SGKeyAutoMixStyle, SGAutoMixBeatMatched) != SGAutoMixAdaptive) return;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self playerStateDidReport:state]; });
        return;
    }
    id next = [state.future isKindOfClass:NSArray.class] ? state.future.firstObject : nil;
    Class trackClass = NSClassFromString(@"SPTPlayerTrack");
    if (![state.track isKindOfClass:trackClass] || ![next isKindOfClass:trackClass]) {
        restorePlannedOverride(SGAutoMixOverrideNoAnalysis, nil, nil, nil, nil, NULL);
        _completedFromURI = _completedFromUID = _completedToURI = _completedToUID = nil;
        return;
    }
    SPTPlayerTrack *from = state.track, *to = next;
    NSString *fromURI = SGURIString(from.URI), *toURI = SGURIString(to.URI);
    if (!fromURI.length || !toURI.length) {
        restorePlannedOverride(SGAutoMixOverrideNoAnalysis, nil, nil, nil, nil, NULL);
        return;
    }
    NSString *fromUID = trackUID(from), *toUID = trackUID(to);
    if (_completedFromURI) {
        BOOL completedPair = sameIdentityValue(_completedFromURI, fromURI) &&
            sameIdentityValue(_completedFromUID, fromUID) &&
            sameIdentityValue(_completedToURI, toURI) &&
            sameIdentityValue(_completedToUID, toUID);
        if (completedPair) return;
        _completedFromURI = _completedFromUID = _completedToURI = _completedToUID = nil;
    }
    NSDictionary *fromMetadata = [from.metadata isKindOfClass:NSDictionary.class] ? from.metadata : @{};
    NSDictionary *toMetadata = [to.metadata isKindOfClass:NSDictionary.class] ? to.metadata : @{};
    // Counted rather than compared: a new count is metadata that came after its track, as the probe does it.
    NSUInteger count = fromMetadata.count + toMetadata.count;
    long plannedMilliseconds = plannedBlendMilliseconds(fromURI, fromUID, toURI, toUID);
    if (sg_planOverridePersistenceFailed) plannedMilliseconds = 0;

    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    BOOL hasOverride = [defaults objectForKey:SGKeyAutoMixPlannedOverride] != nil;
    BOOL matchingOverride = SGAutoMixPlannedOverrideMatches(defaults, fromURI, fromUID, toURI, toUID);
    if (plannedMilliseconds > 0 && hasOverride && !matchingOverride) {
        if (!restorePlannedOverride(SGAutoMixOverridePairChanged, nil, nil, nil, nil, NULL)) return;
        hasOverride = NO;
    } else if (plannedMilliseconds == 0 && hasOverride) {
        if (!restorePlannedOverride(SGAutoMixOverrideNoAnalysis, nil, nil, nil, nil, NULL)) return;
        hasOverride = NO;
    }

    // The tempo the outgoing song leaves at and the incoming one arrives at, as Spotify's cue points give them.
    double outTempo = metadataNumber(fromMetadata, @"automix.fade_out_cuepoint.tempo");
    double inTempo = metadataNumber(toMetadata, @"automix.fade_in_cuepoint.tempo");
    long milliseconds = plannedMilliseconds > 0 ? plannedMilliseconds :
        SGAdaptiveBlendMilliseconds(outTempo, inTempo, metadataNumber(fromMetadata, @"duration"),
                                    metadataNumber(toMetadata, @"duration"));
    SGTransitionSettings s;
    if (!SGTransitionSettingsRead(&s)) return;
    if (plannedMilliseconds > 0 && !hasOverride &&
        (s.milliseconds != milliseconds || !s.crossfade || !s.automix)) {
        NSError *error = nil;
        if (!SGAutoMixPlannedOverrideCapture(defaults, fromURI, fromUID, toURI, toUID, s, &error)) {
            sg_planOverridePersistenceFailed = YES;
            SGLog(@"automix adaptive: planned duration not applied: %@", error.localizedDescription);
            return;
        }
    }
    BOOL samePair = sameIdentityValue(_fromURI, fromURI) && sameIdentityValue(_fromUID, fromUID) &&
        sameIdentityValue(_toURI, toURI) && sameIdentityValue(_toUID, toUID) &&
        count == _metadataCount && plannedMilliseconds == _plannedMilliseconds;
    if (samePair && s.milliseconds == milliseconds && s.crossfade && s.automix) return;
    if (s.milliseconds == milliseconds && s.crossfade && s.automix) {
        _fromURI = fromURI; _fromUID = fromUID; _toURI = toURI; _toUID = toUID;
        _metadataCount = count; _plannedMilliseconds = plannedMilliseconds;
        return;
    }
    s.milliseconds = milliseconds;
    s.crossfade = YES;
    s.automix = YES;
    if (!SGTransitionSettingsWrite(s)) return;
    _fromURI = fromURI; _fromUID = fromUID; _toURI = toURI; _toUID = toUID;
    _metadataCount = count; _plannedMilliseconds = plannedMilliseconds;
    SGLog(@"automix adaptive: %@ -> %@, tempo %.1f -> %.1f BPM, blend %ld ms%@",
          fromURI, toURI, outTempo, inTempo, milliseconds,
          plannedMilliseconds > 0 ? @" (analyzed plan)" : @"");
}

- (void)analysisStateChanged:(NSNotification *)notification {
    NSString *status = notification.userInfo[@"state"];
    if ([status isEqual:@"transition-ended"]) {
        if (!NSThread.isMainThread) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self analysisStateChanged:notification]; });
            return;
        }
        NSDictionary *info = notification.userInfo;
        NSString *fromURI = [info[@"fromURI"] isKindOfClass:NSString.class] ? info[@"fromURI"] : nil;
        NSString *fromUID = [info[@"fromUID"] isKindOfClass:NSString.class] ? info[@"fromUID"] : nil;
        NSString *toURI = [info[@"toURI"] isKindOfClass:NSString.class] ? info[@"toURI"] : nil;
        NSString *toUID = [info[@"toUID"] isKindOfClass:NSString.class] ? info[@"toUID"] : nil;
        SPTPlayerState *state = SGPlayerState();
        NSString *currentURI = SGURIString(state.track.URI);
        NSString *currentUID = trackUID(state.track);
        if (!fromURI.length || !toURI.length ||
            !SGAutoMixPlannedOverrideMatches(NSUserDefaults.standardUserDefaults, fromURI, fromUID, toURI, toUID) ||
            !SGAutoMixPlannedOverrideTransitionFinished(fromURI, fromUID, toURI, toUID,
                currentURI, currentUID, state.position, [info[@"outEnd"] doubleValue], [info[@"inEnd"] doubleValue])) return;
        BOOL restored = NO;
        restorePlannedOverride(SGAutoMixOverrideTransitionEnded, fromURI, fromUID, toURI, toUID, &restored);
        if (restored) {
            _completedFromURI = fromURI;
            _completedFromUID = fromUID;
            _completedToURI = toURI;
            _completedToUID = toUID;
        }
        return;
    }
    if (![status isEqual:@"analyzing"] && ![status isEqual:@"planned"] && ![status isEqual:@"idle"]) return;
    [self playerStateDidReport:SGPlayerState()];
}

- (void)transitionFactsChanged:(NSNotification *)notification {
    [self playerStateDidReport:SGPlayerState()];
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
}

@end

static void startAdaptive(void) {
    static SGAutoMixAdaptiveController *controller;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        controller = [SGAutoMixAdaptiveController new];
        SGAddPlayerStateObserver(controller);
        [NSNotificationCenter.defaultCenter addObserver:controller selector:@selector(analysisStateChanged:)
                                                    name:RTAutoMixStateChanged object:nil];
        [NSNotificationCenter.defaultCenter addObserver:controller selector:@selector(transitionFactsChanged:)
                                                    name:SGAutoMixTransitionDidChangeNotification object:nil];
    });
}

#pragma mark - driver

NSNotificationName const SGTransitionSettingsDidChangeNotification = @"SGTransitionSettingsDidChangeNotification";

// Read after the setter batch: the facts, then whoever shows the settings.
static void settingsChanged(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        SGAutoMixRefreshTransition();
        [NSNotificationCenter.defaultCenter postNotificationName:SGTransitionSettingsDidChangeNotification object:nil];
    });
}

// Observe Spotify's own Playback page as well as the mod's writes. None of the facts machinery writes preferences,
// changes the queue, or drives playback.
%group SGTransitionPreferenceHooks
%hook _TtC31Preferences_CorePreferencesImpl28SPTPreferencesImplementation
- (void)setAudioAutomix:(BOOL)on {
    %orig;
    settingsChanged();
}
- (void)setAudioCrossfade:(BOOL)on {
    %orig;
    settingsChanged();
}
- (void)setAudioCrossfadeTime:(NSInteger)milliseconds {
    %orig;
    settingsChanged();
}
%end
%end

#if SG_DRIVER
#import "Diagnostics/Diagnostics.h"
// automix: Spotify's three settings and the product state; --automix, --crossfade and --ms write Spotify's.
NSDictionary *SGAutoMixProbeCommand(NSDictionary *p, NSString **error) {
    __block NSDictionary *result;
    dispatch_sync(dispatch_get_main_queue(), ^{
        SGTransitionSettings s;
        if (!SGTransitionSettingsRead(&s)) return;
        if (p[@"automix"]) s.automix = [p[@"automix"] boolValue];
        if (p[@"crossfade"]) s.crossfade = [p[@"crossfade"] boolValue];
        if (p[@"ms"]) s.milliseconds = [p[@"ms"] integerValue];
        if (p[@"automix"] || p[@"crossfade"] || p[@"ms"]) SGTransitionSettingsWrite(s);
        SGTransitionSettingsRead(&s);
        id next = SGPlayerState().future.firstObject;
        SGTransitionFacts *facts = SGAutoMixCurrentTransition();
        result = @{
            @"localPlayback" : @(SGPlayerPlaybackIsLocal()),
            @"transition" : facts ? @{
                @"fromURI": facts.fromURI, @"fromUID": facts.fromUID ?: NSNull.null,
                @"toURI": facts.toURI, @"toUID": facts.toUID ?: NSNull.null,
                @"kind": @(facts.kind), @"timesKnown": @(facts.timesKnown),
                @"outStart": @(facts.outStart), @"outEnd": @(facts.outEnd),
                @"inStart": @(facts.inStart), @"inEnd": @(facts.inEnd),
            } : (id)NSNull.null,
            @"automix" : @(s.automix), @"crossfade" : @(s.crossfade), @"ms" : @(s.milliseconds),
            @"type" : productString(@"type", NULL) ?: @"unknown",
            @"catalogue" : productString(@"catalogue", NULL) ?: @"unknown",
            @"switch" : @(SGFlag(SGKeyAutoMix, NO)), @"style" : @(SGAutoMixCurrentStyle()),
            @"saved" : [NSUserDefaults.standardUserDefaults arrayForKey:SGKeyAutoMixSaved] ?: @[],
            @"allows" : @(SGAutoMixAccountAllows()),
            // Every metadata key of the playing track and the next, to look for what a transition carries.
            @"now" : SGPlayerState().track.metadata ?: @{},
            @"next" : ([next isKindOfClass:NSClassFromString(@"SPTPlayerTrack")] ? ((SPTPlayerTrack *)next).metadata : nil) ?: @{},
        };
    });
    if (!result) *error = @"Spotify's settings are not read yet";
    return result;
}
#endif

%ctor {
    %init;
    Class cls = NSClassFromString(@"_TtC31Preferences_CorePreferencesImpl28SPTPreferencesImplementation");
    sg_transitionAPI =
        SGWGMethodMatches(class_getInstanceMethod(cls, @selector(audioAutomix)), @encode(BOOL), @[]) &&
        SGWGMethodMatches(class_getInstanceMethod(cls, @selector(audioCrossfade)), @encode(BOOL), @[]) &&
        SGWGMethodMatches(class_getInstanceMethod(cls, @selector(audioCrossfadeTime)), @encode(NSInteger), @[]) &&
        SGWGMethodMatches(class_getInstanceMethod(cls, @selector(setAudioAutomix:)), "v", @[@(@encode(BOOL))]) &&
        SGWGMethodMatches(class_getInstanceMethod(cls, @selector(setAudioCrossfade:)), "v", @[@(@encode(BOOL))]) &&
        SGWGMethodMatches(class_getInstanceMethod(cls, @selector(setAudioCrossfadeTime:)), "v", @[@(@encode(NSInteger))]);
    if (sg_transitionAPI) {
        %init(SGTransitionPreferenceHooks);
    } else {
        SGLog(@"automix: transition preference API unavailable");
    }
    SGRequireClasses(@[@"SPTCoreProductState"]);
    if (SGFlag(SGKeyAutoMix, NO)) { startProbe(); startAdaptive(); }
    dispatch_async(dispatch_get_main_queue(), ^{ SGAutoMixStartTransitionObserver(); });
    SGAutoMixAnalysisStart();
}
