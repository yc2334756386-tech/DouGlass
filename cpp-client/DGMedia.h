#pragma once
#import "DGCommon.h"
@interface DGFeedCell : UICollectionViewCell
@property(nonatomic,copy) void (^commentsAction)(void);
@property(nonatomic,copy) void (^profileAction)(void);
@property(nonatomic,copy) void (^musicAction)(void);
@property(nonatomic,copy) void (^moreAction)(void);
@property(nonatomic,copy) void (^cleanScreenAction)(void);
@property(nonatomic,copy) void (^actionMenuAction)(CGPoint point);
@property(nonatomic,copy) void (^dismissCommentsAction)(void);
@property(nonatomic,copy) BOOL (^advanceAction)(void);
@property(nonatomic,copy) void (^viewedAction)(void);
@property(nonatomic,copy) void (^checkpointAction)(void);
@property(nonatomic,copy) void (^recommendationWatchAction)(int strength);
@property(nonatomic,strong) DGBridge *bridge;
@property(nonatomic,weak) UIViewController *presenter;
- (void)display:(const Work &)work;
- (void)applyPlaybackQuality;
- (NSString *)workIdentifier;
- (void)displayPendingRecord:(NSDictionary *)record;
- (void)active:(BOOL)active;
- (void)compact:(BOOL)compact;
- (void)cleanScreen:(BOOL)clean;
- (void)mediaHeight:(CGFloat)height;
- (void)mediaHeight:(CGFloat)height animationDuration:(NSTimeInterval)duration;
- (void)mediaHeight:(CGFloat)height animationDuration:(NSTimeInterval)duration alongsidePanel:(BOOL)alongsidePanel;
- (void)interactiveMediaHeight:(CGFloat)height;
- (void)enterBackgroundKeepingPlayback:(BOOL)keep audioOnly:(BOOL)audioOnly;
- (void)leaveBackground;
- (void)suspendForegroundWork;
- (NSString *)selectedImageURL;
- (NSString *)selectedMotionURL;
- (void)saveCurrentFrame;
- (void)releaseUnusedResources;
- (void)discardInactiveMedia;
- (void)pagingInMotion:(BOOL)inMotion;
- (BOOL)hasRenderedMedia;
- (void)stagePreparedVideo;
- (void)prepareVisibleVideo;
- (double)currentPlaybackPosition;
- (BOOL)isPlaybackPaused;
- (BOOL)isPlaybackActive;
- (void)restorePlaybackPosition:(double)seconds paused:(BOOL)paused;
- (CGFloat)notificationTopInView:(UIView *)view;
@end
void DGWarmWorks(const std::vector<Work> &works, NSInteger index);
void DGSuspendPrerolls(void);
void DGDeferPrerolls(void);
void DGClearPlayers(void);
void DGResetWorkPlayback(NSString *identifier);

void DGTrimPlayers(void);

BOOL DGAutomaticPiPAvailable(void);
CGFloat DGFeedNotificationTop(UIViewController *host);
void DGSaveCurrentFrame(UIViewController *host);
