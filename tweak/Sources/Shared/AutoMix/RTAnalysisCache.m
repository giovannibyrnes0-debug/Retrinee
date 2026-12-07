#import "RTAnalysisCache.h"
#import <CommonCrypto/CommonDigest.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>

static const NSUInteger kCacheVersion = 1;
static const unsigned long long kCacheLimit = 64ULL * 1024 * 1024;
static const NSUInteger kCacheEntryLimit = 256;
static const NSUInteger kCacheEntryMaxBytes = 16 * 1024 * 1024;
static NSString *const kCacheErrorDomain = @"spotifyglass.automix.analysis-cache";

static NSError *cacheError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:kCacheErrorDomain code:code
                            userInfo:@{NSLocalizedDescriptionKey: message}];
}

static NSURL *cacheDirectory(NSError **error) {
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory
                                                          inDomains:NSUserDomainMask].firstObject;
    if (!caches) {
        if (error) *error = cacheError(1, @"The app cache directory is unavailable.");
        return nil;
    }
    NSURL *directory = [caches URLByAppendingPathComponent:@"Retrine/AutoMix" isDirectory:YES];
    NSError *failure = nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES
                                                 attributes:nil error:&failure]) {
        if (error) *error = failure ?: cacheError(2, @"Could not create the AutoMix analysis cache.");
        return nil;
    }
    return directory;
}

static NSDictionary *sourceFingerprint(NSURL *url, NSError **error) {
    if (!url.isFileURL) {
        if (error) *error = cacheError(3, @"The analysis source is not a local file.");
        return nil;
    }
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:error];
    if (!attributes || ![attributes[NSFileType] isEqual:NSFileTypeRegular] ||
        [attributes[NSFileSize] unsignedLongLongValue] == 0) {
        if (error && !*error) *error = cacheError(4, @"The analysis source is not a non-empty regular file.");
        return nil;
    }
    NSDate *modified = attributes[NSFileModificationDate];
    NSNumber *fileNumber = attributes[NSFileSystemFileNumber];
    NSNumber *systemNumber = attributes[NSFileSystemNumber];
    if (![modified isKindOfClass:NSDate.class] || ![fileNumber isKindOfClass:NSNumber.class]) {
        if (error) *error = cacheError(5, @"The analysis source has no stable file identity.");
        return nil;
    }
    return @{
        @"size": attributes[NSFileSize],
        @"modified": @([modified timeIntervalSince1970]),
        @"file": fileNumber,
        @"system": systemNumber ?: @0,
    };
}

static NSURL *cacheURL(NSString *uri, NSURL *directory) {
    NSData *bytes = [uri dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(bytes.bytes, (CC_LONG)bytes.length, digest);
    NSMutableString *name = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2 + 5];
    for (NSUInteger i = 0; i < sizeof(digest); ++i) [name appendFormat:@"%02x", digest[i]];
    [name appendString:@".plist"];
    return [directory URLByAppendingPathComponent:name];
}

static BOOL validNumber(id value) {
    return [value isKindOfClass:NSNumber.class] && isfinite([value doubleValue]);
}

static NSData *dataForArray(const void *values, size_t count, size_t elementSize) {
    if (!count) return NSData.data;
    if (!values || count > NSUIntegerMax / elementSize) return nil;
    return [NSData dataWithBytes:values length:count * elementSize];
}

static NSDictionary *dictionaryForAnalysis(const RTTrackAnalysis *analysis, NSDictionary *source) {
    if (!analysis || !isfinite(analysis->durationSeconds) || analysis->durationSeconds <= 0 ||
        analysis->energyCount > (size_t)ceil(analysis->durationSeconds * RT_ANALYSIS_ENERGY_BINS_PER_SECOND) + 1 ||
        analysis->beatCount > 300000) return nil;
    const double scalars[] = {
        analysis->bpm, analysis->bpmConfidence, analysis->beatGridRegularity, analysis->firstBeatSeconds,
        analysis->downbeatSeconds, analysis->silenceHeadSeconds, analysis->silenceTailSeconds,
        analysis->introEndSeconds, analysis->outroStartSeconds, analysis->integratedLoudnessLUFS,
        analysis->samplePeakDBFS, analysis->keyConfidence,
    };
    for (NSUInteger i = 0; i < sizeof(scalars) / sizeof(scalars[0]); ++i)
        if (!isfinite(scalars[i])) return nil;
    NSData *beats = dataForArray(analysis->beatTimes, analysis->beatCount, sizeof(double));
    NSData *energy = dataForArray(analysis->energy, analysis->energyCount, sizeof(float));
    if (!beats || !energy || beats.length + energy.length > kCacheEntryMaxBytes) return nil;

    NSMutableArray *chroma = [NSMutableArray arrayWithCapacity:12];
    for (NSUInteger i = 0; i < 12; ++i) {
        if (!isfinite(analysis->chroma[i])) return nil;
        [chroma addObject:@(analysis->chroma[i])];
    }
    return @{
        @"version": @(kCacheVersion),
        @"source": source,
        @"duration": @(analysis->durationSeconds),
        @"bpm": @(analysis->bpm),
        @"bpmConfidence": @(analysis->bpmConfidence),
        @"regularity": @(analysis->beatGridRegularity),
        @"firstBeat": @(analysis->firstBeatSeconds),
        @"downbeat": @(analysis->downbeatSeconds),
        @"silenceHead": @(analysis->silenceHeadSeconds),
        @"silenceTail": @(analysis->silenceTailSeconds),
        @"introEnd": @(analysis->introEndSeconds),
        @"outroStart": @(analysis->outroStartSeconds),
        @"loudness": @(analysis->integratedLoudnessLUFS),
        @"samplePeak": @(analysis->samplePeakDBFS),
        @"chroma": chroma,
        @"keyConfidence": @(analysis->keyConfidence),
        @"camelot": @(analysis->camelotNumber),
        @"minor": @(analysis->keyIsMinor),
        @"abrupt": @(analysis->abruptEnding),
        @"spoken": @(analysis->likelySpokenWord),
        @"beatCount": @(analysis->beatCount),
        @"beats": beats,
        @"energyCount": @(analysis->energyCount),
        @"energy": energy,
    };
}

