#import "SGAutoMixPlannedOverride.h"
#import <math.h>

static NSString *const kOverrideErrorDomain = @"spotifyglass.automix.adaptive-plan-override";

static NSError *overrideError(NSInteger code, NSString *description) {
    return [NSError errorWithDomain:kOverrideErrorDomain code:code
                            userInfo:@{NSLocalizedDescriptionKey: description}];
}

static NSString *normalizedUID(NSString *uid) {
    return uid ?: @"";
}

static NSDictionary *recordFor(NSUserDefaults *defaults) {
    id value = [defaults objectForKey:SGKeyAutoMixPlannedOverride];
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

static BOOL validRecord(NSDictionary *record) {
    NSArray *settings = record[@"settings"];
    return [record[@"fromURI"] isKindOfClass:NSString.class] &&
        [record[@"fromUID"] isKindOfClass:NSString.class] &&
        [record[@"toURI"] isKindOfClass:NSString.class] &&
        [record[@"toUID"] isKindOfClass:NSString.class] &&
        [settings isKindOfClass:NSArray.class] && settings.count == 3 &&
        [settings[0] isKindOfClass:NSNumber.class] &&
        [settings[1] isKindOfClass:NSNumber.class] &&
        [settings[2] isKindOfClass:NSNumber.class];
}

static BOOL recordMatches(NSDictionary *record, NSString *fromURI, NSString *fromUID,
                          NSString *toURI, NSString *toUID) {
    return [record[@"fromURI"] isEqual:fromURI] &&
        [record[@"fromUID"] isEqual:normalizedUID(fromUID)] &&
        [record[@"toURI"] isEqual:toURI] &&
        [record[@"toUID"] isEqual:normalizedUID(toUID)];
}

BOOL SGAutoMixPlannedOverrideMatches(NSUserDefaults *defaults,
    NSString *fromURI, NSString *fromUID, NSString *toURI, NSString *toUID) {
    NSDictionary *record = recordFor(defaults);
    return validRecord(record) && recordMatches(record, fromURI, fromUID, toURI, toUID);
}

BOOL SGAutoMixPlannedOverrideTransitionFinished(
    NSString *fromURI, NSString *fromUID, NSString *toURI, NSString *toUID,
    NSString *currentURI, NSString *currentUID, double position,
    double outgoingEnd, double incomingEnd) {
    if (!currentURI.length || !isfinite(position) || position < 0) return NO;
    if ([currentURI isEqual:fromURI] && [normalizedUID(currentUID) isEqual:normalizedUID(fromUID)])
        return isfinite(outgoingEnd) && outgoingEnd > 0 && position >= outgoingEnd;
    if ([currentURI isEqual:toURI] && [normalizedUID(currentUID) isEqual:normalizedUID(toUID)])
        return isfinite(incomingEnd) && incomingEnd > 0 && position >= incomingEnd;
    return YES;
}

BOOL SGAutoMixPlannedOverrideCapture(NSUserDefaults *defaults,
    NSString *fromURI, NSString *fromUID, NSString *toURI, NSString *toUID,
    SGTransitionSettings original, NSError **error) {
    if (!defaults || !fromURI.length || !toURI.length) {
        if (error) *error = overrideError(1, @"Cannot save an AutoMix override without its settings store and pair identity.");
        return NO;
    }

    NSDictionary *existing = recordFor(defaults);
    if ([defaults objectForKey:SGKeyAutoMixPlannedOverride]) {
        if (validRecord(existing) && recordMatches(existing, fromURI, fromUID, toURI, toUID)) return YES;
        if (error) *error = overrideError(2, @"A different or invalid AutoMix override must be restored before saving another.");
        return NO;
    }

    NSDictionary *record = @{
        @"fromURI": fromURI,
        @"fromUID": normalizedUID(fromUID),
        @"toURI": toURI,
        @"toUID": normalizedUID(toUID),
        @"settings": @[@(original.automix), @(original.crossfade), @(original.milliseconds)],
    };
    [defaults setObject:record forKey:SGKeyAutoMixPlannedOverride];
    if (![defaults synchronize]) {
        if (error) *error = overrideError(3, @"Could not persist the original Spotify transition settings.");
        return NO;
    }
    return YES;
}

BOOL SGAutoMixPlannedOverrideRestore(NSUserDefaults *defaults,
    SGAutoMixOverrideRestoreReason reason, NSString *fromURI, NSString *fromUID,
    NSString *toURI, NSString *toUID, SGAutoMixOverrideWriter writer,
    BOOL *restored, NSError **error) {
    if (restored) *restored = NO;
    id stored = [defaults objectForKey:SGKeyAutoMixPlannedOverride];
    if (!stored) return YES;
    NSDictionary *record = recordFor(defaults);
    if (!validRecord(record)) {
        if (error) *error = overrideError(4, @"The saved AutoMix transition override is invalid; refusing another settings write.");
        return NO;
    }
    if (reason == SGAutoMixOverrideTransitionEnded &&
        !recordMatches(record, fromURI, fromUID, toURI, toUID)) return YES;
    if (!writer) {
        if (error) *error = overrideError(5, @"Cannot restore Spotify transition settings before Spotify's preferences are available.");
        return NO;
    }

    NSArray *values = record[@"settings"];
    SGTransitionSettings original = {
        [values[0] boolValue], [values[1] boolValue], [values[2] integerValue]
    };
    if (!writer(original)) {
        if (error) *error = overrideError(6, @"Spotify rejected restoration of the original transition settings.");
        return NO;
    }
    if (restored) *restored = YES;
    [defaults removeObjectForKey:SGKeyAutoMixPlannedOverride];
    if (![defaults synchronize]) {
        if (error) *error = overrideError(7, @"Restored Spotify settings, but could not persist clearing the AutoMix override marker.");
        return NO;
    }
    return YES;
}
