#import "DGMedia.h"
#import "DGFeedCache.h"
#import "DGDiagnostics.h"
#import "DGHoldDiagnostics.h"
#import "DGPlaybackResume.h"
#import "DGPreferences.h"
#import "DGAnimation.h"
#import "DGPhotoNavigator.h"
#import <AVKit/AVKit.h>
#import <VideoToolbox/VideoToolbox.h>
#import "DGRefreshPiP.h"
#import "DGAmbient.h"
#import "DGVideoFrames.h"
#import "DGVideoDecoder.h"
#import "DGTimeline.h"
#import "DGDanmaku.h"
#import "DGImageMotion.h"
#include "InteractionState.hpp"
#include "PlaybackPolicy.hpp"
#include "PlaybackResources.hpp"
#include "PlayerCore.hpp"
#include "DanmakuTimeline.hpp"
#include "ContrastMap.hpp"
#import <QuartzCore/QuartzCore.h>
#import <CoreImage/CoreImage.h>
static void DGFreezeLayer(CALayer *layer,BOOL freeze){
 if(freeze){if(layer.speed==0)return;CFTimeInterval time=[layer convertTime:CACurrentMediaTime() fromLayer:nil];layer.speed=0;layer.timeOffset=time;}
 else if(layer.speed==0){CFTimeInterval time=layer.timeOffset;layer.speed=1;layer.timeOffset=0;layer.beginTime=0;layer.beginTime=[layer convertTime:CACurrentMediaTime() fromLayer:nil]-time;}
}
static void DGSetLayerPlaybackRate(CALayer *layer,double rate){
 if(!std::isfinite(rate)||rate<0||fabs(layer.speed-rate)<.001)return;
 CFTimeInterval now=CACurrentMediaTime(),local=[layer convertTime:now fromLayer:nil];
 CFTimeInterval parent=layer.superlayer?[layer.superlayer convertTime:now fromLayer:nil]:now;
 layer.speed=rate;layer.timeOffset=local;layer.beginTime=parent;
}
static BOOL DGPrewarmAllowed=NO;
@interface DGPrepared:NSObject {
@public
 std::shared_ptr<douglass::PreparedPlaybackState> lifecycle;
}
@property(nonatomic,strong) AVPlayer *player;
@property(nonatomic,strong) AVPlayerItem *item;
@property(nonatomic,readonly) NSUInteger leases;
@property(nonatomic,readonly) BOOL warming,warmed,retired;
@property(nonatomic) BOOL needsBeginning;
@property(nonatomic) uint64_t resourceID;
@property(nonatomic) CFTimeInterval createdAt;
@property(nonatomic,copy) NSString *sourceKind;
@property(nonatomic,readonly) DGVideoDecodeMode decoderMode;
- (instancetype)initWithURL:(NSString *)url pitchAlgorithm:(AVAudioTimePitchAlgorithm)algorithm decoder:(DGVideoDecodeMode)mode;
- (void)warm;
- (void)requestWarm;
- (void)suspendWarm;
- (void)retire;
- (BOOL)acquireLease;
- (void)releaseLease;
- (void)dispose;
@end
@implementation DGPrepared {
 BOOL _observing,_disposed;
}
- (NSUInteger)leases{return lifecycle->leases();}
- (BOOL)warming{return lifecycle->warming();}
- (BOOL)warmed{return lifecycle->warmed();}
- (BOOL)retired{return lifecycle->retired();}
- (BOOL)needsBeginning{return lifecycle->rewindRequired();}
- (void)setNeedsBeginning:(BOOL)value{lifecycle->rewindRequired(value);}
- (instancetype)initWithURL:(NSString *)url pitchAlgorithm:(AVAudioTimePitchAlgorithm)algorithm decoder:(DGVideoDecodeMode)mode {
 if((self=[super init])){
  _decoderMode=mode;
  lifecycle=std::make_shared<douglass::PreparedPlaybackState>();
  _createdAt=CACurrentMediaTime();NSURL *address=[NSURL URLWithString:url];_sourceKind=address.fileURL?@"local":([address.path containsString:@"/aweme/v1/play/"]?@"redirect":@"direct");
  _item=[AVPlayerItem playerItemWithAsset:Asset(url)];
  _item.preferredForwardBufferDuration=8;
  _item.audioTimePitchAlgorithm=algorithm;
  _player=[AVPlayer new];_player.automaticallyWaitsToMinimizeStalling=NO;
  [_player addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:NULL];[_item addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:NULL];
  _observing=YES;
  // Fix the decoder output topology before binding or prerolling this item.
  if(mode==DGVideoDecodeMode::automatic)DGPrepareVideoFrameOutput(_item);
  [_player replaceCurrentItemWithPlayerItem:_item];
  DGDiagnostic(@"playback.pipeline.bound",[NSString stringWithFormat:@"ms=%.0f",(CACurrentMediaTime()-_createdAt)*1000]);
 }return self;
}
- (void)warm {
    if(!NSThread.isMainThread){__weak DGPrepared *weak=self;dispatch_async(dispatch_get_main_queue(),^{[weak warm];});return;}
    const auto ticket=lifecycle->beginWarm(DGPrewarmAllowed,
        UIApplication.sharedApplication.applicationState==UIApplicationStateActive,
        _item.status==AVPlayerItemStatusReadyToPlay&&_player.status==AVPlayerStatusReadyToPlay,_player.rate==0);
    if(!ticket)return;
    __weak DGPrepared *weak=self;const CFTimeInterval started=CACurrentMediaTime();
    const auto generation=*ticket;
    [_player prerollAtRate:1 completionHandler:^(BOOL ok){
     dispatch_async(dispatch_get_main_queue(),^{
      DGPrepared *prepared=weak;
      if(!prepared||!prepared->lifecycle->finishWarm(generation,ok))return;
      if(DGDiagnosticEnabled())DGDiagnostic(@"playback.preroll",[NSString stringWithFormat:@"ms=%.0f result=%d",
          (CACurrentMediaTime()-started)*1000,prepared.warmed]);
      if(prepared.warmed)[NSNotificationCenter.defaultCenter postNotificationName:@"DGPreparedVideoWarmed" object:prepared];
     });
    }];
}
- (void)requestWarm{lifecycle->requestWarm();[self warm];}
- (void)suspendWarm{if(lifecycle->suspendWarm())[_player cancelPendingPrerolls];}
- (BOOL)acquireLease {
 if(!lifecycle->acquire())return NO;
 [self suspendWarm];
 return YES;
}
- (void)releaseLease {
 switch(lifecycle->release()){
  case douglass::PreparedPlaybackState::Release::inUse:break;
  case douglass::PreparedPlaybackState::Release::idle:
   [_player pause];DGReleaseVideoFrameCache(_item);break;
  case douglass::PreparedPlaybackState::Release::dispose:[self dispose];break;
 }
}
- (void)dispose {
 if(_disposed)return;
 _disposed=YES;
 if(_observing){
  _observing=NO;
  [_player removeObserver:self forKeyPath:@"status"];
  [_item removeObserver:self forKeyPath:@"status"];
 }
 [_player cancelPendingPrerolls];
 [_item cancelPendingSeeks];
 [_item.asset cancelLoading];
 DGReleaseVideoFrameCache(_item);
 [_player pause];
 [_player replaceCurrentItemWithPlayerItem:nil];
 _item=nil;_player=nil;
 DGDiagnostic(@"playback.resource.disposed",nil);
}
- (void)retire {
    const BOOL unleased=lifecycle->retire();
    [_player cancelPendingPrerolls];
    DGReleaseVideoFrameCache(_item);
    if(unleased)[self dispose];
}
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
 if(object==_item&&_item.status==AVPlayerItemStatusReadyToPlay)DGDiagnostic(@"playback.asset_ready",[NSString stringWithFormat:@"ms=%.0f source=%@",(CACurrentMediaTime()-_createdAt)*1000,_sourceKind]);
 if(object==_player||object==_item)[self warm];
}
- (void)dealloc {
 if(_observing){[_player removeObserver:self forKeyPath:@"status"];[_item removeObserver:self forKeyPath:@"status"];}
 [_player cancelPendingPrerolls];[_player pause];
 [_item.asset cancelLoading];
}
@end
static NSHashTable<DGFeedCell *> *MediaCells() {
    static NSHashTable<DGFeedCell *> *cells;
    static dispatch_once_t once;
    dispatch_once(&once,^{cells=[NSHashTable weakObjectsHashTable];});
    return cells;
}
@interface DGFeedCell (MediaCleanup)
- (void)discardInactiveMedia;
- (void)resetPlaybackForWork:(NSString *)identifier;
- (BOOL)keepsDisplayAwake;
@end
static void DGUpdateGalleryWake(){
 BOOL awake=NO;for(DGFeedCell *cell in MediaCells().allObjects)if(cell.window&&[cell keepsDisplayAwake]){awake=YES;break;}
 if(UIApplication.sharedApplication.idleTimerDisabled!=awake)UIApplication.sharedApplication.idleTimerDisabled=awake;
}
static douglass::PlaybackResourcePool ResourcePolicy;
static NSMutableDictionary<NSNumber *,DGPrepared *> *PlayerResources(){
 static NSMutableDictionary *resources;
 static dispatch_once_t once;
 dispatch_once(&once,^{resources=[NSMutableDictionary dictionary];});
 return resources;
}
static void ReleaseResources(const std::vector<douglass::PlaybackResourcePool::ID> &identifiers){
 for(const auto identifier:identifiers){
  DGPrepared *prepared=PlayerResources()[@(identifier)];
  [prepared retire];
  [PlayerResources() removeObjectForKey:@(identifier)];
 }
}
static void TrackResource(DGPrepared *prepared,NSString *key,const Work &work){
 const auto admission=ResourcePolicy.insert(String(key),work.id,prepared->lifecycle);
 prepared.resourceID=admission.id;
 if(admission.id)PlayerResources()[@(admission.id)]=prepared;
 ReleaseResources(admission.retired);
}
static void TraceResources(){
 if(!DGDiagnosticEnabled())return;
 const auto counts=ResourcePolicy.counts();
 DGDiagnostic(@"playback.resources",[NSString stringWithFormat:@"retained=%lu leased=%lu warming=%lu warmed=%lu",
    (unsigned long)counts.total,(unsigned long)counts.leased,(unsigned long)counts.warming,(unsigned long)counts.ready]);
}
void DGSuspendPrerolls(void){DGPrewarmAllowed=NO;for(DGPrepared *prepared in PlayerResources().allValues)[prepared suspendWarm];}
void DGDeferPrerolls(void){DGPrewarmAllowed=NO;}
static NSString *PlayerURL(const Work &work){
 if(work.originalQualityRequested)return Text(work.play);
 NSString *identifier=Text(work.id);
 NSURL *file=DGCacheLocalVideo(identifier)?:DGPlaybackResumeLocalVideo(identifier);
 return file.absoluteString?:Text(work.play);
}
static NSString *PoolKey(const Work &work){return [NSString stringWithFormat:@"%@|%@",Text(work.id),PlayerURL(work)];}
static DGVideoDecodeMode DecoderForWork(const Work &work){
 return work.isLive?DGVideoDecodeMode::automatic:DGVideoDecodePreference();
}
static BOOL MatchesPreparation(DGPrepared *prepared,AVAudioTimePitchAlgorithm algorithm){
 return prepared&&!prepared.retired&&prepared.item.status!=AVPlayerItemStatusFailed
     &&[prepared.item.audioTimePitchAlgorithm isEqualToString:algorithm];
}
static DGPrepared *PreparedForWork(const Work &work,AVAudioTimePitchAlgorithm algorithm){
 DGPrepared *prepared=PlayerResources()[@(ResourcePolicy.find(String(PoolKey(work))))];
 if(MatchesPreparation(prepared,algorithm))return prepared;
 // A disk download may finish after this URL was already prepared. Retain the
 // decoded stream instead of discarding its preroll to open the new local file.
 NSString *streamKey=[NSString stringWithFormat:@"%@|%@",Text(work.id),Text(work.play)];
 prepared=PlayerResources()[@(ResourcePolicy.find(String(streamKey)))];
 return MatchesPreparation(prepared,algorithm)&&(prepared.warmed||prepared.warming||prepared.item.status==AVPlayerItemStatusReadyToPlay)?prepared:nil;
}
static DGPrepared *Obtain(const Work &work,bool exclusive=false){
 if(work.play.empty())return nil;
 AVAudioTimePitchAlgorithm algorithm=AVAudioTimePitchAlgorithmTimeDomain;
 const auto mode=DecoderForWork(work);
 if(mode!=DGVideoDecodeMode::automatic)
  return [[DGPrepared alloc]initWithURL:PlayerURL(work) pitchAlgorithm:algorithm decoder:mode];
 NSString *key=PoolKey(work);
 DGPrepared *prepared=PreparedForWork(work,algorithm);
 BOOL occupied=exclusive&&prepared.leases>0;
 if(occupied)prepared=nil;
 BOOL reused=prepared!=nil;
 if(!prepared){
  prepared=[[DGPrepared alloc]initWithURL:PlayerURL(work) pitchAlgorithm:algorithm decoder:mode];
  TrackResource(prepared,key,work);
  if(occupied)DGDiagnostic(@"playback.pool.isolated",@"reason=existing_reader_lease");
 }
 if(DGDiagnosticEnabled())DGDiagnostic(@"playback.prepare",[NSString stringWithFormat:@"reuse=%d source=%@ ready=%d warmed=%d pool=%lu",reused,prepared.sourceKind,prepared.item.status==AVPlayerItemStatusReadyToPlay,prepared.warmed,(unsigned long)ResourcePolicy.counts().total]);
 return prepared;
}
void DGWarmWorks(const std::vector<Work>&works,NSInteger index){
 if(UIApplication.sharedApplication.applicationState!=UIApplicationStateActive||index<0||index>=(NSInteger)works.size())return;
 if(NSProcessInfo.processInfo.lowPowerModeEnabled){
  DGDeferPrerolls();
  ReleaseResources(ResourcePolicy.trimIdle());
  return;
 }
 DGPrewarmAllowed=YES;
 std::vector<std::string> nearby;
 nearby.reserve(3);
 // Retain the previous prepared item without starting another download behind the user.
 for(NSInteger i=MAX(0,index-1);i<=MIN((NSInteger)works.size()-1,index+1);++i)nearby.push_back(works[i].id);
 NSInteger next=index+1;
 if(next<(NSInteger)works.size()&&!works[next].photo()&&!works[next].play.empty()&&
    DecoderForWork(works[next])==DGVideoDecodeMode::automatic)[Obtain(works[next]) requestWarm];
 ReleaseResources(ResourcePolicy.retainWindow(nearby));
 TraceResources();
}
void DGResetWorkPlayback(NSString *identifier) {
 if(!identifier.length)return;
 for(const auto resource:ResourcePolicy.forWork(String(identifier)))PlayerResources()[@(resource)].needsBeginning=YES;
 for(DGFeedCell *cell in MediaCells().allObjects)[cell resetPlaybackForWork:identifier];
}
BOOL DGAutomaticPiPAvailable(){return [NSUserDefaults.standardUserDefaults boolForKey:@"douglass.pip"]&&[AVPictureInPictureController isPictureInPictureSupported];}
void DGTrimPlayers(){
 DGSuspendPrerolls();
 for(DGFeedCell *cell in MediaCells().allObjects)[cell discardInactiveMedia];
 ReleaseResources(ResourcePolicy.trimIdle());
 TraceResources();
}
void DGClearPlayers(){
 DGSuspendPrerolls();
 ReleaseResources(ResourcePolicy.clear());
 TraceResources();
}
static constexpr NSTimeInterval DGHoldRecognitionDelay=.30;
static constexpr NSTimeInterval DGEdgeHoldRecognitionDelay=.18;
static NSString *TimeLabel(double value){if(!std::isfinite(value)||value<0)value=0;return [NSString stringWithFormat:@"%02ld:%02ld",(long)value/60,(long)value%60];}
static double DGBufferedAhead(AVPlayerItem *item,double position) {
 if(!std::isfinite(position))return 0;
 double ahead=0;
 for(NSValue *value in item.loadedTimeRanges){
  const CMTimeRange range=value.CMTimeRangeValue;
  const double start=CMTimeGetSeconds(range.start);
  const double end=CMTimeGetSeconds(CMTimeRangeGetEnd(range));
  if(std::isfinite(start)&&std::isfinite(end)&&start<=position+.05&&end>position)
   ahead=std::max(ahead,end-position);
 }
 return ahead;
}
@interface DGFeedCell()<UIScrollViewDelegate,UIGestureRecognizerDelegate,AVPictureInPictureControllerDelegate>
- (BOOL)openMoreFromCleanShortcut;
- (void)updateCleanShortcut;
- (douglass::PlayerObservation)playbackObservation;
- (void)finishHoldBoost:(NSString *)reason restoreRate:(BOOL)restoreRate;
- (void)applyHoldTier:(uint64_t)ticket requestedAt:(CFTimeInterval)requestedAt;
- (void)prepareBackgroundStill;
- (void)clearBackgroundStill;
@end
@implementation DGFeedCell {
 DGAmbient *_ambient;UIPanGestureRecognizer *_railShield,*_moreShield;NSCache *_frameCache;
 UIActivityIndicatorView *_loadingSpinner;UILabel *_elapsed,*_totalTime;UIButton *_expandCaption;BOOL _captionExpanded;BOOL _backgroundSoundState;UITapGestureRecognizer *_danmakuTap,*_commentCloseTap;NSString *_tappedDanmaku;
 DGPhotoNavigator *_photoNavigator;Work _work;DGImage *_cover,*_avatar,*_musicAvatar;UIImageView *_photoBrowse;UIScrollView *_photos;NSMutableArray<DGImage*> *_images;
 UIView *_shade,*_captionDim,*_danmakuViewport;DGDanmakuOverlay *_danmaku;CAGradientLayer *_gradient;UILabel *_author,*_following,*_caption,*_metadata,*_photoCount,*_likeCount,*_commentCount,*_collectCount,*_pause,*_message,*_speedText,*_previewTime;
 long _shownElapsed,_shownDuration;
 UIVisualEffectView *_speedBadge;
 UIImpactFeedbackGenerator *_boostFeedback;
 std::optional<uint64_t> _pendingBoostCheck;
 BOOL _playbackQualityPending;
 UIVisualEffectView *_rail,*_moreGlass,*_photoGlass,*_previewGlass;UIButton *_avatarButton,*_likeButton,*_commentButton,*_collectButton,*_fillButton,*_moreButton,*_musicButton;UIImageView *_previewImage;
 UIVisualEffect *_playbackControlsEffect;
 UILongPressGestureRecognizer *_cleanShortcutHold,*_edgeHold,*_actionHold;
 UIAccessibilityCustomAction *_openMoreAccessibilityAction;
 AVPlayer *_player,*_musicPlayer;AVPlayerLayer *_playerLayer;DGPrepared *_prepared;AVPlayerItem *_observedItem;AVAssetImageGenerator *_generator,*_frameExport;id _loopToken,_musicLoopToken,_clock,_stallToken,_accessToken,_failureToken;DGTimeline *_slider;
 DGVideoDecoder *_videoDecoder;
 BOOL _decoderFellBack;
 CGSize _decoderVideoSize;
 NSMutableArray<UIScrollView*> *_locked;BOOL _compact,_fill,_busy;NSInteger _photoIndex;NSUInteger _generation;NSArray<NSDictionary*> *_danmakuItems;
 AVPictureInPictureController *_pip;BOOL _cleanScreen;CGFloat _mediaHeight;BOOL _watchdogScheduled;NSUInteger _watchdogToken,_spinnerToken,_restartToken;BOOL _spinnerPending;
 douglass::PlayerCore _core;
 NSUInteger _galleryAudioWatch,_galleryAudioRequest;
 CFTimeInterval _clockTraceUntil,_clockTraceLast;
 douglass::DanmakuTimeline _danmakuTimeline;
 DGImageMotion *_galleryMotion,*_adjacentGalleryMotion;
 UIVisualEffectView *_galleryLiveGlass;
 UIButton *_galleryLive;
 NSInteger _motionPage,_galleryAutoMotionPage;
 DGHoldDiagnostics *_holdDiagnostics;
 CALayer *_backgroundStill;
 NSString *_pendingWorkID;
}
- (instancetype)initWithFrame:(CGRect)frame {
 if((self=[super initWithFrame:frame])){
 [MediaCells()addObject:self];
 self.contentView.overrideUserInterfaceStyle=UIUserInterfaceStyleDark;self.contentView.backgroundColor=UIColor.blackColor;_loadingSpinner=[[UIActivityIndicatorView alloc]initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];_loadingSpinner.color=UIColor.whiteColor;_loadingSpinner.hidesWhenStopped=YES;_ambient=[DGAmbient new];[self.contentView addSubview:_ambient];_frameCache=[NSCache new];_frameCache.countLimit=32;_frameCache.totalCostLimit=4*1024*1024;_images=[NSMutableArray array];_locked=[NSMutableArray array];
 _cover=[DGImage new];_cover.contentMode=UIViewContentModeScaleAspectFit;_cover.clipsToBounds=YES;[self.contentView addSubview:_cover];_playerLayer=[AVPlayerLayer playerLayerWithPlayer:nil];_playerLayer.videoGravity=AVLayerVideoGravityResizeAspect;_playerLayer.masksToBounds=YES;[self.contentView.layer addSublayer:_playerLayer];[_playerLayer addObserver:self forKeyPath:@"readyForDisplay" options:NSKeyValueObservingOptionNew context:NULL];
 _photos=[UIScrollView new];_photos.pagingEnabled=YES;_photos.scrollsToTop=NO;_photos.clipsToBounds=YES;_photos.directionalLockEnabled=YES;_photos.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentNever;_photos.alwaysBounceVertical=NO;_photos.showsHorizontalScrollIndicator=NO;_photos.delegate=self;[self.contentView addSubview:_photos];_photoBrowse=[UIImageView new];_photoBrowse.contentMode=UIViewContentModeScaleAspectFit;_photoBrowse.clipsToBounds=YES;_photoBrowse.hidden=YES;[self.contentView addSubview:_photoBrowse];_photoNavigator=[DGPhotoNavigator new];__weak DGFeedCell *photoCell=self;_photoNavigator.onThumbnailReady=^(UIImage *image){DGFeedCell *cell=photoCell;if(cell&&cell->_photoNavigator.browsing&&cell->_photoIndex>=0&&cell->_photoIndex<(NSInteger)cell->_images.count&&!cell->_images[cell->_photoIndex].image)cell->_photoBrowse.image=image;};_photoNavigator.onSelect=^(NSInteger index){DGFeedCell *self=photoCell;if(!self)return;[UIView performWithoutAnimation:^{[self->_photos.layer removeAnimationForKey:@"bounds"];[self->_photos setContentOffset:CGPointMake(index*self->_photos.bounds.size.width,0) animated:NO];[self loadPhotos];}];if(self->_photoNavigator.browsing)[self refreshPhotoBrowse];};_photoNavigator.onBrowsingChanged=^(BOOL browsing){DGFeedCell *self=photoCell;if(!self)return;if(browsing)[self refreshPhotoBrowse];self->_photoBrowse.hidden=!browsing;self->_photos.hidden=browsing||!self->_work.photo();if(!browsing)self->_photoBrowse.image=nil;[self setNeedsLayout];DGAnimate(.18,^{[self layoutIfNeeded];},nil);};[self.contentView addSubview:_photoNavigator];
 _danmaku=[DGDanmakuOverlay new];__weak DGDanmakuOverlay *contrastOverlay=_danmaku;__weak DGAmbient *contrastAmbient=_ambient;_danmaku.samplingChanged=^(BOOL enabled){[contrastAmbient adaptive:enabled];};_ambient.contrastReady=^(UIImage *white,UIImage *black){[contrastOverlay whiteMask:white blackMask:black];};_danmaku.clipsToBounds=YES;_danmakuTap=[[UITapGestureRecognizer alloc]initWithTarget:self action:@selector(copyDanmaku:)];_danmakuTap.delegate=self;[_danmaku addGestureRecognizer:_danmakuTap];_danmakuViewport=[UIView new];
 _danmakuViewport.clipsToBounds=YES;
 [_danmakuViewport addSubview:_danmaku];
 _captionDim=[UIView new];
 _captionDim.userInteractionEnabled=NO;
 _captionDim.backgroundColor=UIColor.blackColor;
 _captionDim.alpha=0;
 _captionDim.frame=self.contentView.bounds;
 _captionDim.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
 [self.contentView addSubview:_captionDim];
 [self.contentView addSubview:_danmakuViewport];_shade=[UIView new];_shade.userInteractionEnabled=NO;_gradient=[CAGradientLayer layer];_gradient.colors=@[(id)UIColor.clearColor.CGColor,(id)[UIColor colorWithWhite:0 alpha:.75].CGColor];[_shade.layer addSublayer:_gradient];[self.contentView addSubview:_shade];
 _author=Label(17,UIFontWeightSemibold);_author.userInteractionEnabled=NO;_following=Label(11,UIFontWeightMedium);_following.text=@"正在关注";_following.textColor=[UIColor colorWithWhite:1 alpha:.78];_following.hidden=YES;[self.contentView addSubview:_following];
 _caption=Label(14,UIFontWeightRegular);_caption.numberOfLines=3;_caption.userInteractionEnabled=YES;[_caption addGestureRecognizer:[[UILongPressGestureRecognizer alloc]initWithTarget:self action:@selector(copyCaption:)]];
 _expandCaption=[UIButton buttonWithType:UIButtonTypeSystem];_expandCaption.titleLabel.font=[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];_expandCaption.tintColor=UIColor.whiteColor;[_expandCaption setTitle:@"展开 ﹀" forState:UIControlStateNormal];[_expandCaption addTarget:self action:@selector(expandCaption) forControlEvents:UIControlEventTouchUpInside];[self.contentView addSubview:_expandCaption];_elapsed=Label(10,UIFontWeightRegular);_totalTime=Label(10,UIFontWeightRegular);_totalTime.textAlignment=NSTextAlignmentRight;[self.contentView addSubview:_elapsed];[self.contentView addSubview:_totalTime];_metadata=Label(11,UIFontWeightRegular);_metadata.textColor=[UIColor colorWithWhite:1 alpha:.64];for(UIView *v in @[_author,_caption,_metadata])[self.contentView addSubview:v];
 _musicButton=[UIButton buttonWithType:UIButtonTypeSystem];_musicButton.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeft;_musicButton.titleLabel.font=[UIFont systemFontOfSize:12 weight:UIFontWeightMedium];_musicButton.tintColor=[UIColor colorWithWhite:1 alpha:.78];_musicButton.titleLabel.lineBreakMode=NSLineBreakByTruncatingTail;[_musicButton addTarget:self action:@selector(music) forControlEvents:UIControlEventTouchUpInside];[self.contentView addSubview:_musicButton];
 _musicAvatar=[DGImage new];_musicAvatar.maximumPixelSize=128;_musicAvatar.placeholderImage=[UIImage systemImageNamed:@"opticaldisc"];_musicAvatar.tintColor=[UIColor colorWithWhite:1 alpha:.75];_musicAvatar.contentMode=UIViewContentModeScaleAspectFill;_musicAvatar.layer.cornerRadius=11;_musicAvatar.clipsToBounds=YES;_musicAvatar.userInteractionEnabled=YES;[_musicAvatar addGestureRecognizer:[[UITapGestureRecognizer alloc]initWithTarget:self action:@selector(music)]];[self.contentView addSubview:_musicAvatar];
 _rail=Glass(27);[self.contentView addSubview:_rail];_avatarButton=[UIButton buttonWithType:UIButtonTypeCustom];[_avatarButton addTarget:self action:@selector(profile) forControlEvents:UIControlEventTouchUpInside];_avatar=[DGImage new];_avatar.contentMode=UIViewContentModeScaleAspectFill;_avatar.layer.cornerRadius=20;_avatar.clipsToBounds=YES;[_avatarButton addSubview:_avatar];[_rail.contentView addSubview:_avatarButton];
 _likeButton=Symbol(@"heart",self,@selector(like));_commentButton=Symbol(@"text.bubble",self,@selector(comments));_collectButton=Symbol(@"star",self,@selector(collect));_fillButton=Symbol(@"headphones",self,@selector(fill));_likeButton.accessibilityLabel=@"点赞";_commentButton.accessibilityLabel=@"评论";_collectButton.accessibilityLabel=@"收藏";_fillButton.accessibilityLabel=@"后台音频播放";
 UIImageSymbolConfiguration *railSymbols=[UIImageSymbolConfiguration configurationWithPointSize:21 weight:UIImageSymbolWeightMedium];for(UIButton *button in @[_likeButton,_commentButton,_collectButton])[button setPreferredSymbolConfiguration:railSymbols forImageInState:UIControlStateNormal];_likeCount=Label(11,UIFontWeightMedium);_commentCount=Label(11,UIFontWeightMedium);_collectCount=Label(11,UIFontWeightMedium);for(UILabel *l in @[_likeCount,_commentCount,_collectCount])l.textAlignment=NSTextAlignmentCenter;for(UIView *v in @[_likeButton,_likeCount,_commentButton,_commentCount,_collectButton,_collectCount,_fillButton])[_rail.contentView addSubview:v];
 _moreGlass=Glass(25);_moreButton=Symbol(@"ellipsis",self,@selector(more));_moreButton.accessibilityLabel=@"更多选项";[_moreGlass.contentView addSubview:_moreButton];[self.contentView addSubview:_moreGlass];_photoGlass=Glass(16);_photoCount=Label(11,UIFontWeightMedium);_photoCount.textAlignment=NSTextAlignmentCenter;[_photoGlass.contentView addSubview:_photoCount];[self.contentView addSubview:_photoGlass];
 _cleanShortcutHold=[[UILongPressGestureRecognizer alloc]initWithTarget:self action:@selector(holdCleanShortcut:)];
 _cleanShortcutHold.enabled=NO;
 _cleanShortcutHold.delegate=self;
 [_moreGlass addGestureRecognizer:_cleanShortcutHold];
 __weak DGFeedCell *shortcutCell=self;
 _openMoreAccessibilityAction=[[UIAccessibilityCustomAction alloc]initWithName:@"更多设置" actionHandler:^BOOL(UIAccessibilityCustomAction *action){
  return [shortcutCell openMoreFromCleanShortcut];
 }];
 _pause=Label(52,UIFontWeightLight);_pause.text=@"▶";_pause.textAlignment=NSTextAlignmentCenter;_pause.hidden=YES;_pause.layer.shadowColor=UIColor.blackColor.CGColor;_pause.layer.shadowOpacity=.35;_pause.layer.shadowRadius=7;[self.contentView addSubview:_pause];_message=Label(13,UIFontWeightRegular);_message.textAlignment=NSTextAlignmentCenter;_message.numberOfLines=2;[self.contentView addSubview:_message];
 _slider=[DGTimeline new];_slider.minimumValue=0;_slider.maximumValue=1;_slider.tintColor=[UIColor colorWithRed:.76 green:.96 blue:.96 alpha:1];_slider.maximumTrackTintColor=[UIColor colorWithWhite:1 alpha:.18];_slider.tintColor=UIColor.whiteColor;__weak DGFeedCell *timelineCell=self;((DGTimeline *)_slider).trackingBegan=^{[timelineCell seekStart];};((DGTimeline *)_slider).trackingChanged=^{[timelineCell seekChange];};((DGTimeline *)_slider).trackingEnded=^(BOOL cancelled){if(cancelled)[timelineCell seekCancel];else[timelineCell seekEnd];};[self.contentView addSubview:_slider];
 _previewGlass=Glass(14);_previewGlass.hidden=YES;_previewGlass.userInteractionEnabled=NO;_previewImage=[UIImageView new];_previewImage.contentMode=UIViewContentModeScaleAspectFit;_previewTime=Label(11,UIFontWeightMedium);_previewTime.textAlignment=NSTextAlignmentCenter;[_previewGlass.contentView addSubview:_previewImage];[_previewGlass.contentView addSubview:_previewTime];[self.contentView addSubview:_previewGlass];_speedBadge=Glass(19);_speedBadge.overrideUserInterfaceStyle=UIUserInterfaceStyleDark;_speedBadge.hidden=YES;_speedBadge.userInteractionEnabled=NO;
 _speedText=Label(13,UIFontWeightSemibold);_speedText.textAlignment=NSTextAlignmentCenter;_speedText.textColor=UIColor.whiteColor;
 [_speedBadge.contentView addSubview:_speedText];[self.contentView addSubview:_speedBadge];
 _boostFeedback=[[UIImpactFeedbackGenerator alloc]initWithStyle:UIImpactFeedbackStyleMedium];
  _motionPage=_galleryAutoMotionPage=NSNotFound;
  _galleryMotion=[DGImageMotion new];
  _adjacentGalleryMotion=[DGImageMotion new];
  _galleryMotion.source=_adjacentGalleryMotion.source=@"gallery";
  _galleryLiveGlass=Glass(15);_galleryLiveGlass.hidden=YES;
  _galleryLive=[UIButton buttonWithType:UIButtonTypeSystem];
  [_galleryLive setTitle:@"实况" forState:UIControlStateNormal];
  [_galleryLive setImage:[UIImage systemImageNamed:@"livephoto"] forState:UIControlStateNormal];
  _galleryLive.accessibilityLabel=@"重播当前图片实况";
  _galleryLive.tintColor=UIColor.whiteColor;
  _galleryLive.titleLabel.font=[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
  [_galleryLive addTarget:self action:@selector(playGalleryMotion) forControlEvents:UIControlEventTouchUpInside];
  [_galleryLiveGlass.contentView addSubview:_galleryLive];
  [self.contentView addSubview:_galleryLiveGlass];
  _slider.displayPosition=^double(double seconds){
   DGFeedCell *cell=timelineCell;
   return cell?cell->_core.continuity.displayPosition(seconds,CACurrentMediaTime()):seconds;
  };
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(preparedVideoWarmed) name:@"DGPreparedVideoWarmed" object:nil];
 _commentCloseTap=[[UITapGestureRecognizer alloc]initWithTarget:self action:@selector(closeCommentsFromVideo)];_commentCloseTap.delegate=self;_commentCloseTap.delaysTouchesBegan=NO;_commentCloseTap.delaysTouchesEnded=NO;[self.contentView addGestureRecognizer:_commentCloseTap];
 UITapGestureRecognizer *single=[[UITapGestureRecognizer alloc]initWithTarget:self action:@selector(toggle)];single.delegate=self;single.cancelsTouchesInView=NO;[self.contentView addSubview:_loadingSpinner];UITapGestureRecognizer *doubleTap=[[UITapGestureRecognizer alloc]initWithTarget:self action:@selector(doubleLike:)];doubleTap.numberOfTapsRequired=2;doubleTap.delegate=self;[single requireGestureRecognizerToFail:doubleTap];[self.contentView addGestureRecognizer:single];[self.contentView addGestureRecognizer:doubleTap];_edgeHold=[[UILongPressGestureRecognizer alloc]initWithTarget:self action:@selector(hold:)];
 _edgeHold.minimumPressDuration=DGEdgeHoldRecognitionDelay;
 _edgeHold.allowableMovement=22;
 _edgeHold.delegate=self;
 [self.contentView addGestureRecognizer:_edgeHold];
 _actionHold=[[UILongPressGestureRecognizer alloc]initWithTarget:self action:@selector(hold:)];
 _actionHold.minimumPressDuration=DGHoldRecognitionDelay;
 _actionHold.allowableMovement=22;
 _actionHold.delegate=self;
 [self.contentView addGestureRecognizer:_actionHold];
 [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(settingsChanged) name:@"DouGlassSettingsChanged" object:nil];[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(startPiP) name:@"DGPiPStart" object:nil];[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(emojiReady) name:@"DGEmojiAssetsReady" object:nil];[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(interactionChanged:) name:@"DouGlassWorkStateChanged" object:nil];
 }return self;
}
- (void)layoutSubviews {
 [super layoutSubviews];CGRect b=self.contentView.bounds;if(_mediaHeight>0)b.size.height=_mediaHeight;CGFloat w=b.size.width,h=b.size.height,bottom=_compact?4:MAX(self.safeAreaInsets.bottom,14),top=MAX(self.safeAreaInsets.top,18)+65;
 [CATransaction begin];[CATransaction setDisableActions:YES];CGRect media=b;if(_compact){media.origin.y=MAX(self.safeAreaInsets.top,18)+45;media.size.height=MAX(80,b.size.height-media.origin.y-6);}_playerLayer.frame=media;_backgroundStill.frame=media;[self applyVideoGravity];[CATransaction commit];_loadingSpinner.center=CGPointMake(CGRectGetMidX(media),CGRectGetMidY(media));_ambient.frame=b;_cover.frame=media;_photoBrowse.frame=media;_photos.frame=media;_photos.contentSize=CGSizeMake(w*_images.count,_photos.bounds.size.height);for(NSUInteger i=0;i<_images.count;++i)_images[i].frame=CGRectMake(i*w,0,w,_photos.bounds.size.height);if(_work.photo()&&w>0&&!_photoNavigator.browsing&&!_photos.tracking&&!_photos.dragging&&!_photos.decelerating&&fabs(_photos.contentOffset.x-_photoIndex*w)>.5)_photos.contentOffset=CGPointMake(_photoIndex*w,0);
 _captionDim.alpha=_captionExpanded&&!_compact&&!_cleanScreen&&!_photoNavigator.browsing?.21:0;_shade.frame=CGRectMake(0,MAX(0,h-260),w,260);_gradient.frame=_shade.bounds;CGFloat tw=MAX(80,MIN(w-103,680));CGFloat line=_caption.font.lineHeight;BOOL hasCaption=douglass::hasVisibleCaption(_work.caption);CGFloat full=hasCaption?ceil([Text(_work.caption)boundingRectWithSize:CGSizeMake(tw,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName:_caption.font} context:nil].size.height):0;BOOL expandable=full>line*3+1;CGFloat ch=_captionExpanded?full:MIN(full,line*3);_caption.numberOfLines=_captionExpanded?0:3;CGFloat expansion=expandable?22:0;_expandCaption.hidden=!expandable||_compact||_cleanScreen;[_expandCaption setTitle:_captionExpanded?@"收起 ︿":@"展开 ﹀" forState:UIControlStateNormal];
 _musicAvatar.frame=CGRectMake(20,h-bottom-56,22,22);_musicButton.frame=CGRectMake(49,h-bottom-60,tw-29,30);_metadata.frame=CGRectMake(20,CGRectGetMinY(_musicAvatar.frame)-23,tw,18);_expandCaption.frame=CGRectMake(20,CGRectGetMinY(_metadata.frame)-expansion-4,64,expansion);_caption.frame=CGRectMake(20,CGRectGetMinY(_metadata.frame)-ch-expansion-7,tw,ch);_author.frame=CGRectMake(20,hasCaption?CGRectGetMinY(_caption.frame)-30:CGRectGetMinY(_metadata.frame)-33,tw,26);_following.frame=CGRectMake(20,MAX(0,CGRectGetMinY(_author.frame)-21),tw,17);_following.hidden=_compact||_cleanScreen||!douglass::isFollowing(_work.followStatus);
 CGFloat textTop=_following.hidden?CGRectGetMinY(_author.frame):CGRectGetMinY(_following.frame);
 _galleryLiveGlass.frame=CGRectMake(18,MAX(top+6,textTop-76),84,34);
 _galleryLive.frame=_galleryLiveGlass.bounds;
 const CGFloat fullHeight=self.contentView.bounds.size.height;
 CGFloat font=[NSUserDefaults.standardUserDefaults doubleForKey:@"douglass.danmaku.size"];
 if(font<12||font>28)font=14;
 const CGFloat laneHeight=font+12;
 CGFloat limit=MIN(CGRectGetMinY(_author.frame)+fullHeight-h-18,fullHeight*.36);
 const CGSize videoSize=[self videoPresentationSize];
 if(videoSize.width>videoSize.height&&videoSize.height>0){
  const CGFloat regularVideoTop=(fullHeight-w*videoSize.height/videoSize.width)/2;
  limit=MIN(limit,regularVideoTop-12);
 }
 const CGFloat available=MAX(laneHeight,limit-top);
 NSInteger scope=MIN(2,MAX(0,[NSUserDefaults.standardUserDefaults integerForKey:@"douglass.danmaku.range"]));
 const CGFloat range=scope==0?MIN(available,3*laneHeight):scope==1?MIN(available,MAX(3*laneHeight,available*.68)):available;
 _danmakuViewport.bounds=CGRectMake(0,0,w,range);
 _danmaku.frame=_danmakuViewport.bounds;
 CGFloat scale=1,x=w/2,y=top;
 if(_compact&&w>0){
  const auto displayed=douglass::fittedMedia(videoSize.width,videoSize.height,{media.origin.x,media.origin.y,media.size.width,media.size.height},false);
  const CGRect anchor=displayed.width>0&&displayed.height>0?CGRectMake(displayed.x,displayed.y,displayed.width,displayed.height):media;
  scale=std::clamp(MIN(anchor.size.width/w,anchor.size.height/range),.01,1.);
  x=CGRectGetMidX(anchor);
  y=CGRectGetMinY(anchor);
 }
 _danmakuViewport.center=CGPointMake(x,y+range*scale/2);
 _danmakuViewport.transform=CGAffineTransformMakeScale(scale,scale);
 [_ambient contrastInRect:_danmakuViewport.frame playerLayer:_playerLayer];
 _rail.frame=CGRectMake(w-73,MAX(top+42,h-bottom-436),53,310);_avatarButton.frame=CGRectMake(4,8,45,45);_avatar.frame=CGRectMake(2.5,2.5,40,40);NSArray<UIButton*> *buttons=@[_likeButton,_commentButton,_collectButton];NSArray<UILabel*> *counts=@[_likeCount,_commentCount,_collectCount];for(NSUInteger i=0;i<3;++i){buttons[i].frame=CGRectMake(1,59+i*65,51,40);counts[i].frame=CGRectMake(0,98+i*65,53,17);}_fillButton.frame=CGRectMake(1,257,51,45);_moreGlass.frame=CGRectMake(w-73,CGRectGetMaxY(_rail.frame)+12,53,49);_moreButton.frame=_moreGlass.bounds;
 _photoGlass.frame=CGRectMake(w-110,top+5,90,30);_photoCount.frame=_photoGlass.bounds;_pause.frame=CGRectMake((w-80)/2,(h-80)/2,80,80);_message.frame=CGRectMake(25,h/2+48,w-50,50);_slider.frame=CGRectMake(20,h-bottom-27,w-40,24);_elapsed.frame=CGRectMake(20,CGRectGetMaxY(_slider.frame),75,13);_totalTime.frame=CGRectMake(w-95,CGRectGetMaxY(_slider.frame),75,13);_elapsed.hidden=_cleanScreen||_compact||_work.photo();_totalTime.hidden=_cleanScreen||_compact||_work.photo();
 CGSize source=[self videoPresentationSize];if(source.width<1||source.height<1)source=CGSizeMake(9,16);CGFloat ratio=source.width/source.height;CGFloat imageW=MIN(272,w-48),imageH=imageW/ratio,maxH=MIN(330,MAX(100,h*.44));if(imageH>maxH){imageH=maxH;imageW=imageH*ratio;}CGFloat pw=imageW+12,ph=imageH+40;CGFloat px=MAX(12,MIN(w-pw-12,20+_slider.value*(w-40)-pw/2));_previewGlass.frame=CGRectMake(px,MAX(0,CGRectGetMinY(_slider.frame)-ph-12),pw,ph);_previewImage.frame=CGRectMake(6,6,imageW,imageH);_previewTime.frame=CGRectMake(6,imageH+12,imageW,22);_speedBadge.frame=CGRectMake((w-184)/2,top+8,184,38);_speedText.frame=_speedBadge.bounds;
 for(UIView *v in @[_author,_caption,_metadata,_musicAvatar,_musicButton,_rail,_shade])v.hidden=_compact||_cleanScreen;
 _moreGlass.hidden=_compact||(_cleanScreen&&!_cleanShortcutHold.enabled);
 _caption.hidden=!hasCaption||_compact||_cleanScreen;_photoGlass.hidden=_cleanScreen||!_work.photo();_slider.hidden=_cleanScreen||_compact||_work.photo();_photoNavigator.hidden=_cleanScreen||_compact||!_work.photo();_photoNavigator.frame=CGRectMake(24,MAX(top+16,CGRectGetMinY(_author.frame)-40),MAX(80,w-48),30);CGFloat browsingAlpha=_photoNavigator.browsing?0:1;for(UIView *chrome in @[_author,_following,_caption,_metadata,_musicAvatar,_musicButton,_rail,_moreGlass,_expandCaption,_photoGlass,_pause,_danmaku])chrome.alpha=browsingAlpha;[self.contentView bringSubviewToFront:_photoNavigator];if(_compact)_previewGlass.hidden=YES;if(_work.photo())[self loadPhotos];
}
- (void)mediaHeight:(CGFloat)value {
 [self mediaHeight:value animationDuration:.30];
}
- (void)mediaHeight:(CGFloat)value animationDuration:(NSTimeInterval)duration {
 [self mediaHeight:value animationDuration:duration alongsidePanel:NO];
}
- (void)mediaHeight:(CGFloat)value animationDuration:(NSTimeInterval)duration alongsidePanel:(BOOL)alongsidePanel {
 if(fabs(_mediaHeight-value)<.1)return;
 CALayer *displayLayer=_playerLayer;
 CALayer *visible=displayLayer.presentationLayer?:displayLayer;
 const CGRect previous=visible.frame;
 _mediaHeight=value;
 [self setNeedsLayout];
 if(alongsidePanel)[self layoutIfNeeded];
 else DGAnimate(duration,^{[self layoutIfNeeded];},nil);
 const CGRect target=displayLayer.frame;
 CABasicAnimation *position=[CABasicAnimation animationWithKeyPath:@"position"];
 position.fromValue=[NSValue valueWithCGPoint:CGPointMake(CGRectGetMidX(previous),CGRectGetMidY(previous))];
 position.toValue=[NSValue valueWithCGPoint:displayLayer.position];
 position.duration=DGDuration(duration);
 position.timingFunction=DGTiming();
 CABasicAnimation *bounds=[CABasicAnimation animationWithKeyPath:@"bounds"];
 bounds.fromValue=[NSValue valueWithCGRect:CGRectMake(0,0,previous.size.width,previous.size.height)];
 bounds.toValue=[NSValue valueWithCGRect:CGRectMake(0,0,target.size.width,target.size.height)];
 bounds.duration=position.duration;
 bounds.timingFunction=position.timingFunction;
 [displayLayer addAnimation:position forKey:@"comment-position"];
 [displayLayer addAnimation:bounds forKey:@"comment-bounds"];
}
- (void)interactiveMediaHeight:(CGFloat)value{
 CALayer *displayLayer=_playerLayer;
 [displayLayer removeAnimationForKey:@"comment-position"];[displayLayer removeAnimationForKey:@"comment-bounds"];
 _mediaHeight=value;
 [UIView performWithoutAnimation:^{[self setNeedsLayout];[self layoutIfNeeded];}];
}