static BOOL restoreAnalysis(NSDictionary *entry, NSDictionary *source, RTTrackAnalysis *analysis) {
    if (![entry isKindOfClass:NSDictionary.class] ||
        [entry[@"version"] unsignedIntegerValue] != kCacheVersion ||
        ![entry[@"source"] isEqual:source]) return NO;
    NSArray *scalarKeys = @[@"duration", @"bpm", @"bpmConfidence", @"regularity", @"firstBeat", @"downbeat",
                            @"silenceHead", @"silenceTail", @"introEnd", @"outroStart", @"loudness", @"samplePeak",
                            @"keyConfidence"];
    for (NSString *key in scalarKeys) if (!validNumber(entry[key])) return NO;
    for (NSString *key in @[@"camelot", @"minor", @"abrupt", @"spoken", @"beatCount", @"energyCount"])
        if (!validNumber(entry[key])) return NO;
    NSArray *chroma = entry[@"chroma"];
    NSData *beats = entry[@"beats"], *energy = entry[@"energy"];
    NSUInteger beatCount = [entry[@"beatCount"] unsignedIntegerValue];
    NSUInteger energyCount = [entry[@"energyCount"] unsignedIntegerValue];
    double duration = [entry[@"duration"] doubleValue];
    if (!isfinite(duration) || duration <= 0 || duration > 480) return NO;
    if (![chroma isKindOfClass:NSArray.class] || chroma.count != 12 ||
        ![beats isKindOfClass:NSData.class] || ![energy isKindOfClass:NSData.class] ||
        beatCount > 300000 || energyCount > (NSUInteger)ceil(duration * RT_ANALYSIS_ENERGY_BINS_PER_SECOND) + 1 ||
        beats.length != beatCount * sizeof(double) || energy.length != energyCount * sizeof(float) ||
        beats.length + energy.length > kCacheEntryMaxBytes || [entry[@"camelot"] unsignedIntegerValue] > 12) return NO;
    for (id value in chroma) if (!validNumber(value)) return NO;
    const double *beatValues = beats.bytes;
    for (NSUInteger i = 0; i < beatCount; ++i)
        if (!isfinite(beatValues[i]) || beatValues[i] < 0 || beatValues[i] > duration ||
            (i && beatValues[i] <= beatValues[i - 1])) return NO;
    const float *energyValues = energy.bytes;
    for (NSUInteger i = 0; i < energyCount; ++i)
        if (!isfinite(energyValues[i])) return NO;

    RTTrackAnalysis restored = {0};
    restored.durationSeconds = duration;
    restored.bpm = [entry[@"bpm"] doubleValue];
    restored.bpmConfidence = [entry[@"bpmConfidence"] doubleValue];
    restored.beatGridRegularity = [entry[@"regularity"] doubleValue];
    restored.firstBeatSeconds = [entry[@"firstBeat"] doubleValue];
    restored.downbeatSeconds = [entry[@"downbeat"] doubleValue];
    restored.silenceHeadSeconds = [entry[@"silenceHead"] doubleValue];
    restored.silenceTailSeconds = [entry[@"silenceTail"] doubleValue];
    restored.introEndSeconds = [entry[@"introEnd"] doubleValue];
    restored.outroStartSeconds = [entry[@"outroStart"] doubleValue];
    restored.integratedLoudnessLUFS = [entry[@"loudness"] doubleValue];
    restored.samplePeakDBFS = [entry[@"samplePeak"] doubleValue];
    restored.keyConfidence = [entry[@"keyConfidence"] doubleValue];
    restored.camelotNumber = [entry[@"camelot"] unsignedIntValue];
    restored.keyIsMinor = [entry[@"minor"] boolValue];
    restored.abruptEnding = [entry[@"abrupt"] boolValue];
    restored.likelySpokenWord = [entry[@"spoken"] boolValue];
    restored.beatCount = beatCount;
    restored.energyCount = energyCount;
    for (NSUInteger i = 0; i < 12; ++i) restored.chroma[i] = [chroma[i] doubleValue];
    if (beatCount) {
        restored.beatTimes = malloc(beats.length);
        if (!restored.beatTimes) return NO;
        memcpy(restored.beatTimes, beats.bytes, beats.length);
    }
    if (energyCount) {
        restored.energy = malloc(energy.length);
        if (!restored.energy) {
            RTTrackAnalysisDestroy(&restored);
            return NO;
        }
        memcpy(restored.energy, energy.bytes, energy.length);
    }
    *analysis = restored;
    return YES;
}

