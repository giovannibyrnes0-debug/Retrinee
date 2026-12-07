// Player redesign: AutoMix's transitions shown in the player, from the Shared facts about the coming blend
// (Shared/AutoMix/SGTransitionFacts.h), each under its option on the AutoMix page (Shared/AutoMix/AutoMixPreview.h):
//
//     the progress bar  the outgoing window as a lighter band at the end of the song, and once the next song has
//                       come, its incoming window at its start until playback passes it (PlayerControls.x hands
//                       over the slider)
//     the queue         the kind of the next blend over Playing Next's first row (PlayerQueue.m)
//     the cover         both songs on one stage during the overlap, then the cover back (PlayerArtwork.x lends it)
//     the indicator     a pill during known-time Crossfades; the mini-player glyph lives in NowPlayingBar.x
//
// The band and the stage need the windows' times (`timesKnown`); the queue shows the kind whenever facts exist.
// Only the playing -> next pair has facts, so only the first row is annotated.
//
// UI and playback reconciliation run on main. Command hooks capture their epoch on the caller's thread.
#import <UIKit/UIKit.h>
#import "Shared/AutoMix/AutoMix.h"
#import "Shared/Player/PlayerState.h"

// Whether `track` is the facts' song `uri`: the same URI and, where both carry one, the same queue UID.
BOOL SGRMixTrackIs(SPTPlayerTrack *track, NSString *uri, NSString *uid);
NSString *SGRPlayerTrackUID(SPTPlayerTrack *track);
// Transitions in the queue, as the AutoMix page last stored it.
BOOL SGRMixShowsQueue(void);
// A progress bar's slider laid out (PlayerControls.x): its own bands, put into it once, follow the facts and its
// bounds and are placed again only when either changed; a hidden slider does nothing.
void SGRPlayerMixSliderLaidOut(UISlider *slider, BOOL fullPlayer);
void SGRPlayerInsertRestingRail(UISlider *slider, UIView *rail);
void SGRPlayerMixCoverLaidOut(void);
void SGRPlayerMixStageLostCover(void);
void SGRPlayerMixMorphChanged(BOOL hidden);

// The chosen still for `albumURI`, else the Spotify cover from `track`'s metadata, decoded off main: the largest
// for AutoMix's stage, a thumbnail's (Playing Next's rows, PlayerQueue.m) when `small`. `done` runs on main with the
// image, nil when the metadata names none (then at once, and nothing is returned) or it did not come. Cancelling the
// returned progress stops the download and the decoding where they are, and `done` is then never called.
NSURL *SGRPlayerTrackCoverURL(SPTPlayerTrack *track, NSString *albumURI, BOOL small);
NSArray<NSURL *> *SGRPlayerNativeCoverURLs(SPTPlayerTrack *track);
NSProgress *SGRLoadTrackCover(NSURL *url, void (^done)(UIImage *image));

#pragma mark - the cover's stage (PlayerArtwork.x)

@interface SGRMixPage : NSObject
@property(nonatomic, weak, readonly) UICollectionView *pager;
@property(nonatomic, weak, readonly) UIView *cover;
@property(nonatomic, readonly) NSIndexPath *item;
@end

@class SGRArtworkLease;
NSUInteger SGRPlayerMutationGeneration(SGRArtworkLease *lease);
SGRMixPage *SGRPlayerObservePage(UICollectionView *pager);
SGRMixPage *SGRPlayerCandidatePage(UICollectionView *pager);
BOOL SGRPlayerPagerMoving(UIScrollView *pager);
BOOL SGRPlayerPageMatches(SGRMixPage *page, NSString *uri, NSString *uid);
SGRArtworkLease *SGRPlayerAcquireArtwork(SGRMixPage *page, UIView *stage);
void SGRPlayerUpdateArtwork(SGRArtworkLease *lease, NSString *uri, NSString *uid, UIImage *discPrint);
void SGRPlayerReleaseArtwork(SGRArtworkLease *lease);
BOOL SGRPlayerMorphHoldsCover(void);
