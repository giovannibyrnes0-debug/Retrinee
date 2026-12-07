#import <Foundation/Foundation.h>
#import <stdlib.h>
#import "Shared/AutoMix/SGAutoMixPlannedOverride.h"

static void require(BOOL condition, NSString *message) {
    if (!condition) {
        NSLog(@"FAIL: %@", message);
        exit(1);
    }
}

static BOOL sameSettings(SGTransitionSettings a, SGTransitionSettings b) {
    return a.automix == b.automix && a.crossfade == b.crossfade && a.milliseconds == b.milliseconds;
}

static void restoreCase(SGAutoMixOverrideRestoreReason reason, NSString *name, BOOL reopenDefaults) {
    NSString *suite = [NSString stringWithFormat:@"com.retrine.automix.override.%@", NSUUID.UUID.UUIDString];
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
    [defaults removePersistentDomainForName:suite];

    SGTransitionSettings original = {NO, NO, 4700};
    SGTransitionSettings current = {YES, YES, 9000};
    NSError *error = nil;
    require(SGAutoMixPlannedOverrideCapture(defaults, @"spotify:track:from", @"from-uid",
        @"spotify:track:to", @"to-uid", original, &error), [NSString stringWithFormat:@"%@ saves original settings", name]);

    if (reopenDefaults) defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
    __block SGTransitionSettings audible = current;
    BOOL restored = NO;
    BOOL ok = SGAutoMixPlannedOverrideRestore(defaults, reason,
        reason == SGAutoMixOverrideTransitionEnded ? @"spotify:track:from" : nil,
        reason == SGAutoMixOverrideTransitionEnded ? @"from-uid" : nil,
        reason == SGAutoMixOverrideTransitionEnded ? @"spotify:track:to" : nil,
        reason == SGAutoMixOverrideTransitionEnded ? @"to-uid" : nil,
        ^BOOL(SGTransitionSettings value) {
            audible = value;
            return YES;
        }, &restored, &error);
    require(ok && restored, [NSString stringWithFormat:@"%@ restores", name]);
    require(sameSettings(audible, original), [NSString stringWithFormat:@"%@ restores all three original values", name]);
    require(![defaults objectForKey:SGKeyAutoMixPlannedOverride],
        [NSString stringWithFormat:@"%@ clears the persisted override marker", name]);
    [defaults removePersistentDomainForName:suite];
}

int main(void) {
    @autoreleasepool {
        restoreCase(SGAutoMixOverrideTransitionEnded, @"transition end", NO);
        restoreCase(SGAutoMixOverrideDisabled, @"AutoMix disabled", NO);
        restoreCase(SGAutoMixOverrideNoAnalysis, @"pair lacks analysis", NO);
        restoreCase(SGAutoMixOverrideStaleAtLaunch, @"stale override after relaunch", YES);
        restoreCase(SGAutoMixOverrideStyleChanged, @"style leaves Adaptive", NO);
        restoreCase(SGAutoMixOverridePairChanged, @"pair changes", NO);
        require(!SGAutoMixPlannedOverrideTransitionFinished(@"spotify:track:a", @"a1",
            @"spotify:track:b", @"b1", @"spotify:track:a", @"a1", 45, 50, 5),
            @"pause or seek before the outgoing transition boundary is not a completed transition");
        require(!SGAutoMixPlannedOverrideTransitionFinished(@"spotify:track:a", @"a1",
            @"spotify:track:b", @"b1", @"spotify:track:b", @"b1", 4, 50, 5),
            @"pause or seek before the incoming transition boundary is not a completed transition");
        require(SGAutoMixPlannedOverrideTransitionFinished(@"spotify:track:a", @"a1",
            @"spotify:track:b", @"b1", @"spotify:track:a", @"a1", 50, 50, 5),
            @"outgoing endpoint completes the transition");
        require(SGAutoMixPlannedOverrideTransitionFinished(@"spotify:track:a", @"a1",
            @"spotify:track:b", @"b1", @"spotify:track:b", @"b1", 5, 50, 5),
            @"incoming endpoint completes the transition");
        require(SGAutoMixPlannedOverrideTransitionFinished(@"spotify:track:a", @"a1",
            @"spotify:track:b", @"b1", @"spotify:track:c", @"c1", 1, 50, 5),
            @"a skipped-to occurrence ends the original pair");

        NSString *suite = [NSString stringWithFormat:@"com.retrine.automix.override.%@", NSUUID.UUID.UUIDString];
        NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
        [defaults removePersistentDomainForName:suite];
        SGTransitionSettings original = {NO, YES, 5000};
        NSError *error = nil;
        require(SGAutoMixPlannedOverrideCapture(defaults, @"spotify:track:a", nil,
            @"spotify:track:b", nil, original, &error), @"capture first pair");
        require(SGAutoMixPlannedOverrideCapture(defaults, @"spotify:track:a", nil,
            @"spotify:track:b", nil, (SGTransitionSettings){YES, YES, 11000}, &error),
            @"same pair keeps the first original snapshot");
        require(!SGAutoMixPlannedOverrideCapture(defaults, @"spotify:track:c", nil,
            @"spotify:track:d", nil, original, &error), @"different pair requires restoring the old snapshot first");

        __block BOOL wrote = NO;
        BOOL restored = NO;
        require(SGAutoMixPlannedOverrideRestore(defaults, SGAutoMixOverrideTransitionEnded,
            @"spotify:track:c", nil, @"spotify:track:d", nil,
            ^BOOL(SGTransitionSettings value) { wrote = YES; return YES; }, &restored, &error) &&
            !wrote && !restored && [defaults objectForKey:SGKeyAutoMixPlannedOverride],
            @"unrelated transition end cannot restore another pair's settings");
        require(!SGAutoMixPlannedOverrideRestore(defaults, SGAutoMixOverrideDisabled,
            nil, nil, nil, nil, ^BOOL(SGTransitionSettings value) { return NO; }, &restored, &error) &&
            [defaults objectForKey:SGKeyAutoMixPlannedOverride],
            @"failed Spotify write leaves the recovery marker intact");
        require(SGAutoMixPlannedOverrideRestore(defaults, SGAutoMixOverrideDisabled, nil, nil, nil, nil,
            ^BOOL(SGTransitionSettings value) { return sameSettings(value, original); }, &restored, &error) &&
            restored, @"retry restores the first saved values");
        [defaults removePersistentDomainForName:suite];
        NSLog(@"PASS: AutoMix planned override restoration");
    }
    return 0;
}