static void trimCache(NSURL *directory) {
    NSArray<NSURL *> *files = [NSFileManager.defaultManager contentsOfDirectoryAtURL:directory
        includingPropertiesForKeys:@[NSURLFileSizeKey, NSURLContentModificationDateKey] options:0 error:nil];
    if (!files) return;
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray arrayWithCapacity:files.count];
    unsigned long long total = 0;
    for (NSURL *url in files) {
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:nil];
        if (![attributes[NSFileType] isEqual:NSFileTypeRegular]) continue;
        unsigned long long size = [attributes[NSFileSize] unsignedLongLongValue];
        total += size;
        [entries addObject:@{@"url": url, @"size": @(size),
                             @"date": attributes[NSFileModificationDate] ?: NSDate.distantPast}];
    }
    [entries sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"date"] compare:b[@"date"]];
    }];
    while (entries.count > kCacheEntryLimit || total > kCacheLimit) {
        NSDictionary *oldest = entries.firstObject;
        if (!oldest) break;
        [NSFileManager.defaultManager removeItemAtURL:oldest[@"url"] error:nil];
        total -= [oldest[@"size"] unsignedLongLongValue];
        [entries removeObjectAtIndex:0];
    }
}

@implementation RTAnalysisCache

+ (NSDictionary<NSString *,id> *)fingerprintForSourceURL:(NSURL *)sourceURL error:(NSError **)error {
    @synchronized(self) {
        return sourceFingerprint(sourceURL, error);
    }
}

+ (BOOL)readForTrackURI:(NSString *)uri sourceURL:(NSURL *)sourceURL
                   into:(RTTrackAnalysis *)analysis error:(NSError **)error {
    if (!analysis || !uri.length) {
        if (error) *error = cacheError(6, @"A track URI and output analysis are required.");
        return NO;
    }
    memset(analysis, 0, sizeof(*analysis));
    @synchronized(self) {
        NSError *failure = nil;
        NSDictionary *source = sourceFingerprint(sourceURL, &failure);
        NSURL *directory = source ? cacheDirectory(&failure) : nil;
        NSURL *url = directory ? cacheURL(uri, directory) : nil;
        if (!url) {
            if (error) *error = failure;
            return NO;
        }
        NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:&failure];
        if (!data) {
            if (failure && failure.code != NSFileReadNoSuchFileError && error) *error = failure;
            return NO;
        }
        if (data.length > kCacheEntryMaxBytes) {
            [NSFileManager.defaultManager removeItemAtURL:url error:nil];
            if (error) *error = cacheError(7, @"The cached analysis exceeds its size limit.");
            return NO;
        }
        id propertyList = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable
                                                                       format:nil error:&failure];
        if (!restoreAnalysis(propertyList, source, analysis)) {
            [NSFileManager.defaultManager removeItemAtURL:url error:nil];
            if (error) *error = failure ?: cacheError(8, @"The cached analysis is invalid or stale.");
            return NO;
        }
        [NSFileManager.defaultManager setAttributes:@{NSFileModificationDate: NSDate.date} ofItemAtPath:url.path error:nil];
        return YES;
    }
}

+ (BOOL)writeForTrackURI:(NSString *)uri sourceURL:(NSURL *)sourceURL
        sourceFingerprint:(NSDictionary<NSString *,id> *)expectedSource
                analysis:(const RTTrackAnalysis *)analysis error:(NSError **)error {
    if (!analysis || !uri.length) {
        if (error) *error = cacheError(6, @"A track URI and analysis are required.");
        return NO;
    }
    @synchronized(self) {
        NSError *failure = nil;
        NSDictionary *source = sourceFingerprint(sourceURL, &failure);
        if (source && ![source isEqual:expectedSource]) {
            if (error) *error = cacheError(11, @"The analysis source changed before its cache entry could be written.");
            return NO;
        }
        NSURL *directory = source ? cacheDirectory(&failure) : nil;
        NSURL *url = directory ? cacheURL(uri, directory) : nil;
        NSDictionary *entry = url ? dictionaryForAnalysis(analysis, source) : nil;
        if (!entry) {
            if (error) *error = failure ?: cacheError(9, @"The analysis cannot be serialized safely.");
            return NO;
        }
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:entry format:NSPropertyListBinaryFormat_v1_0
                                                                 options:0 error:&failure];
        if (!data || data.length > kCacheEntryMaxBytes ||
            ![data writeToURL:url options:NSDataWritingAtomic error:&failure]) {
            if (error) *error = failure ?: cacheError(12, @"Could not persist the analysis cache entry.");
            return NO;
        }
        trimCache(directory);
        return YES;
    }
}

@end
