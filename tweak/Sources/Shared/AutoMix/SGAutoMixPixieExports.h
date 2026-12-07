#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Returns only an indexed, regular Pixie M4A export beneath Documents/Pixie Exports.
// The SQLite index and exported media are opened read-only; no Pixie files are changed.
NSURL * _Nullable SGPixieExportURLForTrackURI(NSString *uri, NSError **error);

NS_ASSUME_NONNULL_END
