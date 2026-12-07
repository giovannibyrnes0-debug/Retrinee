#import "SGAutoMixPixieExports.h"
#import <sqlite3.h>

static NSString *const kPixieExportErrorDomain = @"spotifyglass.automix.pixie-export";

static NSError *exportError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:kPixieExportErrorDomain code:code
                            userInfo:@{NSLocalizedDescriptionKey: message}];
}

static BOOL validTrackURI(NSString *uri) {
    if (![uri isKindOfClass:NSString.class] || uri.length != 36 || ![uri hasPrefix:@"spotify:track:"]) return NO;
    NSString *identifier = [uri substringFromIndex:14];
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:
        @"0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"] invertedSet];
    return identifier.length == 22 && [identifier rangeOfCharacterFromSet:invalid].location == NSNotFound;
}

static BOOL noSymlinksBetween(NSString *path, NSString *root) {
    NSString *standardPath = path.stringByStandardizingPath;
    NSString *standardRoot = root.stringByStandardizingPath;
    if (![standardPath isEqualToString:standardRoot] &&
        ![standardPath hasPrefix:[standardRoot stringByAppendingString:@"/"]]) return NO;
    for (NSString *at = standardPath; at.length > 1; at = at.stringByDeletingLastPathComponent) {
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:at error:nil];
        if ([attributes[NSFileType] isEqual:NSFileTypeSymbolicLink]) return NO;
        if ([at isEqualToString:standardRoot]) return YES;
    }
    return NO;
}

static BOOL safeRelativePath(NSString *relative) {
    if (![relative isKindOfClass:NSString.class] || !relative.length || [relative hasPrefix:@"/"] ||
        [relative containsString:@"\\"]) return NO;
    for (NSString *component in [relative componentsSeparatedByString:@"/"])
        if (!component.length || [component isEqualToString:@"."] || [component isEqualToString:@".."]) return NO;
    return YES;
}

NSURL *SGPixieExportURLForTrackURI(NSString *uri, NSError **error) {
    if (error) *error = nil;
    if (!validTrackURI(uri)) {
        if (error) *error = exportError(1, @"The URI is not a Spotify track URI.");
        return nil;
    }

    NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                              inDomains:NSUserDomainMask].firstObject;
    NSURL *root = [documents URLByAppendingPathComponent:@"Pixie Exports" isDirectory:YES];
    NSURL *database = [root URLByAppendingPathComponent:@".pixie-index.sqlite"];
    if (!documents || !noSymlinksBetween(database.path, root.path)) {
        if (error) *error = exportError(2, @"The Pixie export index is unavailable or has an unsafe path.");
        return nil;
    }
    NSDictionary *dbAttributes = [NSFileManager.defaultManager attributesOfItemAtPath:database.path error:nil];
    if (![dbAttributes[NSFileType] isEqual:NSFileTypeRegular]) {
        if (error) *error = exportError(3, @"No Pixie export index exists.");
        return nil;
    }

    sqlite3 *db = NULL;
    int opened = sqlite3_open_v2(database.fileSystemRepresentation, &db,
                                 SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, NULL);
    if (opened != SQLITE_OK) {
        NSString *message = db ? [NSString stringWithUTF8String:sqlite3_errmsg(db)] : @"Could not open the Pixie export index.";
        if (db) sqlite3_close(db);
        if (error) *error = exportError(4, message ?: @"Could not open the Pixie export index.");
        return nil;
    }
    sqlite3_busy_timeout(db, 100);
    sqlite3_stmt *statement = NULL;
    const char *sql = "SELECT relative_path FROM exports WHERE track_key = ?1 LIMIT 1";
    int prepared = sqlite3_prepare_v2(db, sql, -1, &statement, NULL);
    if (prepared == SQLITE_OK) {
        NSString *key = [uri stringByAppendingString:@"|m4a"];
        sqlite3_bind_text(statement, 1, key.UTF8String, -1, SQLITE_TRANSIENT);
    }
    int stepped = prepared == SQLITE_OK ? sqlite3_step(statement) : prepared;
    NSString *relative = nil;
    if (stepped == SQLITE_ROW) {
        const unsigned char *text = sqlite3_column_text(statement, 0);
        if (text) relative = [NSString stringWithUTF8String:(const char *)text];
    }
    NSString *databaseMessage = stepped != SQLITE_ROW && stepped != SQLITE_DONE
        ? [NSString stringWithUTF8String:sqlite3_errmsg(db)] : nil;
    sqlite3_finalize(statement);
    sqlite3_close(db);
    if (!relative) {
        if (error) *error = exportError(stepped == SQLITE_DONE ? 5 : 6,
            databaseMessage ?: (stepped == SQLITE_DONE ? @"No Pixie M4A export exists for this track."
                                                       : @"The Pixie export index could not be queried."));
        return nil;
    }
    if (!safeRelativePath(relative)) {
        if (error) *error = exportError(7, @"The Pixie export index contains an unsafe relative path.");
        return nil;
    }

    NSURL *file = [root URLByAppendingPathComponent:relative];
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:file.path error:nil];
    if (!noSymlinksBetween(file.path, root.path) ||
        ![attributes[NSFileType] isEqual:NSFileTypeRegular] ||
        [attributes[NSFileSize] unsignedLongLongValue] == 0) {
        if (error) *error = exportError(8, @"The indexed Pixie M4A export is missing or unsafe.");
        return nil;
    }
    return file;
}