- (void)enterBackgroundKeepingPlayback:(BOOL)keep audioOnly:(BOOL)audioOnly {
 if(!_core.background())return;
 if(!_backgroundStill.contents)[self prepareBackgroundStill];
 [self finishHoldBoost:@"background" restoreRate:keep];
 [self stopGalleryMotion];
 if([_holdDiagnostics active])[_holdDiagnostics event:@"background" detail:[NSString stringWithFormat:@"keep=%d audio_only=%d",keep,audioOnly]];
 [_holdDiagnostics finish:@"background"];
 [_videoDecoder active:NO];
 DGUpdateGalleryWake();[self syncDanmakuPlayback];[_slider stopFollowing];
 [self stopWatchdog];[_ambient active:NO];[_ambient item:nil imageView:nil];
 if(!keep)[self active:NO];
 [self releaseUnusedResources];
 if(keep&&audioOnly&&_player){
  // The background playback policy owns suspension of video output. Keeping
  // this binding avoids rebuilding the output when the application returns.
  DGDiagnostic(@"playback.background_audio",[NSString stringWithFormat:@"source=current_player layer_bound=%d still=%d",
      _playerLayer.player==_player,_backgroundStill.contents!=nil]);
 }
}
- (void)prepareBackgroundStill {
 if(!_core.state().active||!self.window||_work.photo())return;
 UIImage *still=nil;
 CVPixelBufferRef buffer=[self videoReadyForDisplay]?DGCopyVideoFrame(_observedItem,CACurrentMediaTime(),nullptr):nullptr;
 if(buffer){
  CIImage *frame=[CIImage imageWithCVPixelBuffer:buffer];
  CVPixelBufferRelease(buffer);
  const CGSize source=[self videoPresentationSize],bitmap=frame.extent.size;
  // If the decoded buffer differs from the display orientation, use the cover.
  if(source.width>0&&source.height>0&&bitmap.width>0&&bitmap.height>0&&
     (source.width>source.height)==(bitmap.width>bitmap.height)){
   static CIContext *context;static dispatch_once_t once;
   dispatch_once(&once,^{context=[CIContext contextWithOptions:@{kCIContextCacheIntermediates:@NO}];});
   const CGFloat scale=MIN(1.,480./MAX(bitmap.width,bitmap.height));
   CIImage *small=[frame imageByApplyingTransform:CGAffineTransformMakeScale(scale,scale)];
   CGImageRef image=[context createCGImage:small fromRect:CGRectIntegral(small.extent)];
   if(image){still=[UIImage imageWithCGImage:image];CGImageRelease(image);}
  }
 }
 if(!still)still=_cover.image;
 if(!still.CGImage){_cover.hidden=NO;return;}
 if(!_backgroundStill){
  _backgroundStill=[CALayer layer];
  _backgroundStill.masksToBounds=YES;
  [self.contentView.layer insertSublayer:_backgroundStill above:_playerLayer];
 }
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 _backgroundStill.frame=_playerLayer.frame;
 _backgroundStill.contentsGravity=[_playerLayer.videoGravity isEqualToString:AVLayerVideoGravityResizeAspectFill]?kCAGravityResizeAspectFill:kCAGravityResizeAspect;
 _backgroundStill.contents=(__bridge id)still.CGImage;
 [CATransaction commit];
}
- (void)clearBackgroundStill {
 if(!_backgroundStill.contents)return;
 [CATransaction begin];[CATransaction setDisableActions:YES];
 _backgroundStill.contents=nil;
 [CATransaction commit];
}
- (void)suspendForegroundWork {
 [self finishHoldBoost:@"app_inactive" restoreRate:YES];
 [self prepareBackgroundStill];
 [self stopGalleryMotion];
 ++_galleryAudioWatch;
 [_videoDecoder active:NO];
 _core.suspend();DGUpdateGalleryWake();[_photoNavigator cancelBrowsing];[_slider stopFollowing];[self stopWatchdog];[self cancelLoadingIndicator];[_ambient active:NO];
 [self syncDanmakuPlayback];
}
- (void)leaveBackground {
 const BOOL wasInactive=_core.state().appInactive;
 BOOL rebound=_core.foreground(CACurrentMediaTime());DGUpdateGalleryWake();
 if(!wasInactive&&!rebound)return;
 if(rebound&&_player)_core.remember(CMTimeGetSeconds(_player.currentTime));
 [self displayFirstFrame];
}
- (void)discardInactiveMedia {if(!_core.state().active){[self stopGalleryMotion];[self releaseUnusedResources];}}
- (void)releaseUnusedResources {
 if(_core.state().dragging){_core.drag(NO);_core.seek(NO);[self playCurrentVideo];}
 _core.preview.cancel();_core.preview.released();[_generator cancelAllCGImageGeneration];_generator=nil;_previewImage.image=nil;_previewGlass.hidden=YES;[_frameCache removeAllObjects];_core.preview.clear();
 for(NSUInteger i=0;i<_images.count;i++)if(!_core.state().active||labs((long)i-_photoIndex)>(_core.state().backgroundMode?0:1))[_images[i] remote:@""];
 if(!_core.state().active){_photoBrowse.hidden=YES;_photoBrowse.image=nil;}
 if(!_core.state().active&&(_player||_musicPlayer)){_core.remember([self currentPlaybackPosition]);[self detach];}
}
- (void)configurePiP {
 const BOOL audioOnly=DGBackgroundAudioEnabled();
 DGConfigureVideoAudioSession();
 if(_player){
  const auto policy=audioOnly?AVPlayerAudiovisualBackgroundPlaybackPolicyContinuesIfPossible:AVPlayerAudiovisualBackgroundPlaybackPolicyAutomatic;
  if(_player.audiovisualBackgroundPlaybackPolicy!=policy)_player.audiovisualBackgroundPlaybackPolicy=policy;
 }
 const BOOL nativeVideo=!_prepared||_prepared.decoderMode==DGVideoDecodeMode::automatic||_decoderFellBack;
 const BOOL enabled=DGAutomaticPiPAvailable()&&!_work.photo()&&nativeVideo;
 if(enabled&&_player&&!_pip){
  _pip=[[AVPictureInPictureController alloc]initWithPlayerLayer:_playerLayer];
  _pip.delegate=self;
 }
 _pip.canStartPictureInPictureAutomaticallyFromInline=!audioOnly;
 if(!enabled&&_pip){[_pip stopPictureInPicture];_pip.delegate=nil;_pip=nil;}
}
- (void)startPiP{if(!_core.state().active||_work.photo())return;[self configurePiP];if(_pip.pictureInPicturePossible)[_pip startPictureInPicture];else if(self.presenter)DGToast(self.presenter,@"当前视频尚不能进入画中画，请稍后再试");}
- (void)pictureInPictureControllerWillStartPictureInPicture:(AVPictureInPictureController *)controller{if(controller==_pip)DGRefreshPiPPreferVideo(YES);}
- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)controller{if(controller==_pip)DGRefreshPiPPreferVideo(NO);}
- (void)pictureInPictureController:(AVPictureInPictureController *)controller failedToStartPictureInPictureWithError:(NSError *)error{if(controller==_pip)DGRefreshPiPPreferVideo(NO);}
- (void)pictureInPictureController:(AVPictureInPictureController *)controller restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:(void (^)(BOOL))completion{completion(self.window!=nil);[NSNotificationCenter.defaultCenter postNotificationName:@"DGResumePlayback" object:nil];}
- (void)cleanScreen:(BOOL)clean {
 if(_cleanScreen==clean)return;
 _cleanScreen=clean;
 [self updateCleanShortcut];
 if(clean)[self finishHoldBoost:@"clean_screen" restoreRate:YES];
 id saved=[NSUserDefaults.standardUserDefaults objectForKey:@"douglass.danmaku"];
 _danmaku.hidden=clean||(saved&&![saved boolValue]);
 if(clean){[_photoNavigator cancelBrowsing];[_danmaku.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];_previewGlass.hidden=YES;_speedBadge.hidden=YES;}
 [self setNeedsLayout];[self layoutIfNeeded];
}
- (void)applyVideoGravity{
 CGSize size=[self videoPresentationSize],viewport=_playerLayer.bounds.size;
 NSNumber *saved=[NSUserDefaults.standardUserDefaults objectForKey:@"douglass.fillThreshold"];
 double threshold=douglass::fillCoverageThreshold(saved?saved.doubleValue:72.);
 BOOL fill=douglass::fillsPortrait(_fill,_compact,_work.photo(),size.width,size.height,viewport.width,viewport.height,threshold);
 NSString *gravity=fill?AVLayerVideoGravityResizeAspectFill:AVLayerVideoGravityResizeAspect;if(![_playerLayer.videoGravity isEqualToString:gravity])_playerLayer.videoGravity=gravity;
 [_videoDecoder layoutInBounds:_playerLayer.bounds gravity:gravity];
 _cover.contentMode=fill?UIViewContentModeScaleAspectFill:UIViewContentModeScaleAspectFit;
}
- (void)compact:(BOOL)value {if(_compact==value)return;_compact=value;[self applyVideoGravity];[self setNeedsLayout];}
- (CGFloat)notificationTopInView:(UIView *)view {
 if(!_core.state().active||!self.window||!view)return 0;
 double font=[NSUserDefaults.standardUserDefaults doubleForKey:@"douglass.danmaku.size"];if(font<12||font>28)font=14;
 NSInteger lanes=MAX(1,(NSInteger)(_danmaku.bounds.size.height/(font+12)));
 CGRect area=CGRectMake(0,0,_danmaku.bounds.size.width,MIN(_danmaku.bounds.size.height,lanes*(font+12)));
 return CGRectGetMaxY([_danmaku convertRect:area toView:view])+12;
}
- (void)detach {
 [self stopGalleryMotion];
 _galleryAutoMotionPage=NSNotFound;
 _galleryLiveGlass.hidden=YES;
 [self finishHoldBoost:@"player_detached" restoreRate:NO];
 [_holdDiagnostics finish:@"player_detached"];
 _holdDiagnostics=nil;
 [self stopVideoDecoder];
 _decoderFellBack=NO;
 _core.detach();
 _shownElapsed=_shownDuration=-1;
 _clockTraceUntil=_clockTraceLast=0;
 ++_galleryAudioWatch;++_galleryAudioRequest;
 DGUpdateGalleryWake();
 [_frameExport cancelAllCGImageGeneration];_frameExport=nil;
 [_danmaku adaptive:[NSUserDefaults.standardUserDefaults boolForKey:@"douglass.danmaku.adaptive"] playing:NO];
 if(_core.state().seeking)[_observedItem cancelPendingSeeks];
 _core.seek(NO);++_restartToken;_slider.userInteractionEnabled=YES;[_slider stopFollowing];[self cancelLoadingIndicator];

 [self stopWatchdog];BOOL wasPiP=_pip.pictureInPictureActive;[_pip stopPictureInPicture];_pip.delegate=nil;_pip=nil;if(wasPiP)DGRefreshPiPPreferVideo(NO);[_ambient active:NO];[_ambient item:nil imageView:nil];_core.preview.released();
 _core.preview.cancel();[_generator cancelAllCGImageGeneration];_generator=nil;if(_observedItem){[_observedItem removeObserver:self forKeyPath:@"status"];_observedItem=nil;}if(_clock&&_player){[_player removeTimeObserver:_clock];_clock=nil;}if(_loopToken){[NSNotificationCenter.defaultCenter removeObserver:_loopToken];_loopToken=nil;}
 if(_stallToken){[NSNotificationCenter.defaultCenter removeObserver:_stallToken];_stallToken=nil;}
 if(_accessToken){[NSNotificationCenter.defaultCenter removeObserver:_accessToken];_accessToken=nil;}
 if(_failureToken){[NSNotificationCenter.defaultCenter removeObserver:_failureToken];_failureToken=nil;}if(_musicLoopToken){[NSNotificationCenter.defaultCenter removeObserver:_musicLoopToken];_musicLoopToken=nil;}if(_prepared){[_prepared releaseLease];_prepared=nil;}else[_player pause];[_musicPlayer pause];_musicPlayer=nil;_player=nil;_playerLayer.player=nil;
}
- (void)prepareForReuse {
 [self clearBackgroundStill];
 _playbackQualityPending=NO;
 _captionExpanded=NO;
 _captionDim.alpha=0;
 _pendingWorkID=nil;
 [super prepareForReuse];[_photoNavigator images:@[]];_core.activate(NO);_core.foreground(CACurrentMediaTime());++_generation;
 [self unlock];[self detach];[self releaseUnusedResources];
 for(DGImage *image in _images){[image remote:@""];image.imageReady=nil;[image removeFromSuperview];}
 [_images removeAllObjects];[_cover remote:@""];[_avatar remote:@""];[_musicAvatar remote:@""];
 _photoBrowse.image=nil;_work=Work{};_danmakuItems=@[];_danmakuTimeline.reset();
 self.commentsAction=nil;self.profileAction=nil;self.musicAction=nil;self.moreAction=nil;self.actionMenuAction=nil;self.dismissCommentsAction=nil;self.advanceAction=nil;self.viewedAction=nil;self.checkpointAction=nil;
 self.cleanScreenAction=nil;
 self.recommendationWatchAction=nil;
 [_danmaku.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
}
- (NSString *)workIdentifier{return _pendingWorkID?:Text(_work.id);}
- (void)displayPendingRecord:(NSDictionary *)record{
 NSString *identifier=Text(String(record[@"id"]));if([_pendingWorkID isEqual:identifier])return;
 Work placeholder=ReadWork(record);placeholder.id.clear();placeholder.play.clear();placeholder.alternate.clear();placeholder.images.clear();placeholder.imageMotions.clear();placeholder.photoSource=placeholder.videoSource=false;placeholder.materialized=true;
 BOOL active=_core.state().active;[self active:NO];[self display:placeholder];_pendingWorkID=identifier;_cover.hidden=NO;[_cover remote:Text(placeholder.cover)];_photos.hidden=YES;
 self.commentsAction=nil;self.profileAction=nil;self.musicAction=nil;self.moreAction=nil;self.actionMenuAction=nil;self.viewedAction=nil;self.advanceAction=nil;self.checkpointAction=nil;
 self.cleanScreenAction=nil;
 self.recommendationWatchAction=nil;
 [self active:active];[_loadingSpinner startAnimating];
}
- (void)applyPlaybackQuality {
 _playbackQualityPending=YES;
 [self applyPendingPlaybackQuality];
}
- (void)applyPendingPlaybackQuality {
 const auto &state=_core.state();
 if(!_playbackQualityPending||state.pagingMotion||state.dragging||state.seeking||
    state.backgroundMode||state.appInactive||_pip.pictureInPictureActive)return;
 _playbackQualityPending=NO;
 if(!_player||_work.photo()||_work.isLive||_work.play.empty())return;
 AVURLAsset *asset=(AVURLAsset *)_observedItem.asset;
 if(_prepared.decoderMode==DecoderForWork(_work)&&[asset isKindOfClass:AVURLAsset.class]&&
    [asset.URL isEqual:[NSURL URLWithString:PlayerURL(_work)]])return;

 const double position=_core.start.hasPosition()?_core.start.targetPosition():[self currentPlaybackPosition];
 DGPrepared *prepared=Obtain(_work,true);
 if(!prepared)return;
 prepared.needsBeginning=position<=.1&&
     (prepared.needsBeginning||CMTimeGetSeconds(prepared.player.currentTime)>.1);
 _core.remember(position);
 _core.resetRecovery();
 [_frameCache removeAllObjects];
 _core.preview.clear();
 [self attach:prepared position:position];
 if(state.active&&!state.paused)[self showLoadingIndicatorIfNeeded];
}
- (void)display:(const Work&)work {
 const BOOL pendingPaused=[_pendingWorkID isEqualToString:Text(work.id)]&&_core.state().paused;_pendingWorkID=nil;
 if(work.id!=_work.id)_playbackQualityPending=NO;
 if(!_work.id.empty()&&work.id==_work.id&&(work.photo()!=_work.photo()||work.images!=_work.images))_work.id.clear();
 if(!_work.id.empty()&&work.id==_work.id){BOOL sourceChanged=work.play!=_work.play;double position=[self currentPlaybackPosition];_work=work;[_avatar remote:Text(work.avatar)];[_musicAvatar remote:Text(work.musicCover)];if(sourceChanged&&!work.photo()&&_player&&!_core.state().pagingMotion&&_core.start.mayReplaceSource(_observedItem.status==AVPlayerItemStatusFailed,_core.state().watchdogExhausted,_core.state().receivedFirstFrame,position)){_core.resetRecovery();[_frameCache removeAllObjects];_core.preview.clear();[self attach:Obtain(work,true) position:position];if(_core.state().active)[self active:YES];}[self labels];if(work.photo())[self loadPhotos];return;}++_generation;[self unlock];[self clearBackgroundStill];[self detach];_work=work;_core.resetWork(CACurrentMediaTime());_core.pause(pendingPaused,CACurrentMediaTime());DGDiagnostic(@"playback.core",@"event=bind owner=cpp");_photoIndex=0;_busy=NO;_captionExpanded=NO;_captionDim.alpha=0;_core.preview.released();[_frameCache removeAllObjects];_core.preview.clear();_pause.hidden=YES;_previewGlass.hidden=YES;_speedBadge.hidden=YES;_message.text=@"";_slider.value=0;_core.progressValue(-1);_core.touchProgress(CACurrentMediaTime());_danmakuItems=@[];_danmakuTimeline.reset();[_danmaku.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];for(DGImage *i in _images)[i removeFromSuperview];[_images removeAllObjects];_cover.hidden=work.photo();[_cover remote:work.photo()?@"":Text(work.cover)];[_avatar remote:Text(work.avatar)];[_musicAvatar remote:Text(work.musicCover)];NSMutableArray *photoURLs=[NSMutableArray array];for(const auto &url:work.images)[photoURLs addObject:Text(url)];[_photoNavigator images:photoURLs];_photos.contentOffset=CGPointZero;_photos.hidden=!work.photo();_photoGlass.hidden=!work.photo();[self settingsChanged];[self labels];
 if(work.photo()){__weak DGFeedCell *weak=self;NSUInteger generation=_generation,photo=0;for(const auto &url:work.images){DGImage *i=[DGImage new];i.contentMode=UIViewContentModeScaleAspectFit;NSUInteger index=photo++;i.imageReady=^(UIImage *image){DGFeedCell *cell=weak;if(cell&&generation==cell->_generation&&cell->_photoNavigator.browsing&&cell->_photoIndex==(NSInteger)index)cell->_photoBrowse.image=image;};[_photos addSubview:i];[_images addObject:i];}if(_core.state().active)[self attachPhotoSound:0];}
 else if(_core.state().active&&work.playable())[self attach:Obtain(work,true) position:0];[self setNeedsLayout];if(_core.state().active)[self active:YES];
}
- (void)attachPhotoSound:(double)position {
 if(_musicPlayer||!_work.photo()||!_core.state().active||_core.state().backgroundMode)return;
 _core.gallery.seed(_work.music,_work.musicSources);
 if(_core.gallery.index()>=_core.gallery.count()){[self resolvePhotoSound];return;}
 NSString *url=Text(_core.gallery.source());
 AVPlayerItem *item=[AVPlayerItem playerItemWithAsset:Asset(url)];
 item.preferredForwardBufferDuration=.7;
 _musicPlayer=[AVPlayer playerWithPlayerItem:item];
 // Audio can buffer independently while the gallery stays responsive.
 _musicPlayer.automaticallyWaitsToMinimizeStalling=NO;
 _musicPlayer.muted=NO;
 _musicPlayer.volume=1;
 _core.gallery.progress.begin(CACurrentMediaTime(),position);
 __weak DGFeedCell *weak=self;
 __weak AVPlayer *weakPlayer=_musicPlayer;
 const NSUInteger generation=_generation;
 if(position>.05){
  [_musicPlayer seekToTime:CMTimeMakeWithSeconds(position,600) completionHandler:^(BOOL ok){
   dispatch_async(dispatch_get_main_queue(),^{
    DGFeedCell *cell=weak;AVPlayer *player=weakPlayer;
    if(cell&&player&&player==cell->_musicPlayer&&cell->_generation==generation&&cell->_core.state().active&&!cell->_core.state().paused)
      [player playImmediatelyAtRate:1];
   });
  }];
 }else if(!_core.state().paused)[_musicPlayer playImmediatelyAtRate:1];
 _musicLoopToken=[NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:item queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification){
  DGFeedCell *cell=weak;AVPlayer *player=weakPlayer;
  if(!cell||!player||player!=cell->_musicPlayer)return;
  [player seekToTime:kCMTimeZero completionHandler:^(BOOL ok){
   dispatch_async(dispatch_get_main_queue(),^{
    DGFeedCell *current=weak;AVPlayer *sound=weakPlayer;
    if(current&&ok&&sound&&sound==current->_musicPlayer&&current->_core.state().active&&!current->_core.state().paused)[sound play];
   });
  }];
 }];
 DGDiagnostic(@"gallery.audio.prepare",[NSString stringWithFormat:@"candidate=%lu available=%lu",
     (unsigned long)_core.gallery.index()+1,(unsigned long)_core.gallery.count()]);
 [self watchPhotoSound:++_galleryAudioWatch];
}
- (void)watchPhotoSound:(NSUInteger)token {
 __weak DGFeedCell *weak=self;
 const int64_t delay=_core.state().lastPlaybackTime<=.05?350*NSEC_PER_MSEC:NSEC_PER_SEC;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,delay),dispatch_get_main_queue(),^{
  DGFeedCell *cell=weak;
  if(!cell||token!=cell->_galleryAudioWatch||!cell->_musicPlayer||!cell->_core.state().active||cell->_core.state().backgroundMode||cell->_core.state().appInactive)return;
  AVPlayer *player=cell->_musicPlayer;
  double position=CMTimeGetSeconds(player.currentTime);
  const BOOL canSwitch=cell->_core.gallery.startupRetry(cell->_core.state(),position,player.currentItem.playbackBufferEmpty,CACurrentMediaTime());
  if(canSwitch||cell->_core.gallery.progress.stalled(CACurrentMediaTime(),position,
       player.currentItem.status==AVPlayerItemStatusFailed,!cell->_core.state().paused&&!cell->_core.state().pagingMotion)){
   DGDiagnostic(@"gallery.audio.retry",[NSString stringWithFormat:@"candidate=%lu code=%ld empty=%d early=%d",
      (unsigned long)cell->_core.gallery.index()+1,(long)player.currentItem.error.code,player.currentItem.playbackBufferEmpty,canSwitch]);
   [cell discardPhotoSound];
   cell->_core.gallery.advance();
   [cell attachPhotoSound:std::isfinite(position)&&position>0?position:0];
   return;
  }
  if(std::isfinite(position)&&position>.05&&cell->_core.gallery.index()<cell->_core.gallery.count()){
   if(cell->_core.state().lastPlaybackTime==0)DGDiagnostic(@"gallery.audio.playing",nil);
   cell->_core.remember(position);
  }
  [cell watchPhotoSound:token];
 });
}
- (void)discardPhotoSound {
 ++_galleryAudioWatch;
 if(_musicLoopToken){[NSNotificationCenter.defaultCenter removeObserver:_musicLoopToken];_musicLoopToken=nil;}
 [_musicPlayer.currentItem cancelPendingSeeks];
 [_musicPlayer.currentItem.asset cancelLoading];
 [_musicPlayer pause];[_musicPlayer replaceCurrentItemWithPlayerItem:nil];_musicPlayer=nil;
}
- (void)resolvePhotoSound {
 if(!self.bridge||!_core.gallery.beginResolve())return;
 const NSUInteger request=++_galleryAudioRequest,generation=_generation;
 const std::string identifier=_work.id;
 __weak DGFeedCell *weak=self;
 NSString *operation=_work.musicID.empty()?@"detail":@"musicDetail";
 NSDictionary *parameters=@{@"id":Text(_work.musicID.empty()?_work.id:_work.musicID)};
 [self.bridge request:operation parameters:parameters completion:^(NSDictionary *result,NSString *error){
  DGFeedCell *cell=weak;
  if(!cell||request!=cell->_galleryAudioRequest||generation!=cell->_generation||cell->_work.id!=identifier)return;
  cell->_core.gallery.endResolve();
  std::vector<std::string> alternatives;
  std::string primary=String(result[@"url"]);
  for(id value in Array(result[@"urls"]))alternatives.emplace_back(String(value));
  for(NSDictionary *record in Array(result[@"items"])){
   if(String(record[@"id"])!=identifier)continue;
   primary=String(record[@"music"]);
   for(id value in Array(record[@"musicSources"]))alternatives.emplace_back(String(value));
  }
  const auto candidates=douglass::galleryAudioSources(primary,alternatives);
  const auto added=cell->_core.gallery.merge(candidates,!error);
  DGDiagnostic(@"gallery.audio.resolved",[NSString stringWithFormat:@"added=%lu failed=%d",(unsigned long)added,error!=nil]);
  if(cell->_core.state().active&&!cell->_core.state().paused&&!cell->_core.state().backgroundMode)[cell attachPhotoSound:cell->_core.state().lastPlaybackTime];
 }];
}
- (void)labels {
 _following.hidden=_compact||_cleanScreen||!douglass::isFollowing(_work.followStatus);_author.text=[@"@" stringByAppendingString:Text(_work.author)];_caption.text=Text(_work.caption);NSMutableArray *meta=[NSMutableArray array];NSString *published=DGPublicationDateText(_work.publishedAt);if(published.length)[meta addObject:published];if(_work.location.empty()||(_work.locationKind!="ip"&&_work.locationKind!="IP属地"))[meta addObject:@"IP属地：未提供"];if(!_work.location.empty())[meta addObject:[NSString stringWithFormat:@"%@%@",(_work.locationKind=="ip"||_work.locationKind=="IP属地")?@"IP属地 ":@"作品发布地 ",Text(_work.location)]];_metadata.text=[meta componentsJoinedByString:@" · "];NSString *music=_work.musicTitle.empty()?@"作品原声":Text(_work.musicTitle),*by=_work.musicAuthor.empty()?Text(_work.author):Text(_work.musicAuthor);[_musicButton setTitle:[NSString stringWithFormat:@"♫ %@ · %@",music,by] forState:UIControlStateNormal];_likeCount.text=Text(douglass::compact(_work.likes));_commentCount.text=Text(douglass::compact(_work.comments));_collectCount.text=Text(douglass::compact(_work.collects));[_likeButton setImage:[UIImage systemImageNamed:_work.liked?@"heart.fill":@"heart" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:21 weight:UIImageSymbolWeightMedium]] forState:UIControlStateNormal];_likeButton.tintColor=_work.liked?[UIColor colorWithRed:1 green:.25 blue:.38 alpha:1]:UIColor.whiteColor;[_collectButton setImage:[UIImage systemImageNamed:_work.collected?@"star.fill":@"star" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:21 weight:UIImageSymbolWeightMedium]] forState:UIControlStateNormal];_collectButton.tintColor=_work.collected?[UIColor colorWithRed:1 green:.83 blue:.32 alpha:1]:UIColor.whiteColor;
}
- (BOOL)videoReadyForDisplay {
 return _videoDecoder?_videoDecoder.primed&&_videoDecoder.layer.readyForDisplay:_playerLayer.readyForDisplay;
}
- (CGSize)videoPresentationSize {
 return _videoDecoder&&!CGSizeEqualToSize(_decoderVideoSize,CGSizeZero)?_decoderVideoSize:_player.currentItem.presentationSize;
}
- (void)stopVideoDecoder {
 if(!_videoDecoder)return;
 [_videoDecoder.layer removeObserver:self forKeyPath:@"readyForDisplay"];
 [_videoDecoder stop];
 _videoDecoder=nil;
 _decoderVideoSize=CGSizeZero;
 DGSetVideoFrameRenderer(_observedItem,nil);
}
- (void)fallBackToAutomaticVideo:(OSStatus)status {
 DGDiagnostic(@"playback.decoder_fallback",[NSString stringWithFormat:@"status=%d",status]);
 [self stopVideoDecoder];
 _decoderFellBack=YES;
 DGPrepareVideoFrameOutput(_observedItem);
 _playerLayer.player=_player;
 [self configurePiP];
 if(_core.state().active&&self.window){
  static CFTimeInterval previousNotice=0;
  const CFTimeInterval now=CACurrentMediaTime();
  if(previousNotice==0||now-previousNotice>12){
   previousNotice=now;
   DGToast(self.presenter.presentedViewController?:self.presenter,@"当前视频已切回自动解码");
  }
 }
 [self playCurrentVideo];
}
- (BOOL)prepareVideoDecoder {
 if(!_prepared||_prepared.decoderMode==DGVideoDecodeMode::automatic||_decoderFellBack)return YES;
 const auto &state=_core.state();
 if(state.backgroundMode||state.appInactive)return YES; // Audio continues on AVPlayer.
 if(_observedItem.status!=AVPlayerItemStatusReadyToPlay||state.seeking||_core.start.hasPosition())return NO;
 if(!_videoDecoder){
  _decoderVideoSize=_observedItem.presentationSize;
  _videoDecoder=[[DGVideoDecoder alloc]initWithItem:_observedItem mode:_prepared.decoderMode];
  if(!_videoDecoder){[self fallBackToAutomaticVideo:kVTVideoDecoderUnsupportedDataFormatErr];return YES;}
  DGSetVideoFrameRenderer(_observedItem,_videoDecoder.layer.sampleBufferRenderer);
  [_playerLayer addSublayer:_videoDecoder.layer];
  [_videoDecoder.layer addObserver:self forKeyPath:@"readyForDisplay" options:NSKeyValueObservingOptionNew context:NULL];
  [self applyVideoGravity];
  __weak DGFeedCell *weak=self;
  __weak DGVideoDecoder *decoder=_videoDecoder;
  _videoDecoder.updated=^{
   DGFeedCell *cell=weak;
   if(!cell||decoder!=cell->_videoDecoder)return;
   [cell applyVideoGravity];
   [cell displayFirstFrame];
   [cell playCurrentVideo];
  };
  _videoDecoder.failed=^(OSStatus status){
   DGFeedCell *cell=weak;
   if(cell&&decoder==cell->_videoDecoder)[cell fallBackToAutomaticVideo:status];
  };
 }
 [_videoDecoder active:state.active&&!state.pagingMotion];
 return _videoDecoder.primed;
}
- (void)attach:(DGPrepared*)prepared position:(double)position {
 if(prepared&&![prepared acquireLease])return;
 [self detach];if(!prepared)return;_prepared=prepared;_player=prepared.player;_slider.userInteractionEnabled=!prepared.needsBeginning;_cover.hidden=NO;
 double current=CMTimeGetSeconds(_player.currentTime);
 _clockTraceUntil=CACurrentMediaTime()+5;_clockTraceLast=0;
 _core.attached(position,current,prepared.needsBeginning,CACurrentMediaTime());
 if(_core.start.hasPosition())[_player pause];
 _slider.userInteractionEnabled=!_core.start.hasPosition();
 _playerLayer.player=prepared.decoderMode==DGVideoDecodeMode::automatic?_player:nil;[self configurePiP];_observedItem=prepared.item;if(_core.state().active&&!_core.state().backgroundMode&&!_core.state().pagingMotion)[_ambient item:_observedItem imageView:nil];[_observedItem addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:NULL];_core.touchProgress(CACurrentMediaTime());_core.frameClock(_core.state().progressAt);_core.progressValue(-1);__weak DGFeedCell *weak=self;
 if(DGDiagnosticEnabled())DGDiagnostic(@"playback.attach",[NSString stringWithFormat:@"active=%d during_swipe=%d preroll=%d source=%@ item_status=%ld prepared_age_ms=%.0f",_core.state().active,_core.state().pagingMotion,_prepared.warmed,_prepared.sourceKind,(long)_observedItem.status,(CACurrentMediaTime()-_prepared.createdAt)*1000]);
 NSNotificationCenter *notifications=NSNotificationCenter.defaultCenter;
 _stallToken=[notifications addObserverForName:AVPlayerItemPlaybackStalledNotification object:_observedItem queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *event){
  DGFeedCell *cell=weak;if(!cell||cell->_observedItem!=event.object||!cell->_core.state().active)return;
  [cell->_holdDiagnostics event:@"stall" detail:@"source=AVPlayerItemPlaybackStalledNotification"];
  DGSuspendPrerolls();DGCacheSetIdle(NO);
  DGDiagnostic(@"playback.stalled",[NSString stringWithFormat:@"position=%.2f source=%@ first_frame=%d empty=%d keepup=%d waiting=%@",[cell currentPlaybackPosition],cell->_prepared.sourceKind,cell->_core.state().receivedFirstFrame,cell->_observedItem.playbackBufferEmpty,cell->_observedItem.playbackLikelyToKeepUp,cell->_player.reasonForWaitingToPlay?:@"none"]);
 }];
 _accessToken=[notifications addObserverForName:AVPlayerItemNewAccessLogEntryNotification object:_observedItem queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *event){
  DGFeedCell *cell=weak;AVPlayerItem *item=event.object;if(!cell||cell->_observedItem!=item||!DGDiagnosticEnabled())return;
  AVPlayerItemAccessLogEvent *stats=item.accessLog.events.lastObject;if(!stats)return;
  DGDiagnostic(@"playback.access",[NSString stringWithFormat:@"startup_ms=%.0f stalls=%ld dropped=%ld observed_kbps=%.0f transferred_bytes=%lld transfer_s=%.2f requests=%ld",stats.startupTime*1000,(long)stats.numberOfStalls,(long)stats.numberOfDroppedVideoFrames,stats.observedBitrate/1000,stats.numberOfBytesTransferred,stats.transferDuration,(long)stats.numberOfMediaRequests]);
  if([cell->_holdDiagnostics active])[cell->_holdDiagnostics event:@"access" detail:[NSString stringWithFormat:@"item_stalls=%ld item_dropped_frames=%ld",
    (long)stats.numberOfStalls,(long)stats.numberOfDroppedVideoFrames]];
 }];
 _failureToken=[notifications addObserverForName:AVPlayerItemFailedToPlayToEndTimeNotification object:_observedItem queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *event){
  DGFeedCell *cell=weak;if(!cell||cell->_observedItem!=event.object||!DGDiagnosticEnabled())return;
  NSError *error=event.userInfo[AVPlayerItemFailedToPlayToEndTimeErrorKey];
  DGDiagnostic(@"playback.failed",[NSString stringWithFormat:@"code=%ld",(long)error.code]);
  if([cell->_holdDiagnostics active])[cell->_holdDiagnostics event:@"playback_failed" detail:[NSString stringWithFormat:@"code=%ld",(long)error.code]];
 }];
 _loopToken=[NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:_observedItem queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *event){
  DGFeedCell *cell=weak;if(cell)[cell handlePlaybackEnd:event];
 }];
 __weak AVPlayer *clockPlayer=_player;
 _clock=[_player addPeriodicTimeObserverForInterval:CMTimeMakeWithSeconds(.25,600) queue:dispatch_get_main_queue() usingBlock:^(CMTime time){
  DGFeedCell *cell=weak;AVPlayer *player=clockPlayer;if(cell&&player&&player==cell->_player)[cell tick:time];
 }];
 if(_core.state().active&&!_core.state().backgroundMode){
  if(_core.state().paused){[self applyPendingPlaybackPosition];[self prepareVideoDecoder];}
  else{[self playCurrentVideo];[self queueWatchdogAfter:3];}
 }
}
- (void)resetPlaybackForWork:(NSString *)identifier {
 if(_work.photo()||![identifier isEqualToString:Text(_work.id)])return;
 _core.continuity.reset();
 DGDiagnostic(@"playback.rewind.mark",[NSString stringWithFormat:@"position=%.3f active=%d",CMTimeGetSeconds(_player.currentTime),_core.state().active]);
 _prepared.needsBeginning=YES;_core.remember(0);_core.progressValue(0);_core.touchProgress(CACurrentMediaTime());
 _core.start.position(0);
 if(_core.state().seeking||_core.state().dragging){
  ++_restartToken;_core.preview.cancel();_core.seek(NO);_core.drag(NO);_core.preview.released();
  [_observedItem cancelPendingSeeks];[_generator cancelAllCGImageGeneration];_previewGlass.hidden=YES;
  [self cancelLoadingIndicator];
  _pause.hidden=!_core.state().paused;
 }
 [_slider stopFollowing];_slider.userInteractionEnabled=!_prepared.needsBeginning;_slider.value=0;_shownElapsed=0;_elapsed.text=TimeLabel(0);
 _danmakuTimeline.clearEmitted();[_danmaku.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
}
- (void)handlePlaybackEnd:(NSNotification *)event {
 if(event.object!=_observedItem)return;
 const auto observed=[self playbackObservation];const auto action=_core.ended(observed,_compact,[NSUserDefaults.standardUserDefaults boolForKey:@"douglass.autoScroll"]);
 double position=observed.seconds,duration=observed.duration;
 if(action==douglass::EndAction::ignore){DGDiagnostic(@"playback.end.ignored",[NSString stringWithFormat:@"position=%.3f duration=%.3f",position,duration]);return;}
 if([_holdDiagnostics active])[_holdDiagnostics event:@"media_end" detail:[NSString stringWithFormat:@"position=%.3f duration=%.3f",position,duration]];
 if(action==douglass::EndAction::previewLoop){
  NSUInteger request=++_restartToken;__weak DGFeedCell *weak=self;__weak AVPlayer *weakPlayer=_player;
  [_player seekToTime:kCMTimeZero completionHandler:^(BOOL finished){dispatch_async(dispatch_get_main_queue(),^{DGFeedCell *cell=weak;AVPlayer *player=weakPlayer;if(!cell||!player||player!=cell->_player||request!=cell->_restartToken||!finished)return;cell->_danmakuTimeline.clearEmitted();[cell->_danmaku.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];if(cell->_core.state().active&&!cell->_core.state().paused&&!cell->_core.state().pagingMotion)[player playImmediatelyAtRate:cell->_core.boost.playbackRate(cell->_core.state().rate)];});}];return;
 }
 [self resetPlaybackForWork:Text(_work.id)];
 if(action==douglass::EndAction::advance&&self.advanceAction&&self.advanceAction())return;
 if(!_core.state().paused&&!_core.state().pagingMotion)[self playCurrentVideo];
}
- (douglass::PlayerObservation)playbackObservation {
 douglass::PlayerObservation observed;
 observed.hasPlayer=_player!=nil;observed.ready=_observedItem.status==AVPlayerItemStatusReadyToPlay;observed.failed=_observedItem.status==AVPlayerItemStatusFailed;
 observed.rendered=[self videoReadyForDisplay];observed.rewind=_prepared.needsBeginning;observed.photo=_work.photo();observed.live=_work.isLive;
 observed.backgroundAudio=DGBackgroundAudioEnabled();observed.applicationActive=UIApplication.sharedApplication.applicationState==UIApplicationStateActive;
 observed.seconds=CMTimeGetSeconds(_player.currentTime);observed.duration=CMTimeGetSeconds(_observedItem.duration);if(!std::isfinite(observed.duration)||observed.duration<=0)observed.duration=_work.duration;
 observed.currentRate=_player.rate;observed.activity=_player.timeControlStatus==AVPlayerTimeControlStatusPlaying?douglass::PlaybackActivity::playing:_player.timeControlStatus==AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate?douglass::PlaybackActivity::waiting:douglass::PlaybackActivity::paused;return observed;
}
- (void)playCurrentVideo {
 if(!_core.allows(douglass::PlayerTask::play,[self playbackObservation]))return;
 if(_prepared.needsBeginning&&!_core.start.hasPosition())_core.start.position(0);
 if(_core.start.hasPosition()){
  [_holdDiagnostics event:@"start_deferred" detail:@"reason=pending_position"];
  [self applyPendingPlaybackPosition];
  return;
 }
 if(![self prepareVideoDecoder])return;
 const double desired=_core.desiredRate();
 const auto activity=_player.timeControlStatus==AVPlayerTimeControlStatusPlaying?douglass::PlaybackActivity::playing:
    (_player.timeControlStatus==AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate?douglass::PlaybackActivity::waiting:douglass::PlaybackActivity::paused);
 const BOOL ready=_observedItem.status==AVPlayerItemStatusReadyToPlay;
 if(!_core.start.claimStart(ready,activity,_player.rate,desired,CACurrentMediaTime())){
  [_holdDiagnostics event:@"start_deferred" detail:ready?@"reason=already_playing_or_requested":@"reason=item_not_ready"];
  return;
 }
 DGDiagnostic(@"playback.start.command",[NSString stringWithFormat:@"position=%.3f rate=%.2f",CMTimeGetSeconds(_player.currentTime),desired]);
 [_holdDiagnostics commandRate:desired path:@"play_immediately"];
 [_player playImmediatelyAtRate:desired];
 [_holdDiagnostics commandReturned];
}
- (void)applyPendingPlaybackPosition {
 if(!_core.allows(douglass::PlayerTask::position,[self playbackObservation]))return;
 const uint64_t ticket=_core.start.beginPosition();
 if(!ticket)return;
 const double target=_core.start.targetPosition();
 const BOOL rewinding=_prepared.needsBeginning;
 DGReleaseVideoFrameCache(_observedItem);
 _core.seek(YES);[_player pause];[_videoDecoder active:NO];NSUInteger request=++_restartToken;
 _slider.userInteractionEnabled=NO;
 DGDiagnostic(@"playback.position.begin",[NSString stringWithFormat:@"target=%.3f rewind=%d",target,rewinding]);
 if([_holdDiagnostics active])[_holdDiagnostics event:@"seek_begin" detail:[NSString stringWithFormat:@"target=%.3f rewind=%d",target,rewinding]];
 __weak DGFeedCell *weak=self;__weak AVPlayer *weakPlayer=_player;
 [_player seekToTime:CMTimeMakeWithSeconds(target,600) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished){
  dispatch_async(dispatch_get_main_queue(),^{
   DGFeedCell *cell=weak;AVPlayer *player=weakPlayer;
   if(!cell||!player||player!=cell->_player||request!=cell->_restartToken)return;
   if(!cell->_core.start.completePosition(ticket,finished))return;
   cell->_core.seek(NO);
   DGDiagnostic(@"playback.position.end",[NSString stringWithFormat:@"target=%.3f finished=%d",target,finished]);
    if([cell->_holdDiagnostics active])[cell->_holdDiagnostics event:@"seek_end" detail:[NSString stringWithFormat:@"target=%.3f finished=%d",target,finished]];
   if(!finished){if(cell->_core.state().active&&!cell->_core.state().paused&&!cell->_core.state().pagingMotion)[cell queueWatchdogAfter:1];return;}
   if(rewinding)cell->_prepared.needsBeginning=NO;
   cell->_slider.userInteractionEnabled=YES;cell->_core.completedSeek(target,CACurrentMediaTime());
   [cell applyPendingPlaybackQuality];
   [cell->_videoDecoder reset];
   if(cell->_core.state().active)[cell prepareVideoDecoder];
   if(cell->_core.state().active&&!cell->_core.state().paused){[cell playCurrentVideo];[cell displayFirstFrame];[cell queueWatchdogAfter:3];}
  });
 }];
}
- (void)observeValueForKeyPath:(NSString*)key ofObject:(id)object change:(NSDictionary*)change context:(void*)context {
 if(object==_playerLayer||object==_videoDecoder.layer){__weak DGFeedCell *weak=self;dispatch_async(dispatch_get_main_queue(),^{[weak displayFirstFrame];});return;}
 __weak DGFeedCell *weak=self;__weak AVPlayerItem *observed=object;
 dispatch_async(dispatch_get_main_queue(),^{
  DGFeedCell *self=weak;AVPlayerItem *item=observed;
  if(!self||!item||item!=self->_observedItem||self->_core.state().backgroundMode)return;
  if(item.status==AVPlayerItemStatusReadyToPlay){
   [self applyVideoGravity];self->_message.text=@"";
   if(self->_core.state().active){
    if(self->_core.state().paused){[self applyPendingPlaybackPosition];[self prepareVideoDecoder];}
    else[self playCurrentVideo];
   }
  }
  else if(item.status==AVPlayerItemStatusFailed)[self recover];
 });
}

