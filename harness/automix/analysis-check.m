#import "../harness-fail.h"
#import "Shared/AutoMix/RTAnalysisCache.h"
#import "Shared/AutoMix/SGAutoMixPixieExports.h"
#import <sqlite3.h>
#import <UIKit/UIKit.h>

static void insertIndexValue(sqlite3 *db, NSString *uri, NSString *relative) {
    sqlite3_stmt *statement = NULL;
    HARNESS_CHECK(sqlite3_prepare_v2(db,
        "INSERT OR REPLACE INTO exports(track_key, relative_path) VALUES(?1, ?2)", -1, &statement, NULL) == SQLITE_OK);
    NSString *key = [uri stringByAppendingString:@"|m4a"];
    sqlite3_bind_text(statement, 1, key.UTF8String, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(statement, 2, relative.UTF8String, -1, SQLITE_TRANSIENT);
    HARNESS_CHECK(sqlite3_step(statement) == SQLITE_DONE);
    sqlite3_finalize(statement);
}

static void checkPixieLookup(NSURL *documents) {
    NSURL *root = [documents URLByAppendingPathComponent:@"Pixie Exports" isDirectory:YES];
    [NSFileManager.defaultManager removeItemAtURL:root error:nil];
    NSURL *file = [root URLByAppendingPathComponent:@"Artist/Album/Track.m4a"];
    HARNESS_CHECK([NSFileManager.defaultManager createDirectoryAtURL:file.URLByDeletingLastPathComponent
                                            withIntermediateDirectories:YES attributes:nil error:nil]);
    NSData *fixture = [@"fixture audio bytes" dataUsingEncoding:NSUTF8StringEncoding];
    HARNESS_CHECK([fixture writeToURL:file atomically:YES]);

    NSURL *database = [root URLByAppendingPathComponent:@".pixie-index.sqlite"];
    sqlite3 *db = NULL;
    HARNESS_CHECK(sqlite3_open(database.fileSystemRepresentation, &db) == SQLITE_OK);
    HARNESS_CHECK(sqlite3_exec(db, "CREATE TABLE exports(track_key TEXT PRIMARY KEY, relative_path TEXT NOT NULL UNIQUE) WITHOUT ROWID;",
                               NULL, NULL, NULL) == SQLITE_OK);
    NSString *uri = @"spotify:track:0123456789012345678901";
    insertIndexValue(db, uri, @"Artist/Album/Track.m4a");
    sqlite3_close(db);

    NSError *error = nil;
    NSURL *resolved = SGPixieExportURLForTrackURI(uri, &error);
    HARNESS_CHECK(!error && [resolved.path isEqualToString:file.path]);
    HARNESS_CHECK(!SGPixieExportURLForTrackURI(@"spotify:track:bad", &error) && error);
    HARNESS_CHECK(!SGPixieExportURLForTrackURI(@"spotify:track:1123456789012345678901", &error) && error);

    HARNESS_CHECK(sqlite3_open(database.fileSystemRepresentation, &db) == SQLITE_OK);
    insertIndexValue(db, uri, @"../outside.m4a");
    sqlite3_close(db);
    HARNESS_CHECK(!SGPixieExportURLForTrackURI(uri, &error) && error);
    [NSFileManager.defaultManager removeItemAtURL:root error:nil];
}

static void checkCache(NSURL *documents) {
    NSURL *source = [documents URLByAppendingPathComponent:@"analysis-cache-fixture.m4a"];
    HARNESS_CHECK([[NSData dataWithBytes:"audio" length:5] writeToURL:source atomically:YES]);
    double beats[] = {0.0, 0.5, 1.0, 1.5};
    float energy[] = {0.1f, 0.2f, 0.4f, 0.3f};
    RTTrackAnalysis original = {0};
    original.durationSeconds = 2.0;
    original.bpm = 120.0;
    original.bpmConfidence = 0.9;
    original.beatGridRegularity = 0.95;
    original.integratedLoudnessLUFS = -14.0;
    original.samplePeakDBFS = -1.5;
    original.camelotNumber = 8;
    original.beatCount = sizeof(beats) / sizeof(beats[0]);
    original.beatTimes = beats;
    original.energyCount = sizeof(energy) / sizeof(energy[0]);
    original.energy = energy;
    for (NSUInteger i = 0; i < 12; ++i) original.chroma[i] = i / 12.0;

    NSString *uri = @"spotify:track:0123456789012345678901";
    NSError *error = nil;
    NSDictionary *fingerprint = [RTAnalysisCache fingerprintForSourceURL:source error:&error];
    HARNESS_CHECK(fingerprint && !error);
    HARNESS_CHECK([RTAnalysisCache writeForTrackURI:uri sourceURL:source sourceFingerprint:fingerprint
                                            analysis:&original error:&error] && !error);
    RTTrackAnalysis restored = {0};
    HARNESS_CHECK([RTAnalysisCache readForTrackURI:uri sourceURL:source into:&restored error:&error] && !error);
    HARNESS_CHECK(restored.bpm == 120.0 && restored.integratedLoudnessLUFS == -14.0 &&
                  restored.beatCount == original.beatCount && restored.beatTimes[3] == 1.5 &&
                  restored.energyCount == original.energyCount && restored.energy[2] == 0.4f);
    RTTrackAnalysisDestroy(&restored);

    HARNESS_CHECK([[NSData dataWithBytes:"changed" length:7] writeToURL:source atomically:YES]);
    HARNESS_CHECK(![RTAnalysisCache readForTrackURI:uri sourceURL:source into:&restored error:&error] && error);
    [NSFileManager.defaultManager removeItemAtURL:source error:nil];
    NSURL *cache = [[NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject
        URLByAppendingPathComponent:@"Retrine/AutoMix" isDirectory:YES];
    [NSFileManager.defaultManager removeItemAtURL:cache error:nil];
}

@interface AutoMixAnalysisCheck : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AutoMixAnalysisCheck
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)application;
    (void)options;
    @autoreleasepool {
        NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                                  inDomains:NSUserDomainMask].firstObject;
        HARNESS_CHECK(documents != nil);
        checkPixieLookup(documents);
        checkCache(documents);
        NSLog(@"[harness] PASS AutoMix Pixie export lookup and analysis cache");
    }
    exit(0);
}
@end

int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AutoMixAnalysisCheck"); }
}
