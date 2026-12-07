#import <Foundation/Foundation.h>
#import "RTMixPlanner.h"

NS_ASSUME_NONNULL_BEGIN

// Main-thread lookup for the analyzed playing -> first future pair. Queue UIDs keep repeated
// occurrences distinct; nil UIDs match only nil UIDs.
BOOL RTAutoMixPlanForTransition(NSString *fromURI, NSString * _Nullable fromUID,
                                NSString *toURI, NSString * _Nullable toUID,
                                RTMixPlan *plan);

void SGAutoMixAnalysisStart(void);
void SGAutoMixAnalysisReconcile(void);

NS_ASSUME_NONNULL_END