- (void)displayFirstFrame {
 if(!_player||_prepared.needsBeginning||_core.start.hasPosition()||_core.state().seeking||![self videoReadyForDisplay])return;
 [self applyVideoGravity];
 if(_core.state().active&&!_core.state().receivedFirstFrame)[self setNeedsLayout];
 if(!_core.state().appInactive&&!_core.state().backgroundMode)[self clearBackgroundStill];
 _cover.hidden=YES;if(_spinnerPending||_loadingSpinner.isAnimating)[self cancelLoadingIndicator];
 if(_core.state().active&&!_core.state().receivedFirstFrame){
  _core.firstFrame();
  const double seconds=CMTimeGetSeconds(_player.currentTime);
  if(self.viewedAction&&_core.viewed(seconds,true,false))self.viewedAction();
  if(DGDiagnosticEnabled()){
   const double ahead=DGBufferedAhead(_observedItem,seconds);
   DGDiagnostic(@"playback.first_frame",[NSString stringWithFormat:@"ms=%.0f preroll=%d source=%@ buffered_s=%.2f",(CACurrentMediaTime()-_core.state().firstFrameStarted)*1000,_prepared.warmed,_prepared.sourceKind,ahead]);
  }
 }
}
- (void)cancelLoadingIndicator {++_spinnerToken;_spinnerPending=NO;[_loadingSpinner stopAnimating];}
- (void)showLoadingIndicatorIfNeeded {
 if(_spinnerPending||_loadingSpinner.isAnimating)return;
 if(!_core.allows(douglass::PlayerTask::animate,[self playbackObservation])||!_player||[self videoReadyForDisplay]||_message.text.length)return;
 _spinnerPending=YES;NSUInteger token=++_spinnerToken;__weak DGFeedCell *weak=self;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,480*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
  DGFeedCell *self=weak;if(!self||token!=self->_spinnerToken)return;
  self->_spinnerPending=NO;
  if(self->_core.state().active&&!self->_core.state().paused&&!self->_core.state().backgroundMode&&!self->_core.state().pagingMotion&&self->_player&&![self videoReadyForDisplay]&&!self->_message.text.length)[self->_loadingSpinner startAnimating];
 });
}
- (void)stagePreparedVideo {
 if(_core.state().active||_player||_work.photo()||_work.play.empty()||_core.state().backgroundMode||
    DecoderForWork(_work)!=DGVideoDecodeMode::automatic)return;
 DGPrepared *prepared=PreparedForWork(_work,AVAudioTimePitchAlgorithmTimeDomain);
 if(!prepared||prepared.leases||prepared.retired||prepared.needsBeginning||!prepared.warmed)return;
 // Attach only a prepared source during the transition.
 [self attach:prepared position:0];
}
- (void)preparedVideoWarmed{if(self.window&&!_core.state().active&&!_core.state().backgroundMode&&!_core.state().appInactive)[self stagePreparedVideo];}
- (void)prepareVisibleVideo {
 if(NSProcessInfo.processInfo.lowPowerModeEnabled)return;
 if(_work.photo()&&!_core.state().active&&!_core.state().appInactive&&!_core.state().backgroundMode){
  NSString *motion=[self selectedMotionURL];
  if(motion.length)[_galleryMotion prepareURL:motion];
  return;
 }
 if(_core.state().active||_player||_work.photo()||_work.isLive||_work.play.empty()||_core.state().appInactive||_core.state().backgroundMode)return;
 if(DecoderForWork(_work)==DGVideoDecodeMode::automatic&&!PreparedForWork(_work,AVAudioTimePitchAlgorithmTimeDomain))Obtain(_work);
}
- (void)recover {
 if(!NSThread.isMainThread){__weak DGFeedCell *weak=self;dispatch_async(dispatch_get_main_queue(),^{[weak recover];});return;}
 AVAsset *asset=_player.currentItem.asset;BOOL local=[asset isKindOfClass:AVURLAsset.class]&&[((AVURLAsset *)asset).URL isFileURL];
 auto plan=_core.recover([self playbackObservation],local,_work.play,_work.alternate,CACurrentMediaTime());
 if(plan.kind==douglass::RecoveryPlan::skip)return;
 if(plan.kind==douglass::RecoveryPlan::exhausted){DGDiagnostic(@"playback.exhausted",nil);[_loadingSpinner stopAnimating];[self stopWatchdog];_message.text=@"视频暂未加载成功，点击画面重试";return;}
 NSString *url=Text(plan.source);double pos=plan.position;
 DGDiagnostic(@"playback.retry",[NSString stringWithFormat:@"attempt=%u local=%d",plan.attempt,local]);
 if([_holdDiagnostics active])[_holdDiagnostics event:@"retry" detail:[NSString stringWithFormat:@"attempt=%u",plan.attempt]];
 DGPrepared *old=_prepared;
 AVAudioTimePitchAlgorithm algorithm=old.item.audioTimePitchAlgorithm?:AVAudioTimePitchAlgorithmTimeDomain;
 DGPrepared *replacement=[[DGPrepared alloc]initWithURL:url pitchAlgorithm:algorithm decoder:DecoderForWork(_work)];
 [self attach:replacement position:pos];
 // A failed pooled item must never be offered to the next cell or prewarmed again.
 if(old){ReleaseResources(ResourcePolicy.remove(old.resourceID));[old retire];}
 if(replacement.decoderMode==DGVideoDecodeMode::automatic)TrackResource(replacement,PoolKey(_work),_work);
}
- (void)stopWatchdog {++_watchdogToken;_watchdogScheduled=NO;}
- (void)queueWatchdogAfter:(NSTimeInterval)delay {
 if(_watchdogScheduled||!_core.allows(douglass::PlayerTask::watchdog,[self playbackObservation]))return;
 _watchdogScheduled=YES;NSUInteger token=++_watchdogToken,generation=_generation;__weak DGFeedCell *weak=self;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
  DGFeedCell *cell=weak;if(!cell||token!=cell->_watchdogToken||generation!=cell->_generation)return;cell->_watchdogScheduled=NO;
  const auto observed=[cell playbackObservation];if(observed.rendered)cell->_cover.hidden=YES;
  const auto action=cell->_core.watchdog(observed,CACurrentMediaTime());
  if(action==douglass::WatchdogAction::recover)[cell recover];
  else if(action==douglass::WatchdogAction::restart)[cell playCurrentVideo];
  [cell queueWatchdogAfter:1];
 });
}
- (void)tick:(CMTime)time {
 auto observed=[self playbackObservation];
 [self syncDanmakuPlaybackWithActivity:observed.activity rate:observed.currentRate];
 if(!_core.allows(douglass::PlayerTask::tick,observed))return;
 const double seconds=CMTimeGetSeconds(time),duration=observed.duration;
 observed.seconds=seconds;
 const double now=CACurrentMediaTime();
 if(_core.state().active&&!_core.state().paused&&!_core.state().dragging&&!_core.state().seeking)[_slider followPlayer:_player duration:duration];
 const double displaySeconds=_core.continuity.displayPosition(seconds,now);
 const long elapsedSecond=std::isfinite(displaySeconds)&&displaySeconds>=0?(long)displaySeconds:0;
 const long durationSecond=std::isfinite(duration)&&duration>=0?(long)duration:0;
 if(_shownElapsed!=elapsedSecond){_shownElapsed=elapsedSecond;_elapsed.text=TimeLabel(elapsedSecond);}
 if(_shownDuration!=durationSecond){_shownDuration=durationSecond;_totalTime.text=TimeLabel(durationSecond);}
 if(!_core.state().receivedFirstFrame||_backgroundStill.contents)[self displayFirstFrame];
 if(self.recommendationWatchAction){
  if(const int strength=_core.takeRecommendationSignal(observed,now))self.recommendationWatchAction(strength);
 }
 if(_core.state().active&&!_core.state().paused&&!_core.state().seeking&&!_core.state().dragging&&std::isfinite(seconds)&&DGDiagnosticEnabled()){
  if(_core.state().lastPlaybackTime>seconds+.15)DGDiagnostic(@"playback.clock.backward",
      [NSString stringWithFormat:@"from=%.3f to=%.3f rate=%.2f",_core.state().lastPlaybackTime,seconds,_player.rate]);
  if(now<_clockTraceUntil&&now-_clockTraceLast>=.45){
   _clockTraceLast=now;
   DGDiagnostic(@"playback.clock",[NSString stringWithFormat:@"position=%.3f rate=%.2f waiting=%d",
       seconds,_player.rate,_player.timeControlStatus==AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate]);
  }
 }
 if(std::isfinite(displaySeconds)&&displaySeconds>=0)_core.remember(displaySeconds);
 if(_core.state().active&&!_core.state().paused&&!_core.state().seeking&&!_core.state().backgroundMode&&std::isfinite(seconds)){
  if(self.viewedAction&&_core.viewed(seconds,observed.rendered,false))self.viewedAction();
  if(_core.state().reportedView&&self.checkpointAction)self.checkpointAction();

  _core.observeProgress(seconds,now);
  [self updateDanmaku:seconds];
 }
}
- (double)currentPlaybackPosition {
    if(_prepared.needsBeginning)return 0;
 AVPlayer *player=_work.photo()?_musicPlayer:_player;
 double seconds=player?CMTimeGetSeconds(player.currentTime):_core.state().lastPlaybackTime;
  if(!_work.photo())seconds=_core.continuity.displayPosition(seconds,CACurrentMediaTime());
    return std::isfinite(seconds)&&seconds>0?seconds:0;
}
- (BOOL)isPlaybackPaused{return _core.state().paused;}
- (BOOL)isPlaybackActive{return _core.state().active;}
- (BOOL)keepsDisplayAwake{return douglass::keepGalleryAwake(UIApplication.sharedApplication.applicationState==UIApplicationStateActive,_core.state().active,_work.photo(),_core.state().backgroundMode||_core.state().appInactive);}
- (void)restorePlaybackPosition:(double)seconds paused:(BOOL)paused {
     _core.continuity.reset();
    _core.remember(_prepared.needsBeginning?0:std::max(0.,seconds));_core.pause(paused,CACurrentMediaTime());_pause.hidden=!paused;
    if(_work.duration>0)_slider.value=_core.state().lastPlaybackTime/_work.duration;
    if(_player){
     if(paused){[_player pause];_core.start.suspend();}
     const double current=CMTimeGetSeconds(_player.currentTime);
     if(_prepared.needsBeginning||(_core.state().lastPlaybackTime>.1&&(!std::isfinite(current)||fabs(current-_core.state().lastPlaybackTime)>.25))){
      if(_core.state().seeking){++_restartToken;[_observedItem cancelPendingSeeks];_core.seek(NO);}
      _core.start.position(_core.state().lastPlaybackTime);
      [self applyPendingPlaybackPosition];
     }
    }
}
- (BOOL)hasRenderedMedia {
 if(_work.photo())return _photoIndex>=0&&_photoIndex<(NSInteger)_images.count&&_images[_photoIndex].image!=nil;
 return !_prepared.needsBeginning&&!_core.start.hasPosition()&&[self videoReadyForDisplay];
}
- (void)pagingInMotion:(BOOL)inMotion {
 if(!_core.paging(inMotion))return;
 if(inMotion)[self finishHoldBoost:@"paging" restoreRate:YES];
 if(inMotion)[_videoDecoder active:NO];
 if(inMotion){DGReleaseVideoFrameCache(_observedItem);[self cancelLoadingIndicator];[_slider stopFollowing];[self stopWatchdog];[_ambient active:NO];}
 [self syncDanmakuPlayback];
}
- (void)active:(BOOL)value {
 if(!NSThread.isMainThread){__weak DGFeedCell *weak=self;dispatch_async(dispatch_get_main_queue(),^{[weak active:value];});return;}
 if(value)[self applyPendingPlaybackQuality];
 if(!value){if(_core.state().active)[self stopGalleryMotion];_galleryAutoMotionPage=NSNotFound;_galleryLiveGlass.hidden=YES;}
 BOOL changed=_core.state().active!=value;_core.activate(value);DGUpdateGalleryWake();if(value&&!_core.state().backgroundMode){if(!_work.photo()&&!_player&&!_work.id.empty())[self attach:Obtain(_work,true) position:_core.state().lastPlaybackTime];else if(_work.photo()&&!_musicPlayer)[self attachPhotoSound:_core.state().lastPlaybackTime];}if(value&&!_core.state().paused)[self showLoadingIndicatorIfNeeded];else [self cancelLoadingIndicator];if(!value||_core.state().backgroundMode||_core.state().pagingMotion)[_ambient item:nil imageView:nil];else if(!_work.photo())[_ambient item:_observedItem imageView:nil];[_ambient active:value&&!_core.state().paused&&!_core.state().backgroundMode&&!_core.state().pagingMotion];if(_work.photo()&&value&&!_core.state().backgroundMode)[self loadPhotos];if(_work.photo()&&value&&!_core.state().backgroundMode)[_ambient item:nil imageView:_images.count?_images[MIN((NSUInteger)MAX(0,_photoIndex),_images.count-1)]:_cover];[self syncDanmakuPlayback];if(![_musicAvatar.layer animationForKey:@"album-spin"]){CABasicAnimation *spin=[CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];spin.fromValue=@0;spin.toValue=@(M_PI*2);spin.duration=9;spin.repeatCount=HUGE_VALF;[_musicAvatar.layer addAnimation:spin forKey:@"album-spin"];}DGFreezeLayer(_musicAvatar.layer,!value||_core.state().paused||_core.state().backgroundMode);
 if(value)[self prepareVideoDecoder];else [_videoDecoder active:NO];
 if(value&&!_core.state().paused){
  if(_core.state().backgroundMode)return;
  if(_work.photo()&&self.viewedAction&&_core.viewed(0,true,true))self.viewedAction();
  if(changed||_core.state().foregroundRebind){_core.rebound(CACurrentMediaTime());if(_prepared.warming)[_player cancelPendingPrerolls];_core.touchProgress(CACurrentMediaTime());_core.frameClock(_core.state().progressAt);}
  if(!_core.state().dragging&&!_core.state().seeking&&(_player.rate==0||changed||_prepared.needsBeginning))[self playCurrentVideo];
  if(_musicPlayer&&(changed||_musicPlayer.timeControlStatus==AVPlayerTimeControlStatusPaused))[_musicPlayer playImmediatelyAtRate:1];
  if(_musicPlayer){
   if(changed)_core.gallery.progress.begin(CACurrentMediaTime(),CMTimeGetSeconds(_musicPlayer.currentTime));
   [self watchPhotoSound:++_galleryAudioWatch];
  }
  [self displayFirstFrame];if(!_core.state().pagingMotion){[self queueWatchdogAfter:3];}
 }else{
  ++_galleryAudioWatch;
  _core.start.suspend();
   [_slider stopFollowing];[self stopWatchdog];[_player pause];[_musicPlayer pause];
   if(!value){[self finishHoldBoost:@"cell_inactive" restoreRate:NO];[_holdDiagnostics finish:@"cell_inactive"];[_photoNavigator cancelBrowsing];}
 }

}
- (void)toggle {if(self.dismissCommentsAction){self.dismissCommentsAction();return;}if(DGMusicPlayer()){DGMusicStop();_core.pause(NO,CACurrentMediaTime());[_galleryMotion setPlaybackPaused:NO];[self active:YES];return;}if(_observedItem.status==AVPlayerItemStatusFailed||_core.state().watchdogExhausted){_core.resetRecovery();[self recover];return;}_core.pause(!_core.state().paused,CACurrentMediaTime());[_galleryMotion setPlaybackPaused:_core.state().paused];_pause.hidden=!_core.state().paused;if(!_core.state().paused){_core.touchProgress(CACurrentMediaTime());_core.frameClock(_core.state().progressAt);}[self active:_core.state().active];}
- (BOOL)gestureRecognizer:(UIGestureRecognizer*)gesture shouldReceiveTouch:(UITouch*)touch {
 if(_cleanShortcutHold.enabled&&[touch.view isDescendantOfView:_moreGlass])return gesture==_cleanShortcutHold;
 if([touch.view isDescendantOfView:_galleryLiveGlass])return NO;
 if(gesture==_commentCloseTap)return self.dismissCommentsAction!=nil;
 if(gesture==_edgeHold&&(_work.photo()||![self canHoldBoost]||![self isBoostEdge:[touch locationInView:self.contentView]]))return NO;
 if(gesture==_actionHold&&!_work.photo()&&[self canHoldBoost]&&[self isBoostEdge:[touch locationInView:self.contentView]])return NO;
 if(self.dismissCommentsAction&&[gesture isKindOfClass:UITapGestureRecognizer.class])return NO;
 if([gesture isKindOfClass:UILongPressGestureRecognizer.class]&&[touch locationInView:self.contentView].x<24&&self.presenter.navigationController)return NO;
 if(gesture==_danmakuTap){_tappedDanmaku=[(DGDanmakuOverlay *)_danmaku textAtPoint:[touch locationInView:_danmaku]];return _tappedDanmaku.length>0;}BOOL hold=[gesture isKindOfClass:UILongPressGestureRecognizer.class],shield=[gesture isKindOfClass:UIPanGestureRecognizer.class];if(hold){for(UIView *view=touch.view;view&&view!=self.contentView;view=view.superview)if(view==_caption||view==_author||view==_musicButton||view==_musicAvatar||view==_slider||view==_photoNavigator)return NO;return YES;}if(shield)return YES;
 for(UIView *view=touch.view;view&&view!=self.contentView;view=view.superview)if([view isKindOfClass:UIControl.class]||view==_caption||view==_author||view==_musicAvatar||view==_rail||view==_moreGlass||view==_danmaku)return NO;return YES;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer*)first shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer*)second{return ([first isKindOfClass:UILongPressGestureRecognizer.class]&&(second==_railShield||second==_moreShield))||([second isKindOfClass:UILongPressGestureRecognizer.class]&&(first==_railShield||first==_moreShield));}
