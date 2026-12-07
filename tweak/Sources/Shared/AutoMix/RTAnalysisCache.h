#import <Foundation/Foundation.h>
#include "RTTrackAnalyzer.h"

NS_ASSUME_NONNULL_BEGIN

@interface RTAnalysisCache : NSObject
+ (nullable NSDictionary<NSString *, id> *)fingerprintForSourceURL:(NSURL *)sourceURL error:(NSError **)error;
+ (BOOL)readForTrackURI:(NSString *)uri sourceURL:(NSURL *)sourceURL
                 into:(RTTrackAnalysis *)analysis error:(NSError **)error;
+ (BOOL)writeForTrackURI:(NSString *)uri sourceURL:(NSURL *)sourceURL
        sourceFingerprint:(NSDictionary<NSString *, id> *)sourceFingerprint
                analysis:(const RTTrackAnalysis *)analysis error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
