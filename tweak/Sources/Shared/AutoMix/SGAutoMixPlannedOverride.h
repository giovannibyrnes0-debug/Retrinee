#import <Foundation/Foundation.h>
#import "AutoMix.h"

typedef NS_ENUM(NSInteger, SGAutoMixOverrideRestoreReason) {
    SGAutoMixOverrideTransitionEnded,
    SGAutoMixOverrideDisabled,
    SGAutoMixOverrideNoAnalysis,
    SGAutoMixOverrideStaleAtLaunch,
    SGAutoMixOverrideStyleChanged,
    SGAutoMixOverridePairChanged,
};

typedef BOOL (^SGAutoMixOverrideWriter)(SGTransitionSettings settings);

FOUNDATION_EXPORT BOOL SGAutoMixPlannedOverrideMatches(NSUserDefaults *defaults,
    NSString *fromURI, NSString *fromUID, NSString *toURI, NSString *toUID);
FOUNDATION_EXPORT BOOL SGAutoMixPlannedOverrideTransitionFinished(
    NSString *fromURI, NSString *fromUID, NSString *toURI, NSString *toUID,
    NSString *currentURI, NSString *currentUID, double position,
    double outgoingEnd, double incomingEnd);
FOUNDATION_EXPORT BOOL SGAutoMixPlannedOverrideCapture(NSUserDefaults *defaults,
    NSString *fromURI, NSString *fromUID, NSString *toURI, NSString *toUID,
    SGTransitionSettings original, NSError **error);
FOUNDATION_EXPORT BOOL SGAutoMixPlannedOverrideRestore(NSUserDefaults *defaults,
    SGAutoMixOverrideRestoreReason reason, NSString *fromURI, NSString *fromUID,
    NSString *toURI, NSString *toUID, SGAutoMixOverrideWriter writer,
    BOOL *restored, NSError **error);