- (void)absorbRail:(UIPanGestureRecognizer*)gesture{}
- (void)closeCommentsFromVideo{if(self.dismissCommentsAction)self.dismissCommentsAction();}
- (void)lock {[_locked removeAllObjects];for(UIView *v=self.superview;v;v=v.superview)if([v isKindOfClass:UIScrollView.class]&&((UIScrollView*)v).scrollEnabled){[_locked addObject:(UIScrollView*)v];((UIScrollView*)v).scrollEnabled=NO;}}
- (void)unlock {for(UIScrollView *v in _locked)v.scrollEnabled=YES;[_locked removeAllObjects];}
- (BOOL)canHoldBoost {
 const auto &state=_core.state();
 return self.window&&_player&&state.active&&!state.appInactive&&!state.backgroundMode&&!state.pagingMotion&&
     !state.dragging&&!state.seeking&&!_core.start.hasPosition()&&!_cleanScreen;
}
- (BOOL)isBoostEdge:(CGPoint)point {
 return point.x<56||point.x>self.contentView.bounds.size.width-80;
}
- (void)hold:(UILongPressGestureRecognizer*)g {
 CGPoint point=[g locationInView:self.contentView];
 if(g.state==UIGestureRecognizerStateBegan){
  if(_cleanScreen)return;
  if(g!=_edgeHold){
   if(self.actionMenuAction)self.actionMenuAction(point);
   return;
  }
  if(![self canHoldBoost]||!_player.currentItem||_player.currentItem.status==AVPlayerItemStatusFailed)return;
  const BOOL wasPaused=_core.state().paused;
  CFTimeInterval requestedAt=CACurrentMediaTime();
  const auto ticket=_core.boost.begin(point.y,DGHoldSpeed());
  if(DGDiagnosticEnabled()){
   [_holdDiagnostics finish:@"next_gesture"];
   _holdDiagnostics=[[DGHoldDiagnostics alloc] initWithPlayer:_player layer:_playerLayer];
   NSArray<AVAudioSessionPortDescription *> *outputs=AVAudioSession.sharedInstance.currentRoute.outputs;
   NSMutableArray<NSString *> *ports=[NSMutableArray array];
   for(AVAudioSessionPortDescription *port in outputs)if(port.portType.length)[ports addObject:port.portType];
   [_holdDiagnostics event:@"gesture_begin" detail:[NSString stringWithFormat:@"side=%@ paused=%d max=%.2f pitch=%@ source=%@ route=%@",
      point.x<56?@"left":@"right",wasPaused,_core.boost.maximum(),_observedItem.audioTimePitchAlgorithm?:@"unknown",
     _prepared.sourceKind?:@"unknown",ports.count?[ports componentsJoinedByString:@","]:@"none"]];
  }
  [self lock];
  [self applyHoldTier:ticket requestedAt:requestedAt];
  return;
 }
 if(g!=_edgeHold||!_core.boost.active())return;
 if(g.state==UIGestureRecognizerStateChanged){
  if(_cleanScreen)return;
  const auto change=_core.boost.move(point.y);
  if(!change)return;
  if([_holdDiagnostics active]){
   [_holdDiagnostics event:@"tier" detail:[NSString stringWithFormat:@"target=%.2f from=%.2f committed=%.2f dy_pt=%.1f",
     change->requestedRate,change->previousTarget,change->appliedRate,change->upward]];
   if(fabs(change->previousTarget-change->appliedRate)>.01)[_holdDiagnostics event:@"tier_skipped" detail:@"reason=gesture_moved"];
  }
  if(fabs(change->requestedRate-change->appliedRate)>=.01)
   [self applyHoldTier:change->ticket requestedAt:CACurrentMediaTime()];
 }else if(g.state==UIGestureRecognizerStateEnded||g.state==UIGestureRecognizerStateCancelled||g.state==UIGestureRecognizerStateFailed){
  [self finishHoldBoost:g.state==UIGestureRecognizerStateEnded?@"released":@"cancelled" restoreRate:YES];
 }
}
- (void)finishHoldBoost:(NSString *)reason restoreRate:(BOOL)restoreRate {
 if(!_core.boost.active())return;
 _pendingBoostCheck.reset();
 const bool waiting=_core.boost.waiting();
 const bool skipped=_core.boost.end();
 NSString *detail=[@"reason=" stringByAppendingString:reason];
 if(skipped&&[_holdDiagnostics active])
  [_holdDiagnostics event:waiting?@"start_skipped":@"tier_skipped" detail:detail];
 [_holdDiagnostics endGesture:detail];
 if(restoreRate&&!waiting)[self updateHoldPlaybackRate:NO requestedAt:CACurrentMediaTime()];
 _speedBadge.hidden=YES;
 [self unlock];
}
- (void)applyHoldTier:(uint64_t)ticket requestedAt:(CFTimeInterval)requestedAt {
 const bool waiting=_core.boost.waiting();
 if(!_core.boost.pendingRate(ticket))return;
 if(![self canHoldBoost]){
  [_holdDiagnostics event:@"tier_skipped" detail:@"reason=playback_unavailable"];
  [self finishHoldBoost:@"playback_unavailable" restoreRate:!waiting];
  return;
 }
 const double position=CMTimeGetSeconds(_player.currentTime);
 const double duration=[self playbackObservation].duration;
 const bool local=[_prepared.sourceKind isEqualToString:@"local"];
 double buffered=local?HUGE_VAL:DGBufferedAhead(_observedItem,position);
 if(!local&&buffered<=0&&_observedItem.playbackLikelyToKeepUp&&
    !_observedItem.playbackBufferEmpty&&!_observedItem.loadedTimeRanges.count)buffered=HUGE_VAL;
 const double rate=_core.state().paused?0:std::max((double)_player.rate,_core.desiredRate());
 const auto speed=_core.boost.apply(ticket,rate,buffered,duration-position);
 if(!speed){
  if(CACurrentMediaTime()-requestedAt>=1.25){
   _pendingBoostCheck.reset();
   if(waiting)[self finishHoldBoost:@"buffer_timeout" restoreRate:NO];
   else{
    _core.boost.cancelPending();
    [_holdDiagnostics event:@"tier_skipped" detail:@"reason=buffer_timeout"];
   }
   return;
  }
  const bool firstCheck=_pendingBoostCheck!=ticket;
  _pendingBoostCheck=ticket;
  if(firstCheck&&waiting&&!_cleanScreen){
   _speedText.text=@"正在缓冲 · 松手取消";
   _speedBadge.hidden=NO;
  }
  if(firstCheck)[_holdDiagnostics event:@"buffer_wait" detail:@"waiting_for_forward_buffer"];
  __weak DGFeedCell *weak=self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,80*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
   DGFeedCell *cell=weak;
   if(!cell||cell->_pendingBoostCheck!=ticket)return;
   [cell applyHoldTier:ticket requestedAt:requestedAt];
  });
  return;
 }
 _pendingBoostCheck.reset();
 const BOOL resumePaused=waiting&&_core.state().paused;
 if(waiting){
  if(DGMusicPlayer())DGMusicStop();
  _core.pause(NO,CACurrentMediaTime());
  _pause.hidden=YES;
 }
 [self updateHoldPlaybackRate:resumePaused requestedAt:requestedAt];
 const double applied=*speed;
 __weak DGFeedCell *weak=self;
 dispatch_async(dispatch_get_main_queue(),^{
  DGFeedCell *cell=weak;
  if(!cell||cell->_cleanScreen||!cell->_core.boost.active()||fabs(cell->_core.desiredRate()-applied)>.01)return;
  cell->_speedText.text=[NSString stringWithFormat:@"%.1f× · 上滑换档，松手恢复",applied];
  cell->_speedBadge.hidden=NO;
  if(waiting)[cell->_boostFeedback impactOccurred];
  else DGHaptic();
 });
}
- (void)updateHoldPlaybackRate:(BOOL)resumePaused requestedAt:(CFTimeInterval)requestedAt {
 const double desired=_core.desiredRate();
 if([_holdDiagnostics active])
  [_holdDiagnostics event:@"request" detail:[NSString stringWithFormat:@"target=%.2f gesture_ms=%.1f resume_paused=%d",
    desired,(CACurrentMediaTime()-requestedAt)*1000,resumePaused]];
 if(!_core.state().active||_core.state().paused||!_player||_core.state().dragging||_core.state().seeking){
  if([_holdDiagnostics active])
   [_holdDiagnostics event:@"blocked" detail:[NSString stringWithFormat:@"active=%d paused=%d player=%d dragging=%d seeking=%d",
     _core.state().active,_core.state().paused,_player!=nil,_core.state().dragging,_core.state().seeking]];
  return;
 }
 const auto action=_core.changeRate([self playbackObservation],resumePaused,CACurrentMediaTime());
 if(action==douglass::RateAction::blocked)return;
 if(action==douglass::RateAction::unchanged){[_holdDiagnostics event:@"skipped" detail:@"reason=rate_already_set"];return;}
 if(action==douglass::RateAction::start)[self playCurrentVideo];
 else {
  DGDeferPrerolls();
  // Keep the current item, render layer and audio pitch processor attached.
  [_holdDiagnostics commandRate:desired path:@"in_place"];
  _player.rate=(float)desired;
  [_holdDiagnostics commandReturned];
 }
 if(resumePaused){
  DGFreezeLayer(_musicAvatar.layer,NO);
  [_ambient active:!_core.state().backgroundMode&&!_core.state().appInactive&&!_core.state().pagingMotion];
  [self showLoadingIndicatorIfNeeded];
  [self queueWatchdogAfter:3];
 }
 [self syncDanmakuPlayback];
}
- (void)expandCaption{
 CGFloat width=MAX(80,MIN(self.contentView.bounds.size.width-103,680));
 CGFloat full=ceil([Text(_work.caption)boundingRectWithSize:CGSizeMake(width,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName:_caption.font} context:nil].size.height);
 if(!_captionExpanded&&full>self.contentView.bounds.size.height*.45){DGShowFullCaption(self.presenter,Text(_work.caption));return;}
 _captionExpanded=!_captionExpanded;
 [self setNeedsLayout];
 DGAnimate(.2,^{[self layoutIfNeeded];},nil);
}
- (void)copyCaption:(UILongPressGestureRecognizer*)g {if(g.state==UIGestureRecognizerStateBegan&&!_work.caption.empty())DGConfirmCopy(self.presenter,Text(_work.caption));}
- (void)saveCurrentFrame{
 UIViewController *host=self.presenter;if(!host)return;DGDiagnostic(@"frame.export.begin",[NSString stringWithFormat:@"photo=%d active=%d attached=%d",_work.photo(),_core.state().active,_player.currentItem!=nil]);
 if(_frameExport){DGToast(host,@"正在保存此帧，请稍候");return;}
 CMTime time=kCMTimeInvalid;
 AVAsset *asset=nil;
 const BOOL live=_work.photo();
 if(live){
  if(![self selectedMotionURL].length)return;
  if(_motionPage==_photoIndex)asset=[_galleryMotion displayedFrameAssetAtTime:&time];
  if(!asset){
   UIImage *image=_photoIndex>=0&&_photoIndex<(NSInteger)_images.count?_images[_photoIndex].image:nil;
   if(image)DGSaveImage(host,image);else DGSaveURL(host,[self selectedImageURL],NO);
   return;
  }
 }else{
  if(!_player.currentItem||![self videoReadyForDisplay]){DGToast(host,@"视频画面尚未就绪");return;}
  time=_player.currentTime;
  asset=_player.currentItem.asset;
 }
 if(!CMTIME_IS_NUMERIC(time)){DGToast(host,@"暂时无法读取当前画面");return;}
 const CMTime tolerance=live?CMTimeMake(1,30):kCMTimeZero;
 DGHaptic();DGToast(host,@"正在保存此帧画面…");_frameExport=[[AVAssetImageGenerator alloc]initWithAsset:asset];_frameExport.appliesPreferredTrackTransform=YES;_frameExport.maximumSize=CGSizeMake(2160,2160);_frameExport.requestedTimeToleranceBefore=tolerance;_frameExport.requestedTimeToleranceAfter=tolerance;
 __weak DGFeedCell *weak=self;__weak UIViewController *owner=host;__weak AVAssetImageGenerator *request=_frameExport;
 [_frameExport generateCGImagesAsynchronouslyForTimes:@[[NSValue valueWithCMTime:time]] completionHandler:^(CMTime requested,CGImageRef frame,CMTime actual,AVAssetImageGeneratorResult result,NSError *error){UIImage *image=frame?[UIImage imageWithCGImage:frame]:nil;dispatch_async(dispatch_get_main_queue(),^{DGFeedCell *cell=weak;if(!cell||cell->_frameExport!=request)return;cell->_frameExport=nil;if(image)DGSaveImage(owner,image);else DGToast(owner,@"此帧暂时无法保存，请稍后重试");});}];
}
- (void)saveMusic:(UILongPressGestureRecognizer*)g {if(g.state!=UIGestureRecognizerStateBegan)return;if(_work.music.empty()){DGToast(self.presenter,@"这条作品没有可保存的原声地址");return;}DGSaveAudio(self.presenter,Text(_work.music),_work.musicTitle.empty()?@"作品原声":Text(_work.musicTitle));}
- (void)download:(CGPoint)p {UIViewController *host=self.presenter;if(!host||host.presentedViewController)return;UIAlertController *menu=[UIAlertController alertControllerWithTitle:_work.photo()?@"保存图集":@"保存视频" message:nil preferredStyle:UIAlertControllerStyleActionSheet];if(_work.photo()){NSString *url=Text(_work.images[MIN((std::size_t)MAX(0,_photoIndex),_work.images.size()-1)]);[menu addAction:[UIAlertAction actionWithTitle:@"保存当前图片" style:UIAlertActionStyleDefault handler:^(UIAlertAction*a){DGSavePhotoBatch(host,@[url],@[[self selectedMotionURL]]);}]];NSMutableArray *urls=[NSMutableArray array];for(const auto &u:_work.images)[urls addObject:Text(u)];if(urls.count>1)[menu addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"保存全部 %lu 张图片",(unsigned long)urls.count] style:UIAlertActionStyleDefault handler:^(UIAlertAction*a){NSMutableArray *motions=[NSMutableArray array];for(const auto &motion:self->_work.imageMotions)[motions addObject:Text(motion)];DGSavePhotoBatch(host,urls,motions);}]];}else{NSString *url=Text(_work.play);[menu addAction:[UIAlertAction actionWithTitle:@"保存视频到相册" style:UIAlertActionStyleDefault handler:^(UIAlertAction*a){DGSaveURL(host,url,YES);}]];}[menu addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];menu.popoverPresentationController.sourceView=self.contentView;menu.popoverPresentationController.sourceRect=CGRectMake(p.x,p.y,1,1);[host presentViewController:menu animated:YES completion:nil];}
- (NSString *)selectedImageURL{return _work.images.empty()?@"":Text(_work.images[MIN((std::size_t)MAX(0,_photoIndex),_work.images.size()-1)]);}
- (NSString *)selectedMotionURL {
 return [self motionURLAtPage:_photoIndex];
}
- (NSString *)motionURLAtPage:(NSInteger)page {
 return page>=0&&(std::size_t)page<_work.imageMotions.size()?Text(_work.imageMotions[page]):@"";
}
- (void)stopGalleryMotion {
 [_galleryMotion stop];
 [_adjacentGalleryMotion stop];
 _motionPage=NSNotFound;
 _galleryLive.enabled=YES;
}
- (void)playGalleryMotion {
 NSString *url=[self selectedMotionURL];
 if(!_core.allows(douglass::PlayerTask::live,[self playbackObservation])||_galleryLiveGlass.hidden||_galleryMotion.playing||!url.length||_photoIndex<0||_photoIndex>=(NSInteger)_images.count)return;
 if(_core.state().paused){_core.pause(NO,CACurrentMediaTime());_pause.hidden=YES;[_musicPlayer playImmediatelyAtRate:1];[self watchPhotoSound:++_galleryAudioWatch];}
 _motionPage=_photoIndex;
 _galleryAutoMotionPage=_photoIndex;
 _galleryLive.enabled=NO;
 __weak DGFeedCell *weak=self;
 [_galleryMotion playURL:url inImage:_images[_photoIndex] completion:^(BOOL success){
  DGFeedCell *cell=weak;if(!cell)return;
  cell->_motionPage=NSNotFound;
  cell->_galleryLive.enabled=YES;
  if(!success)DGToast(cell.presenter,@"实况加载失败");
 }];
}
- (void)startGalleryMotionIfNeeded {
 if(_core.state().paused||_galleryLiveGlass.hidden||_galleryAutoMotionPage==_photoIndex||!self.window||_photos.dragging||_photos.tracking)return;
 const CGFloat width=_photos.bounds.size.width;
 if(width<=0||fabs(_photos.contentOffset.x/width-_photoIndex)>.18)return;
 [self playGalleryMotion];
}
- (void)prepareGalleryMotionAtPage:(NSInteger)page {
 if(!_core.state().active||_core.state().appInactive||_core.state().backgroundMode||_compact||_cleanScreen||_photoNavigator.browsing||page==_photoIndex)return;
 NSString *url=[self motionURLAtPage:page];
 if(url.length&&![_galleryMotion isPreparedForURL:url])[_adjacentGalleryMotion prepareURL:url];
}
- (void)comments {if(self.commentsAction)self.commentsAction();}
- (void)profile {if(self.profileAction)self.profileAction();}
- (void)music {if(self.musicAction)self.musicAction();}
- (void)fill {DGHaptic();BOOL enabled=!DGBackgroundAudioEnabled();[NSUserDefaults.standardUserDefaults setBool:enabled forKey:@"douglass.backgroundAudio"];[NSNotificationCenter.defaultCenter postNotificationName:@"DouGlassSettingsChanged" object:nil];DGToast(self.presenter,enabled?@"已开启后台音频播放":@"已关闭后台音频播放");}
- (void)updateCleanShortcut {
 const BOOL enabled=[NSUserDefaults.standardUserDefaults boolForKey:DGCleanShortcutKey];
 if(_cleanShortcutHold.enabled!=enabled)_cleanShortcutHold.enabled=enabled;
 NSString *symbol=enabled?(_cleanScreen?@"rectangle.expand.vertical":@"circle.dotted.circle"):@"ellipsis";
 UIImageSymbolConfiguration *size=[UIImageSymbolConfiguration configurationWithPointSize:21 weight:UIImageSymbolWeightMedium];
 [_moreButton setImage:[UIImage systemImageNamed:symbol withConfiguration:size] forState:UIControlStateNormal];
 _moreButton.accessibilityLabel=enabled?(_cleanScreen?@"恢复界面":@"一键清屏"):@"更多选项";
 _moreButton.accessibilityHint=enabled?@"长按打开更多设置":nil;
 _moreButton.accessibilityCustomActions=enabled?@[_openMoreAccessibilityAction]:nil;
}
- (BOOL)openMoreFromCleanShortcut {
 if(!_cleanShortcutHold.enabled||!self.moreAction||_moreGlass.hidden)return NO;
 DGHaptic();
 self.moreAction();
 return YES;
}
- (void)holdCleanShortcut:(UILongPressGestureRecognizer *)gesture {
 if(gesture.state==UIGestureRecognizerStateBegan)[self openMoreFromCleanShortcut];
}
- (void)more {
 if(_cleanShortcutHold.enabled){
  if(self.cleanScreenAction)self.cleanScreenAction();
  return;
 }
 if(self.moreAction)self.moreAction();
 else [self download:CGPointMake(self.contentView.bounds.size.width-40,self.contentView.bounds.size.height-140)];
}
- (void)like {[self write:@"digg" add:!_work.liked];}
- (void)collect {[self write:@"favorite" add:!_work.collected];}
- (void)doubleLike:(UITapGestureRecognizer*)g {
 if(_cleanScreen)return;
 if(_cleanScreen)return;CGPoint point=[g locationInView:self.contentView];CGFloat angle=(arc4random_uniform(2)?1:-1)*(.16+arc4random_uniform(25)/100.);UIImageView *heart=[[UIImageView alloc]initWithImage:[UIImage systemImageNamed:@"heart.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:106 weight:UIImageSymbolWeightBold]]];heart.tintColor=[UIColor colorWithRed:1 green:.16 blue:.34 alpha:1];heart.bounds=CGRectMake(0,0,116,116);heart.center=point;heart.userInteractionEnabled=NO;heart.layer.shadowColor=UIColor.blackColor.CGColor;heart.layer.shadowOpacity=.15;heart.layer.shadowRadius=8;heart.transform=CGAffineTransformConcat(CGAffineTransformMakeRotation(angle),CGAffineTransformMakeScale(.25,.25));heart.alpha=0;[self.contentView addSubview:heart];
 DGAnimate(.22,^{heart.alpha=1;heart.transform=CGAffineTransformMakeRotation(angle);},^(BOOL done){dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(DGDuration(.15)*NSEC_PER_SEC)),dispatch_get_main_queue(),^{DGAnimate(.42,^{heart.alpha=0;heart.center=CGPointMake(point.x,point.y-75);heart.transform=CGAffineTransformConcat(CGAffineTransformMakeRotation(angle*.6),CGAffineTransformMakeScale(1.4,1.4));},^(BOOL done){[heart removeFromSuperview];});});});
 if(!_work.liked)[self write:@"digg" add:YES];else [[[UIImpactFeedbackGenerator alloc]initWithStyle:UIImpactFeedbackStyleLight]impactOccurred];
}
- (void)interactionChanged:(NSNotification *)note {
 NSDictionary *state=note.userInfo;if(String(state[@"id"])!=_work.id)return;_work.liked=[state[@"liked"]boolValue];_work.collected=[state[@"collected"]boolValue];_work.likes=Number(state[@"likes"]);_work.collects=Number(state[@"collects"]);[self labels];_likeButton.alpha=[state[@"pendingLike"]boolValue]?.75:1;_collectButton.alpha=[state[@"pendingCollect"]boolValue]?.75:1;
}
- (void)write:(NSString*)operation add:(BOOL)add {
 if(!self.bridge)return;DGOptimisticAction(self.bridge,self.presenter,@{@"id":Text(_work.id),@"liked":@(_work.liked),@"collected":@(_work.collected),@"likes":@(_work.likes),@"collects":@(_work.collects)},operation,add);
 UIButton *button=[operation isEqualToString:@"digg"]?_likeButton:_collectButton;[UIView animateWithDuration:.1 animations:^{button.transform=CGAffineTransformMakeScale(1.2,1.2);} completion:^(BOOL done){[UIView animateWithDuration:.18 animations:^{button.transform=CGAffineTransformIdentity;}];}];
}
- (void)refreshPhotoBrowse{
 UIImage *ready=_photoIndex>=0&&_photoIndex<(NSInteger)_images.count?_images[_photoIndex].image:nil;
 _photoBrowse.image=ready?:[_photoNavigator selectedThumbnail];
}
- (void)loadPhotos {
 if(_photos.bounds.size.width<=0||!_images.count)return;
 NSInteger page=MAX(0,MIN((NSInteger)_images.count-1,(NSInteger)llround(_photos.contentOffset.x/_photos.bounds.size.width)));
 if(page!=_photoIndex){
  _galleryAutoMotionPage=NSNotFound;
  [_galleryMotion stop];_motionPage=NSNotFound;_galleryLive.enabled=YES;
  if([_adjacentGalleryMotion isPreparedForURL:[self motionURLAtPage:page]]){
   DGImageMotion *previous=_galleryMotion;
   _galleryMotion=_adjacentGalleryMotion;
   _adjacentGalleryMotion=previous;
  } else [_adjacentGalleryMotion stop];
 }
 _photoIndex=page;
 if(_motionPage!=NSNotFound&&(_motionPage!=page||_photoNavigator.browsing))[self stopGalleryMotion];
 _galleryLiveGlass.hidden=!_core.state().active||_compact||_cleanScreen||_photoNavigator.browsing||![self selectedMotionURL].length;
 for(NSUInteger i=0;i<_images.count;i++)if(labs((long)i-page)>1)[_images[i] remote:@""];
 [_photoNavigator page:page];
 if(_core.state().active&&!_core.state().backgroundMode)[_ambient item:nil imageView:_images[page]];
 for(NSInteger i=MAX(0,page-1);i<=MIN((NSInteger)_images.count-1,page+1);++i)[_images[i] remote:Text(_work.images[i])];
 _photoCount.text=[NSString stringWithFormat:@"图文 %ld/%lu",(long)page+1,(unsigned long)_images.count];
 if(!_galleryLiveGlass.hidden&&!_galleryMotion.playing)[_galleryMotion prepareURL:[self selectedMotionURL]];
 [self startGalleryMotionIfNeeded];
 if(!_core.state().pagingMotion&&!_photos.dragging&&!_photos.decelerating&&!_photos.tracking){
  const NSInteger adjacent=[self motionURLAtPage:page+1].length?page+1:page-1;
  [self prepareGalleryMotionAtPage:adjacent];
 }
}
- (void)scrollViewDidScroll:(UIScrollView *)scroll {
 if(scroll!=_photos||_photos.bounds.size.width<=0||!_images.count)return;
 const auto page=std::clamp((NSInteger)llround(_photos.contentOffset.x/_photos.bounds.size.width),(NSInteger)0,(NSInteger)_images.count-1);
 if(page!=_photoIndex)[self loadPhotos];
 else [self startGalleryMotionIfNeeded];
}
- (void)scrollViewWillEndDragging:(UIScrollView *)scroll withVelocity:(CGPoint)velocity targetContentOffset:(inout CGPoint *)target {
 if(scroll!=_photos||!target||!_images.count||scroll.bounds.size.width<=0)return;
 CGFloat width=scroll.bounds.size.width;
 NSInteger index=std::clamp((NSInteger)llround(target->x/width),(NSInteger)0,(NSInteger)_images.count-1);
 *target=CGPointMake(index*width,0);
 [self prepareGalleryMotionAtPage:index];
}
- (void)settlePhotoPage {
 if(!_work.photo()||!_images.count||_photos.bounds.size.width<=0)return;
 CGFloat width=_photos.bounds.size.width;
 NSInteger index=std::clamp((NSInteger)llround(_photos.contentOffset.x/width),(NSInteger)0,(NSInteger)_images.count-1);
 [_photos setContentOffset:CGPointMake(index*width,0) animated:NO];
 [self loadPhotos];
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scroll {if(scroll==_photos)[self settlePhotoPage];}
- (void)scrollViewDidEndDragging:(UIScrollView *)scroll willDecelerate:(BOOL)decelerate {if(scroll==_photos&&!decelerate)[self settlePhotoPage];}
- (void)cacheFrame:(UIImage *)frame key:(NSNumber *)key{if(!frame)return;[_frameCache setObject:frame forKey:key cost:CGImageGetBytesPerRow(frame.CGImage)*CGImageGetHeight(frame.CGImage)];_core.preview.remember(key.longLongValue);}
- (UIImage *)closestFrame:(double)seconds{for(auto key:_core.preview.nearest(seconds)){UIImage *frame=[_frameCache objectForKey:@(key)];if(frame)return frame;}return nil;}
- (void)seekStart {
 if(!_core.beginScrub(_player!=nil,_prepared.needsBeginning))return;
 ++_restartToken;_core.preview.cancel();[_generator cancelAllCGImageGeneration];_core.drag(YES);_previewImage.image=nil;_previewGlass.hidden=YES;_core.preview.released();
}
- (void)preparePreview {
 if(!_generator&&_player.currentItem.asset){_generator=[[AVAssetImageGenerator alloc]initWithAsset:_player.currentItem.asset];_generator.appliesPreferredTrackTransform=YES;_generator.maximumSize=CGSizeMake(360,480);_generator.requestedTimeToleranceBefore=CMTimeMakeWithSeconds(.12,600);_generator.requestedTimeToleranceAfter=CMTimeMakeWithSeconds(.12,600);}
}
- (void)seekChange {
 if(!_core.state().dragging||_compact||!((DGTimeline *)_slider).scrubbing)return;_previewGlass.hidden=NO;double duration=CMTimeGetSeconds(_player.currentItem.duration);if(!std::isfinite(duration)||duration<=0)duration=_work.duration;if(duration<=0)return;_core.preview.target(_slider.value*duration);_previewTime.text=[NSString stringWithFormat:@"%@ / %@",TimeLabel(_core.preview.target()),TimeLabel(duration)];NSNumber *key=@(llround(_core.preview.target()*2));UIImage *cached=[_frameCache objectForKey:key];if(cached){_previewImage.image=cached;_previewTime.text=[NSString stringWithFormat:@"%@ / %@",TimeLabel(_core.preview.target()),TimeLabel(duration)];}else if([self closestFrame:_core.preview.target()])_previewImage.image=[self closestFrame:_core.preview.target()];else if(!_previewImage.image)_previewTime.text=[NSString stringWithFormat:@"%@ · 正在取帧",TimeLabel(_core.preview.target())];[self setNeedsLayout];[self requestPreview];
}
- (void)requestPreview {
 if(!_core.state().dragging||_core.preview.busy()||!_player.currentItem)return;
 [self preparePreview];if(!_generator)return;_core.preview.busy(true);double wanted=_core.preview.target();
 NSUInteger generation=_generation,request=_core.preview.revision();__weak DGFeedCell *weak=self;
 // The thumbnail decoder is independent from the player shown on screen.
 [_generator generateCGImagesAsynchronouslyForTimes:@[[NSValue valueWithCMTime:CMTimeMakeWithSeconds(wanted,600)]] completionHandler:^(CMTime requested,CGImageRef image,CMTime actual,AVAssetImageGeneratorResult result,NSError *error){
  UIImage *frame=image?[UIImage imageWithCGImage:image]:nil;
  dispatch_async(dispatch_get_main_queue(),^{DGFeedCell *cell=weak;if(!cell||generation!=cell->_generation||request!=cell->_core.preview.revision())return;
   cell->_core.preview.released();[cell cacheFrame:frame key:@(llround(wanted*2))];
   if(!cell->_core.state().dragging)return;
   if(frame&&cell->_core.preview.publish(wanted))cell->_previewImage.image=frame;
   if(cell->_core.preview.refresh(wanted))[cell requestPreview];
   else if(!frame&&!cell->_previewImage.image)cell->_previewTime.text=[NSString stringWithFormat:@"%@ · 暂未取得缩略图",TimeLabel(wanted)];
  });
 }];
}
- (void)finishScrubAt:(double)seconds {
 const BOOL seeking=_core.finishScrub(seconds,_player!=nil,CACurrentMediaTime());_previewGlass.hidden=YES;_core.preview.cancel();_core.preview.released();[_generator cancelAllCGImageGeneration];
 if(!seeking){[self playCurrentVideo];return;}
 [_player pause];
 [_videoDecoder active:NO];
 [_slider stopFollowing];
 _core.start.suspend();
 [self syncDanmakuPlayback];
 [self cancelLoadingIndicator];
 _slider.userInteractionEnabled=NO;
 DGReleaseVideoFrameCache(_observedItem);
 const NSUInteger request=++_restartToken;
 __weak DGFeedCell *weak=self;__weak AVPlayer *weakPlayer=_player;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,180*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
  DGFeedCell *cell=weak;
  if(!cell||request!=cell->_restartToken||!cell->_core.state().seeking)return;
  const auto &state=cell->_core.state();
  if(state.active&&!state.appInactive&&!state.backgroundMode&&!state.pagingMotion){
   cell->_pause.hidden=YES;
   [cell->_loadingSpinner startAnimating];
  }
 });
 [_player seekToTime:CMTimeMakeWithSeconds(seconds,600) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished){
  dispatch_async(dispatch_get_main_queue(),^{[weak completeScrubRequest:request player:weakPlayer finished:finished];});
 }];
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,12*NSEC_PER_SEC),dispatch_get_main_queue(),^{
  DGFeedCell *cell=weak;
  if(!cell||request!=cell->_restartToken||!cell->_core.state().seeking)return;
  [cell->_observedItem cancelPendingSeeks];
  [cell completeScrubRequest:request player:weakPlayer finished:NO];
 });
}
- (void)completeScrubRequest:(NSUInteger)request player:(AVPlayer *)player finished:(BOOL)finished {
 if(!player||player!=_player||request!=_restartToken||!_core.state().seeking)return;
 ++_restartToken;
 const double position=CMTimeGetSeconds(player.currentTime);
 const double duration=CMTimeGetSeconds(player.currentItem.duration);
 const CFTimeInterval now=CACurrentMediaTime();
 _core.completedSeek(position,now);
 _slider.userInteractionEnabled=YES;
 [self cancelLoadingIndicator];
 _pause.hidden=!_core.state().paused;
 if(std::isfinite(position)&&std::isfinite(duration)&&duration>0)_slider.value=position/duration;
 if(std::isfinite(position)&&position>=0){
  _shownElapsed=(long)position;
  _elapsed.text=TimeLabel(position);
 }
 if(!finished&&_core.state().active&&!_core.state().appInactive&&!_core.state().backgroundMode&&
    !_core.state().pagingMotion&&self.window)DGToast(self.presenter,@"进度跳转失败，可再次拖动");
 [self applyPendingPlaybackQuality];
 [_videoDecoder reset];
 if(_core.state().active)[self prepareVideoDecoder];
 [self playCurrentVideo];
}
- (void)seekCancel{
 if(!_core.state().dragging)return;
 _core.drag(NO);_core.seek(NO);_previewGlass.hidden=YES;_core.preview.cancel();_core.preview.released();[_generator cancelAllCGImageGeneration];
 double duration=CMTimeGetSeconds(_player.currentItem.duration),position=CMTimeGetSeconds(_player.currentTime);if(std::isfinite(duration)&&duration>0&&std::isfinite(position))_slider.value=position/duration;
 _core.touchProgress(CACurrentMediaTime());[self applyPendingPlaybackQuality];[self playCurrentVideo];
}
- (void)seekEnd {
 if(!_core.state().dragging)return;
 double duration=CMTimeGetSeconds(_player.currentItem.duration);if(!std::isfinite(duration)||duration<=0)duration=_work.duration;
 _danmakuTimeline.clearEmitted();[_danmaku.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
 [self finishScrubAt:std::isfinite(duration)&&duration>0?_slider.value*duration:NAN];
}
- (void)settingsChanged {[self updatePlaybackControlsGlass];[self updateCleanShortcut];_fill=[NSUserDefaults.standardUserDefaults boolForKey:@"douglass.fillPortrait"];[self applyVideoGravity];[self configurePiP];[self setNeedsLayout];[self emojiReady];BOOL state=DGBackgroundAudioEnabled();if(_backgroundSoundState!=state){_backgroundSoundState=state;[UIView transitionWithView:_fillButton duration:.25 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{[self->_fillButton setImage:[UIImage systemImageNamed:state?@"headphones.circle.fill":@"headphones"] forState:UIControlStateNormal];} completion:nil];[UIView animateWithDuration:.12 animations:^{self->_fillButton.transform=CGAffineTransformMakeScale(1.15,1.15);} completion:^(BOOL done){[UIView animateWithDuration:.18 animations:^{self->_fillButton.transform=CGAffineTransformIdentity;}];}];}else [_fillButton setImage:[UIImage systemImageNamed:state?@"headphones.circle.fill":@"headphones"] forState:UIControlStateNormal];id enabled=[NSUserDefaults.standardUserDefaults objectForKey:@"douglass.danmaku"];_danmaku.hidden=_cleanScreen||(enabled&&![enabled boolValue]);if(_danmaku.hidden)[_danmaku.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];if(_core.state().active&&!_core.state().paused&&!_core.boost.active()){if(fabs(_player.rate-_core.state().rate)>.01&&_player.rate>0)_player.rate=_core.state().rate;if(fabs(_musicPlayer.rate-_core.state().rate)>.01&&_musicPlayer.rate>0)_musicPlayer.rate=_core.state().rate;}}
- (void)updatePlaybackControlsGlass {
    NSNumber *preference=[NSUserDefaults.standardUserDefaults objectForKey:DGPlaybackControlsGlassKey];
    const BOOL enabled=!preference||preference.boolValue;
    if(!_playbackControlsEffect)_playbackControlsEffect=_rail.effect;
    for(UIVisualEffectView *surface in @[_rail,_moreGlass]){
        if(enabled){
            if(!surface.effect){
                surface.effect=_playbackControlsEffect;
                DGStyleGlass(surface,NO);
            }
        }else if(surface.effect){
            surface.effect=nil;
            DGUnstyleGlass(surface);
        }
    }
}
- (void)copyDanmaku:(UITapGestureRecognizer *)gesture{if(gesture.state!=UIGestureRecognizerStateRecognized)return;NSString *text=_tappedDanmaku;_tappedDanmaku=nil;if(text.length)DGConfirmTextCopy(self.presenter,text,@"复制这条弹幕？",@"弹幕已复制");}
- (void)emojiReady{for(DGDanmakuLabel *label in _danmaku.subviews){DGRenderDanmaku(label,label.plain,label.emoticons);[label refreshAppearance];}[self syncDanmakuPlayback];}
- (void)syncDanmakuPlayback{
 const auto observed=[self playbackObservation];
 [self syncDanmakuPlaybackWithActivity:observed.activity rate:observed.currentRate];
}
- (void)syncDanmakuPlaybackWithActivity:(douglass::PlaybackActivity)activity rate:(double)rate {
 double speed=_core.danmakuRate(activity,rate);
 DGSetLayerPlaybackRate(_danmaku.layer,speed);
 [_danmaku adaptive:[NSUserDefaults.standardUserDefaults boolForKey:@"douglass.danmaku.adaptive"] playing:speed>0];
}
- (void)updateDanmaku:(double)seconds {
 if(_danmaku.hidden||_work.photo()||!self.bridge)return;
 if(const auto requested=_danmakuTimeline.requestWindow(seconds)){
  const auto window=*requested;
  NSUInteger generation=_generation;
  __weak DGFeedCell *weak=self;
  [self.bridge request:@"danmaku" parameters:@{@"id":Text(_work.id),@"from":@(window*30000),@"to":@((window+1)*30000),
     @"duration":@(MAX(30000.,_work.duration*1000))} completion:^(NSDictionary *result,NSString *error){
   DGFeedCell *cell=weak;
   if(!cell||generation!=cell->_generation)return;
   NSMutableArray *payload=[NSMutableArray array];
   std::vector<douglass::DanmakuSample> samples;
   for(id row in (error?@[]:Array(result[@"items"]))){
    if(![row isKindOfClass:NSDictionary.class])continue;
    id text=row[@"text"],offset=row[@"offset"];
    const bool hasText=[text isKindOfClass:NSString.class]&&[text length]>0;
    const double when=[offset respondsToSelector:@selector(doubleValue)]?[offset doubleValue]:0;
    samples.push_back({when,String(row[@"id"]),hasText});
    [payload addObject:row];
   }
   if(cell->_danmakuTimeline.acceptWindow(window,samples))cell->_danmakuItems=payload;
  }];
 }
 if(!_danmakuTimeline.ready(seconds))return;
 double font=[NSUserDefaults.standardUserDefaults doubleForKey:@"douglass.danmaku.size"];
 if(font<12||font>28)font=14;
 const auto lanes=(std::size_t)MAX(1,(NSInteger)(_danmaku.bounds.size.height/(font+12)));
 const CGFloat area=_danmaku.bounds.size.width;
 const CFTimeInterval now=[_danmaku.layer convertTime:CACurrentMediaTime() fromLayer:nil];
 std::vector<unsigned char> occupied(lanes,0);
 for(DGDanmakuLabel *label in _danmaku.subviews){
  if(label.tag<0||(std::size_t)label.tag>=lanes)continue;
  CALayer *presentation=label.layer.presentationLayer;
  CGRect frame=presentation?presentation.frame:label.frame;
  if(douglass::danmakuBlocksLane(now-label.born,CGRectGetMaxX(frame),area))occupied[label.tag]=1;
 }
 for(const auto &placement:_danmakuTimeline.place(seconds,occupied)){
  NSDictionary *row=_danmakuItems[placement.row];
  DGDanmakuLabel *label=[DGDanmakuLabel new];
  label.plain=row[@"text"];
  label.emoticons=Array(row[@"emoticons"]);
  DGRenderDanmaku(label,label.plain,label.emoticons);
  label.tag=placement.lane;
  label.born=now;
  [label sizeToFit];
  const CGFloat width=MIN(900,label.bounds.size.width);
  label.frame=CGRectMake(area,placement.lane*(font+12),width,font+8);
  [_danmaku addSubview:label];
  [UIView animateWithDuration:douglass::danmakuDuration(width,area) delay:0
     options:UIViewAnimationOptionCurveLinear|UIViewAnimationOptionAllowUserInteraction animations:^{
      label.frame=CGRectOffset(label.frame,-area-width,0);
     } completion:^(BOOL done){[label removeFromSuperview];}];
 }
}
- (void)dealloc {_core.activate(NO);DGUpdateGalleryWake();[_playerLayer removeObserver:self forKeyPath:@"readyForDisplay"];[NSNotificationCenter.defaultCenter removeObserver:self];[self unlock];[self detach];}
@end
CGFloat DGFeedNotificationTop(UIViewController *host){
 CGFloat top=0;for(DGFeedCell *cell in MediaCells().allObjects)if(cell.presenter==host)top=MAX(top,[cell notificationTopInView:host.view]);return top;
}


void DGSaveCurrentFrame(UIViewController *host){for(DGFeedCell *cell in MediaCells().allObjects)if((cell.presenter==host||cell.presenter.navigationController==host)&&cell.window&&[cell isPlaybackActive]){[cell saveCurrentFrame];return;}DGToast(host,@"没有正在显示的作品画面");}
