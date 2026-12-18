#import "DGCommon.h"
#import "DGAnimation.h"
#import "DGDiagnostics.h"
#import "DGImageMotion.h"
#import <objc/runtime.h>
#include "InteractionState.hpp"
#include "ContrastMap.hpp"

static CGFloat DGScaledImageCorner(CGRect rect, CGFloat fraction) {
 return MIN(CGRectGetWidth(rect),CGRectGetHeight(rect))*fraction;
}

@interface DGPreviewBitmap:DGImage
@property(nonatomic) CGFloat cornerFraction;
@property(nonatomic,copy) CALayerCornerCurve sourceCornerCurve;
@property(nonatomic) CACornerMask sourceMaskedCorners;
@end

@implementation DGPreviewBitmap{
 CALayer *_imageClip;
}
- (void)layoutSubviews {
 [super layoutSubviews];
 [self updateImageClip];
}
- (void)setImage:(UIImage *)image {
 [super setImage:image];
 [self updateImageClip];
}
- (void)updateImageClip {
 if(self.cornerFraction<=0||!self.image||CGRectIsEmpty(self.bounds)){
  if(_imageClip)self.layer.mask=nil;
  return;
 }
 const auto fit=douglass::fittedMedia(self.image.size.width,self.image.size.height,
  {CGRectGetMinX(self.bounds),CGRectGetMinY(self.bounds),CGRectGetWidth(self.bounds),CGRectGetHeight(self.bounds)},false);
 const CGRect rect=CGRectMake(fit.x,fit.y,fit.width,fit.height);
 if(!_imageClip){
  _imageClip=[CALayer layer];
  _imageClip.backgroundColor=UIColor.blackColor.CGColor;
  _imageClip.cornerCurve=self.sourceCornerCurve;
  _imageClip.maskedCorners=self.sourceMaskedCorners;
 }
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 _imageClip.frame=rect;
 _imageClip.cornerRadius=DGScaledImageCorner(rect,self.cornerFraction);
 if(self.layer.mask!=_imageClip)self.layer.mask=_imageClip;
 [CATransaction commit];
}
@end

@interface DGImagePreview:UIViewController<UIScrollViewDelegate,UIGestureRecognizerDelegate,UIAdaptivePresentationControllerDelegate>
@property(nonatomic,copy) NSString *url;
@property(nonatomic,copy) NSString *motionURL;
@property(nonatomic,copy) NSString *stillMotionURL;
@property(nonatomic) BOOL gif;
@property(nonatomic,strong) UIImage *initialImage;
@property(nonatomic,strong) UIView *backgroundSnapshot;
@property(nonatomic,weak) UIImageView *source;
@property(nonatomic,weak) UIImageView *originalSource;
@property(nonatomic,strong) UIImageView *transitionSource;
@property(nonatomic) CGFloat sourceOriginalAlpha;
@property(nonatomic) CGFloat sourceCornerRadius,sourceCornerFraction;
@property(nonatomic,copy) CALayerCornerCurve sourceCornerCurve;
@property(nonatomic) CACornerMask sourceMaskedCorners;
@property(nonatomic,strong) CALayer *sourceOriginalMask;
@property(nonatomic) BOOL inlinePreview;
@property(nonatomic,copy) dispatch_block_t finished;
@property(nonatomic,weak) UIViewController *reader;
- (void)closeFromGesture:(BOOL)fromGesture;
@end
@interface DGInlinePreviewView : UIView
@property(nonatomic) BOOL closing;
@end
@implementation DGInlinePreviewView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
 return self.closing?nil:[super hitTest:point withEvent:event];
}
@end

@implementation DGImagePreview{
 UIScrollView *_scroll;DGPreviewBitmap *_image;UIVisualEffectView *_backdropBlur;UIButton *_close,*_save;UIView *_backdrop,*_closeChrome,*_saveChrome;
 BOOL _closing,_completed;CGSize _layoutSize;
 DGImageMotion *_motion;
 AVAssetImageGenerator *_motionPoster;
 UIVisualEffectView *_liveGlass;
 UIButton *_live;
 UIViewPropertyAnimator *_mediaAnimator,*_openingBackdrop,*_dragBackdrop,*_returnAnimator;
 CGAffineTransform _dragStartTransform;
 CGFloat _dragStartProgress;
 BOOL _dragBackdropOpens;
 BOOL _returnMediaDone,_returnBackdropDone;
 UIPanGestureRecognizer *_dismissPan;
 UIView *_returnCrop;
}
static const void *DGInlinePreviewKey=&DGInlinePreviewKey;
- (void)loadView{
 if(self.inlinePreview)self.view=[DGInlinePreviewView new];
 else [super loadView];
}
- (void)viewDidLoad{
 [super viewDidLoad];self.view.backgroundColor=self.inlinePreview?UIColor.clearColor:UIColor.blackColor;
 // Blur the live reader so scrolling can resume as soon as the return begins.
 _backdrop=[UIView new];_backdrop.clipsToBounds=YES;_backdrop.userInteractionEnabled=NO;[self.view addSubview:_backdrop];
 if(self.backgroundSnapshot)[_backdrop addSubview:self.backgroundSnapshot];
 _backdropBlur=[[UIVisualEffectView alloc]initWithEffect:nil];
 _backdropBlur.userInteractionEnabled=NO;
 [_backdrop addSubview:_backdropBlur];
 _scroll=[[UIScrollView alloc]initWithFrame:self.view.bounds];_scroll.delegate=self;_scroll.minimumZoomScale=1;_scroll.maximumZoomScale=4;_scroll.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentNever;_scroll.showsHorizontalScrollIndicator=NO;_scroll.showsVerticalScrollIndicator=NO;_scroll.alwaysBounceVertical=NO;_scroll.alwaysBounceHorizontal=NO;[self.view addSubview:_scroll];
 _image=[DGPreviewBitmap new];_image.cornerFraction=self.sourceCornerFraction;
 _image.sourceCornerCurve=self.sourceCornerCurve;_image.sourceMaskedCorners=self.sourceMaskedCorners;
 _image.animatedPlayback=YES;_image.maximumPixelSize=1600;_image.contentMode=UIViewContentModeScaleAspectFit;_image.showsLoadingIndicator=YES;_image.placeholderImage=self.initialImage;_image.image=self.initialImage;_image.accessibilityLabel=@"图片或表情包预览";_image.userInteractionEnabled=YES;[_scroll addSubview:_image];
 __weak DGImagePreview *weakImageOwner=self;
 _image.imageReady=^(UIImage *image){
  DGImagePreview *page=weakImageOwner;
  if(!page)return;
  page.initialImage=nil;
  page->_image.placeholderImage=nil;
 };
 UITapGestureRecognizer *doubleTap=[[UITapGestureRecognizer alloc]initWithTarget:self action:@selector(doubleTap:)];doubleTap.numberOfTapsRequired=2;[_image addGestureRecognizer:doubleTap];
 UITapGestureRecognizer *background=[[UITapGestureRecognizer alloc]initWithTarget:self action:@selector(close)];background.delegate=self;[_scroll addGestureRecognizer:background];
 if(self.inlinePreview){
  _dismissPan=[[UIPanGestureRecognizer alloc]initWithTarget:self action:@selector(dragPreview:)];
  _dismissPan.maximumNumberOfTouches=1;
  _dismissPan.delegate=self;
  [self.view addGestureRecognizer:_dismissPan];
  [_scroll.panGestureRecognizer requireGestureRecognizerToFail:_dismissPan];
 }else{
  UISwipeGestureRecognizer *swipe=[[UISwipeGestureRecognizer alloc]initWithTarget:self action:@selector(close)];
  swipe.direction=UISwipeGestureRecognizerDirectionDown;
  swipe.delegate=self;
  [self.view addGestureRecognizer:swipe];
 }
 _close=Symbol(@"xmark",self,@selector(close));_close.accessibilityLabel=@"返回评论原位置";
 _save=Symbol(@"square.and.arrow.down",self,@selector(save));_save.accessibilityLabel=@"保存图片或表情包";
 _closeChrome=[self chromeForButton:_close];_saveChrome=[self chromeForButton:_save];
 if(self.motionURL.length){
  _motion=[DGImageMotion new];_motion.source=@"comment";_liveGlass=Glass(21);
  _live=[UIButton buttonWithType:UIButtonTypeSystem];
  [_live setTitle:@"实况" forState:UIControlStateNormal];_live.tintColor=UIColor.whiteColor;
  [_live setImage:[UIImage systemImageNamed:@"livephoto"] forState:UIControlStateNormal];
  _live.accessibilityLabel=@"重播实况";
  [_live addTarget:self action:@selector(playMotion) forControlEvents:UIControlEventTouchUpInside];
  [_liveGlass.contentView addSubview:_live];[self.view addSubview:_liveGlass];
  UILongPressGestureRecognizer *replay=[[UILongPressGestureRecognizer alloc]initWithTarget:self action:@selector(holdMotion:)];
  replay.minimumPressDuration=.28;[_image addGestureRecognizer:replay];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(stopMotion) name:UIApplicationWillResignActiveNotification object:nil];
 }
 if(!self.inlinePreview&&![self.url isEqualToString:self.motionURL])[_image remote:self.url];
 DGDiagnostic(@"image.preview.open",[NSString stringWithFormat:@"initial=%d gif=%d live=%d",self.initialImage!=nil,self.gif,self.motionURL.length>0]);
}
- (UIView *)chromeForButton:(UIButton *)button {
 UIView *chrome;
 if(self.inlinePreview){
  // Avoid a second backdrop sampler over the full-screen blur during the transition.
  chrome=[UIView new];
  chrome.backgroundColor=[UIColor colorWithWhite:.12 alpha:.44];
  chrome.layer.cornerRadius=23;
  chrome.layer.borderWidth=.5;
  chrome.layer.borderColor=[UIColor colorWithWhite:1 alpha:.28].CGColor;
  chrome.alpha=0;
  button.tintColor=UIColor.whiteColor;
  [chrome addSubview:button];
 }else{
  UIVisualEffectView *glass=Glass(23);
  [glass.contentView addSubview:button];
  chrome=glass;
 }
 [self.view addSubview:chrome];
 return chrome;
}
- (void)viewDidLayoutSubviews{
 [super viewDidLayoutSubviews];CGSize size=self.view.bounds.size;
 _scroll.bounds=(CGRect){_scroll.bounds.origin,size};
 _scroll.center=CGPointMake(size.width/2,size.height/2);
 _backdrop.frame=self.view.bounds;
 self.backgroundSnapshot.bounds=_backdrop.bounds;
 self.backgroundSnapshot.center=CGPointMake(CGRectGetMidX(_backdrop.bounds),CGRectGetMidY(_backdrop.bounds));
 _backdropBlur.frame=self.inlinePreview?CGRectInset(_backdrop.bounds,-32,-32):_backdrop.bounds;
 if(!CGSizeEqualToSize(size,_layoutSize)){_layoutSize=size;[_scroll setZoomScale:1 animated:NO];_image.frame=_scroll.bounds;_scroll.contentSize=size;}
 CGFloat top=self.view.safeAreaInsets.top+8;_closeChrome.frame=CGRectMake(16,top,46,46);_saveChrome.frame=CGRectMake(size.width-62,top,46,46);_close.frame=_closeChrome.bounds;_save.frame=_saveChrome.bounds;
 _liveGlass.frame=CGRectMake(16,size.height-self.view.safeAreaInsets.bottom-58,86,42);_live.frame=_liveGlass.bounds;
}
- (void)animateBackdrop:(BOOL)opening{
 void (^changes)(void)=^{self->_backdropBlur.effect=opening?[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark]:nil;self.backgroundSnapshot.transform=opening&&!UIAccessibilityIsReduceMotionEnabled()?CGAffineTransformMakeScale(.96,.96):CGAffineTransformIdentity;self.backgroundSnapshot.alpha=opening?.78:1;};
 id<UIViewControllerTransitionCoordinator> transition=self.transitionCoordinator;
 if(!UIAccessibilityIsReduceMotionEnabled()&&transition){[transition animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context){changes();} completion:^(id<UIViewControllerTransitionCoordinatorContext> context){if(context.isCancelled){self->_backdropBlur.effect=!opening?[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark]:nil;self.backgroundSnapshot.transform=!opening?CGAffineTransformMakeScale(.96,.96):CGAffineTransformIdentity;self.backgroundSnapshot.alpha=!opening?.78:1;}}];}else changes();
}
- (void)viewWillAppear:(BOOL)animated{[super viewWillAppear:animated];if(self.isBeingPresented)[self animateBackdrop:YES];}
- (UIStatusBarStyle)preferredStatusBarStyle{return UIStatusBarStyleLightContent;}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView{return _image;}
- (void)doubleTap:(UITapGestureRecognizer *)gesture{double scale=douglass::previewDoubleTapScale(_scroll.zoomScale);if(scale==1){[_scroll setZoomScale:1 animated:YES];return;}CGPoint point=[gesture locationInView:_image];auto region=douglass::previewZoomRegion(_image.bounds.size.width,_image.bounds.size.height,point.x,point.y,scale);[_scroll zoomToRect:CGRectMake(region.x,region.y,region.width,region.height) animated:YES];}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture{
 if(_closing)return NO;
 if(gesture==_dismissPan){
  if(_scroll.zoomScale>1.05)return NO;
  const CGPoint velocity=[_dismissPan velocityInView:self.view];
  return fabs(velocity.y)>fabs(velocity.x)*1.2;
 }
 return !_closing&&(![gesture isKindOfClass:UISwipeGestureRecognizer.class]||_scroll.zoomScale<=1.05);
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch{
 if(gesture==_dismissPan||[gesture isKindOfClass:UISwipeGestureRecognizer.class]){
  for(UIView *view=touch.view;view&&view!=self.view;view=view.superview)if([view isKindOfClass:UIControl.class])return NO;
  return YES;
 }
 if(_scroll.zoomScale>1.05)return NO;UIImage *image=_image.image;if(!image)return !self.motionURL.length;CGPoint point=[touch locationInView:_image];auto rect=douglass::fittedMedia(image.size.width,image.size.height,{0,0,_image.bounds.size.width,_image.bounds.size.height},false);return !CGRectContainsPoint(CGRectMake(rect.x,rect.y,rect.width,rect.height),point);
}
- (void)save{
 if(self.stillMotionURL.length){DGConfirmCommentStillSave(self,_image.image);return;}
 DGConfirmMediaSave(self,self.url,self.motionURL,self.gif||_image.isGIF);
}
- (void)holdMotion:(UILongPressGestureRecognizer *)gesture {
 if(gesture.state==UIGestureRecognizerStateBegan&&!_motion.playing){DGHaptic();[self playMotion];}
}
- (void)stopMotion{[_motion stop];_live.enabled=YES;_image.animationPaused=NO;}
- (void)loadMotionPosterIfNeeded {
 NSString *clip=self.motionURL;
 if(!clip.length||![self.url isEqualToString:clip]||_motionPoster||self.initialImage)return;
 _motionPoster=[[AVAssetImageGenerator alloc] initWithAsset:Asset(clip)];
 _motionPoster.appliesPreferredTrackTransform=YES;
 _motionPoster.maximumSize=CGSizeMake(960,960);
 __weak DGImagePreview *weak=self;
 [_motionPoster generateCGImagesAsynchronouslyForTimes:@[[NSValue valueWithCMTime:kCMTimeZero]]
     completionHandler:^(CMTime requested,CGImageRef image,CMTime actual,AVAssetImageGeneratorResult result,NSError *error){
  UIImage *poster=image?[UIImage imageWithCGImage:image]:nil;
  dispatch_async(dispatch_get_main_queue(),^{
   DGImagePreview *page=weak;
   if(!page||page->_closing||page->_completed||!poster)return;
   page->_image.image=poster;
   page.originalSource.contentMode=UIViewContentModeScaleAspectFit;
   page.originalSource.image=poster;
  });
 }];
}
- (void)playMotion{
 if(_closing||_motion.playing||!self.motionURL.length)return;
 _live.enabled=NO;
 _image.animationPaused=YES;
 __weak DGImagePreview *weak=self;
 [_motion playURL:self.motionURL inImage:_image completion:^(BOOL success){
  DGImagePreview *page=weak;if(!page||page->_closing)return;
   page->_live.enabled=YES;
   page->_image.animationPaused=NO;
  if(!success)DGToast(page,@"实况加载失败");
 }];
 [self loadMotionPosterIfNeeded];
}
- (CGRect)fittedRectForImage:(UIImage *)image inView:(UIImageView *)view{
 const auto fitted=douglass::fittedMedia(image.size.width,image.size.height,
   {CGRectGetMinX(view.bounds),CGRectGetMinY(view.bounds),CGRectGetWidth(view.bounds),CGRectGetHeight(view.bounds)},false);
 return CGRectMake(fitted.x,fitted.y,fitted.width,fitted.height);
}
- (CGRect)unscaledRect:(CGRect)rect fromView:(UIView *)view {
 UIView *scene=self.inlinePreview?DGWorkPreviewScene(self.parentViewController):nil;
 if(!scene.superview||(view!=scene&&![view isDescendantOfView:scene]))return [view convertRect:rect toView:self.view];
 CGRect local=[view convertRect:rect toView:scene];
 CGRect original=CGRectOffset(local,scene.center.x-CGRectGetMidX(scene.bounds),scene.center.y-CGRectGetMidY(scene.bounds));
 return [scene.superview convertRect:original toView:self.view];
}
- (CGRect)sourceRectForImage:(UIImage *)image {
 UIImageView *source=self.originalSource;
 if(!source.window||!image)return CGRectZero;
 return [self unscaledRect:[self fittedRectForImage:image inView:source] fromView:source];
}
- (CGRect)visibleSourceRect:(CGRect)destination {
 UIView *source=self.originalSource;
 for(UIView *ancestor=source.superview;ancestor&&ancestor!=self.view.window;ancestor=ancestor.superview){
  if(ancestor.clipsToBounds)destination=CGRectIntersection(destination,[self unscaledRect:ancestor.bounds fromView:ancestor]);
 }
 return CGRectIntersection(destination,self.view.bounds);
}
- (CGAffineTransform)sourceTransform {
 UIImage *image=_image.image;
 CGRect target=[self sourceRectForImage:image];
 if(CGRectIsEmpty(target))return CGAffineTransformMakeScale(.88,.88);
 CGRect content=[_image convertRect:[self fittedRectForImage:image inView:_image] toView:_scroll];
 if(CGRectIsEmpty(content))return CGAffineTransformIdentity;
 CGFloat scale=MIN(target.size.width/content.size.width,target.size.height/content.size.height);
 CGFloat x=CGRectGetMidX(target)-_scroll.center.x-scale*(CGRectGetMidX(content)-CGRectGetMidX(_scroll.bounds));
 CGFloat y=CGRectGetMidY(target)-_scroll.center.y-scale*(CGRectGetMidY(content)-CGRectGetMidY(_scroll.bounds));
 return CGAffineTransformMake(scale,0,0,scale,x,y);
}
- (CGRect)presentedImageRect:(UIImage *)image {
 if(!image)return CGRectZero;
 CGRect content=[_image convertRect:[self fittedRectForImage:image inView:_image] toView:_scroll];
 CALayer *layer=_scroll.layer.presentationLayer?:_scroll.layer;
 CGRect bounds=layer.bounds;
 content=CGRectOffset(content,-CGRectGetMidX(bounds),-CGRectGetMidY(bounds));
 CGRect transformed=CGRectApplyAffineTransform(content,layer.affineTransform);
 return CGRectOffset(transformed,layer.position.x,layer.position.y);
}
- (void)setBackdropOpen:(BOOL)open {
 _backdropBlur.effect=open?[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]:nil;
 if(!UIAccessibilityIsReduceMotionEnabled()||!open)DGWorkPreviewDepth(self.parentViewController,open);
}
- (void)pauseBackdropForDrag {
 if(_dragBackdrop.state!=UIViewAnimatingStateActive){
  if(_openingBackdrop.state==UIViewAnimatingStateActive){
   _dragBackdrop=_openingBackdrop;
   _openingBackdrop=nil;
   _dragBackdropOpens=YES;
  }else{
   __weak DGImagePreview *weak=self;
   _dragBackdrop=[[UIViewPropertyAnimator alloc]initWithDuration:1 curve:UIViewAnimationCurveLinear animations:^{
    [weak setBackdropOpen:NO];
   }];
   _dragBackdrop.scrubsLinearly=YES;
   _dragBackdropOpens=NO;
   [_dragBackdrop startAnimation];
  }
 }
 if(_dragBackdrop.running)[_dragBackdrop pauseAnimation];
}
- (void)freezeMediaAnimation {
 if(_mediaAnimator.state!=UIViewAnimatingStateActive)return;
 CALayer *visible=_scroll.layer.presentationLayer;
 const CGAffineTransform transform=visible?visible.affineTransform:_scroll.transform;
 const CGFloat opacity=visible?visible.opacity:_scroll.alpha;
 [_mediaAnimator stopAnimation:NO];
 [_mediaAnimator finishAnimationAtPosition:UIViewAnimatingPositionCurrent];
 [UIView performWithoutAnimation:^{
  self->_scroll.transform=transform;
  self->_scroll.alpha=opacity;
 }];
 _mediaAnimator=nil;
}
- (void)settleDragBackdropClosed:(BOOL)closed duration:(NSTimeInterval)duration {
 if(_dragBackdrop.state!=UIViewAnimatingStateActive)return;
 if(_dragBackdrop.running)[_dragBackdrop pauseAnimation];
 _dragBackdrop.reversed=closed==_dragBackdropOpens;
 _dragBackdrop.pausesOnCompletion=!closed;
 CAMediaTimingFunction *curve=DGTiming();
 float first[2],second[2];
 [curve getControlPointAtIndex:1 values:first];
 [curve getControlPointAtIndex:2 values:second];
 UICubicTimingParameters *timing=[[UICubicTimingParameters alloc]
     initWithControlPoint1:CGPointMake(first[0],first[1]) controlPoint2:CGPointMake(second[0],second[1])];
 [_dragBackdrop continueAnimationWithTimingParameters:timing durationFactor:DGDuration(duration)/_dragBackdrop.duration];
}
- (void)pauseBackdropForTapClose {
 // Keep the effect at its visible intensity. The new close animator takes over
 // the non-additive blur from that value and also owns the image/scene geometry.
 if(_openingBackdrop.state==UIViewAnimatingStateActive&&_openingBackdrop.running)
  [_openingBackdrop pauseAnimation];
 if(_dragBackdrop.state==UIViewAnimatingStateActive&&_dragBackdrop.running)
  [_dragBackdrop pauseAnimation];
}
- (void)completeReturnWhenReady {
 if(!_returnMediaDone||!_returnBackdropDone||_completed)return;
 [self complete];
}
- (void)dragPreview:(UIPanGestureRecognizer *)pan {
 if(_closing)return;
 if(pan.state==UIGestureRecognizerStateBegan){
  [self freezeMediaAnimation];
  [self pauseBackdropForDrag];
  _dragStartTransform=_scroll.transform;
  _dragStartProgress=_dragBackdrop.fractionComplete;
 }
 const CGFloat offset=[pan translationInView:self.view].y;
 const CGFloat threshold=std::clamp(CGRectGetHeight(self.view.bounds)*.18,100.,165.);
 const CGFloat progress=std::clamp(fabs(offset)/threshold,0.,1.);
 if(pan.state==UIGestureRecognizerStateBegan||pan.state==UIGestureRecognizerStateChanged){
  const CGFloat towardClosed=progress*.85;
  const CGFloat closedProgress=_dragBackdropOpens?0:1;
  _dragBackdrop.fractionComplete=std::lerp(_dragStartProgress,closedProgress,towardClosed);
  const CGFloat scale=1-progress*.12;
  CGAffineTransform transform=CGAffineTransformScale(_dragStartTransform,scale,scale);
  transform.ty+=offset;
  _scroll.transform=transform;
  return;
 }
 if(pan.state==UIGestureRecognizerStateEnded){
  const CGFloat velocity=[pan velocityInView:self.view].y;
  if(fabs(offset)>=threshold*.62||(fabs(offset)>18&&fabs(velocity)>630&&offset*velocity>0)){
   [self closeFromGesture:YES];
   return;
  }
 }
 if(pan.state==UIGestureRecognizerStateEnded||pan.state==UIGestureRecognizerStateCancelled||
    pan.state==UIGestureRecognizerStateFailed){
  [self settleDragBackdropClosed:NO duration:.22];
  [self animatePreviewMedia:.22];
 }
}
- (void)animatePreviewMedia:(NSTimeInterval)duration {
 __weak DGImagePreview *weak=self;
 _mediaAnimator=DGAnimate(duration,^{
  DGImagePreview *page=weak;
  if(!page)return;
  page->_scroll.transform=CGAffineTransformIdentity;
  page->_scroll.alpha=1;
  page->_liveGlass.alpha=page->_closeChrome.alpha=page->_saveChrome.alpha=1;
 },nil);
}
- (void)showInlineIn:(UIViewController *)presenter {
 DGWorkPreviewChrome(presenter,YES);
 [presenter addChildViewController:self];
 self.view.frame=presenter.view.bounds;
 self.view.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
 [presenter.view addSubview:self.view];
 [self didMoveToParentViewController:presenter];
 [self.view layoutIfNeeded];
 if(self.motionURL.length)[_motion prepareURL:self.motionURL];
 if(self.stillMotionURL.length)DGLoadCommentStill(_image,self.stillMotionURL);
 else if(![self.url isEqualToString:self.motionURL])[_image remote:self.url];
 BOOL reduce=UIAccessibilityIsReduceMotionEnabled();
 _scroll.transform=reduce?CGAffineTransformIdentity:[self sourceTransform];
 _scroll.alpha=reduce?0:1;
 _liveGlass.alpha=_closeChrome.alpha=_saveChrome.alpha=0;
 __weak DGImagePreview *weak=self;
 _openingBackdrop=DGAnimate(.34,^{[weak setBackdropOpen:YES];},nil);
 // Keep the same effect interpolation available after the opening reaches full blur.
 _openingBackdrop.pausesOnCompletion=YES;
 [self animatePreviewMedia:.34];
 if(self.motionURL.length)[self playMotion];
}
- (void)complete{
 if(_completed)return;_completed=YES;dispatch_block_t action=self.finished;self.finished=nil;
 if(_returnAnimator.state==UIViewAnimatingStateActive){
  [_returnAnimator stopAnimation:NO];
  [_returnAnimator finishAnimationAtPosition:UIViewAnimatingPositionCurrent];
 }
 _returnAnimator=nil;
 [_motionPoster cancelAllCGImageGeneration];_motionPoster=nil;
 [self stopMotion];
 if(_dragBackdrop.state==UIViewAnimatingStateActive){
  [_dragBackdrop stopAnimation:NO];
  [_dragBackdrop finishAnimationAtPosition:UIViewAnimatingPositionCurrent];
 }
 if(_openingBackdrop.state==UIViewAnimatingStateActive){
  [_openingBackdrop stopAnimation:NO];
  [_openingBackdrop finishAnimationAtPosition:UIViewAnimatingPositionCurrent];
 }
 _dragBackdrop=nil;
 _openingBackdrop=nil;
 [self freezeMediaAnimation];
 [_image remote:@""];
 _image.placeholderImage=nil;_image.image=nil;self.initialImage=nil;
 [UIView performWithoutAnimation:^{
  if(self.inlinePreview){
   DGWorkPreviewDepth(self.parentViewController,NO);
   DGWorkPreviewChrome(self.parentViewController,NO);
   self.originalSource.layer.mask=self.sourceOriginalMask;
   if([self.originalSource isKindOfClass:DGImage.class])((DGImage *)self.originalSource).animationPaused=NO;
   if(objc_getAssociatedObject(self.reader,DGInlinePreviewKey)==self)
    objc_setAssociatedObject(self.reader,DGInlinePreviewKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
   [self willMoveToParentViewController:nil];[self.view removeFromSuperview];[self removeFromParentViewController];
  }else self.originalSource.alpha=self.sourceOriginalAlpha;
  self.originalSource=nil;[self.transitionSource removeFromSuperview];self.transitionSource=nil;
  [self.backgroundSnapshot removeFromSuperview];self.backgroundSnapshot=nil;
  if(action)action();
 }];DGDiagnostic(@"image.preview.closed",nil);
}
- (BOOL)finishInlineReturn {if(!_closing||!self.inlinePreview)return NO;[self complete];return YES;}
- (void)close{[self closeFromGesture:NO];}
- (void)closeFromGesture:(BOOL)fromGesture{
 if(_closing)return;
 [self stopMotion];_image.animationPaused=YES;
 if([self.reader respondsToSelector:@selector(dgPreviewWillClose)])[self.reader performSelector:@selector(dgPreviewWillClose)];
 if(self.inlinePreview){
  _closing=YES;((DGInlinePreviewView *)self.view).closing=YES;
  UIImage *closingImage=_image.image;
  id visibleContents=_image.layer.presentationLayer.contents;
  if(_image.isGIF&&visibleContents&&CFGetTypeID((__bridge CFTypeRef)visibleContents)==CGImageGetTypeID())
   closingImage=[UIImage imageWithCGImage:(__bridge CGImageRef)visibleContents];
  CGRect current=[self presentedImageRect:closingImage];
  [self freezeMediaAnimation];
  CGRect destination=[self sourceRectForImage:closingImage];
  CGRect returnBounds=[self visibleSourceRect:destination];
  CGRect crop=CGRectIntersection(current,self.view.bounds);
  [_image remote:@""];
  BOOL reduce=UIAccessibilityIsReduceMotionEnabled();
  UIImageView *returnImage=nil;
  if(!reduce&&closingImage&&!CGRectIsEmpty(crop)&&!CGRectIsEmpty(returnBounds)){
   _returnCrop=[[UIView alloc]initWithFrame:crop];
   _returnCrop.userInteractionEnabled=NO;_returnCrop.clipsToBounds=YES;
   returnImage=[[UIImageView alloc]initWithImage:closingImage];
   returnImage.frame=CGRectOffset(current,-CGRectGetMinX(crop),-CGRectGetMinY(crop));
   if(self.sourceCornerRadius>0){
    returnImage.clipsToBounds=YES;
    returnImage.layer.cornerCurve=self.sourceCornerCurve;
    returnImage.layer.maskedCorners=self.sourceMaskedCorners;
    returnImage.layer.cornerRadius=DGScaledImageCorner(current,self.sourceCornerFraction);
   }
   [_returnCrop addSubview:returnImage];
   [self.view insertSubview:_returnCrop aboveSubview:_scroll];
   _scroll.hidden=YES;
  }else _image.image=closingImage;
  const BOOL interactiveBackdrop=fromGesture&&(_dragBackdrop.state==UIViewAnimatingStateActive||
       _openingBackdrop.state==UIViewAnimatingStateActive);
  __weak DGImagePreview *weak=self;
  if(!fromGesture)[self pauseBackdropForTapClose];
  DGDiagnostic(@"image.preview.return",[NSString stringWithFormat:@"trigger=%@ shared_close=%d duration_ms=%.0f",
      fromGesture?@"gesture":@"tap",!interactiveBackdrop,DGDuration(.30)*1000]);
  if(interactiveBackdrop){
   [self pauseBackdropForDrag];
   [_dragBackdrop addCompletion:^(UIViewAnimatingPosition position){
    DGImagePreview *page=weak;
    if(!page)return;
    page->_returnBackdropDone=YES;
    [page completeReturnWhenReady];
   }];
   [self settleDragBackdropClosed:YES duration:.30];
  }
  _returnAnimator=DGAnimate(.30,^{
   if(!interactiveBackdrop)[self setBackdropOpen:NO];
   if(returnImage){
    self->_returnCrop.frame=returnBounds;
    returnImage.frame=CGRectOffset(destination,-CGRectGetMinX(returnBounds),-CGRectGetMinY(returnBounds));
    returnImage.layer.cornerRadius=self.sourceCornerRadius;
   }else self->_scroll.alpha=0;
   self->_liveGlass.alpha=self->_closeChrome.alpha=self->_saveChrome.alpha=0;
  },^(BOOL finished){
   DGImagePreview *page=weak;
   if(!page)return;
   page->_returnMediaDone=YES;
   if(!interactiveBackdrop)page->_returnBackdropDone=YES;
   [page completeReturnWhenReady];
  });
  return;
 }
 _closing=YES;self.view.userInteractionEnabled=NO;self.presentationController.containerView.userInteractionEnabled=NO;uint64_t priority=DGBeginAnimationPriority(1);[self dismissViewControllerAnimated:YES completion:^{DGEndAnimationPriority(priority);[self complete];}];
}
- (void)viewDidDisappear:(BOOL)animated{[super viewDidDisappear:animated];if(self.isBeingDismissed||(!self.inlinePreview&&!self.presentingViewController))[self complete];}
- (void)viewWillDisappear:(BOOL)animated{[super viewWillDisappear:animated];if(self.isBeingDismissed){[self animateBackdrop:NO];if([self.reader respondsToSelector:@selector(dgPreviewWillClose)])[self.reader performSelector:@selector(dgPreviewWillClose)];}}
- (void)presentationControllerDidDismiss:(UIPresentationController *)controller{[self complete];}
- (void)didReceiveMemoryWarning{
 [super didReceiveMemoryWarning];
 [self.backgroundSnapshot removeFromSuperview];self.backgroundSnapshot=nil;
 [DGImage purgeCache];
}
- (void)dealloc{[NSNotificationCenter.defaultCenter removeObserver:self];if(_inlinePreview)_originalSource.layer.mask=_sourceOriginalMask;else _originalSource.alpha=_sourceOriginalAlpha;[_transitionSource removeFromSuperview];}
@end
BOOL DGFinishClosingImagePreview(UIViewController *host){
 DGImagePreview *preview=objc_getAssociatedObject(host,DGInlinePreviewKey);
 return [preview finishInlineReturn];
}
BOOL DGHasInlineImagePreview(UIViewController *presenter){
 for(UIViewController *child in presenter.childViewControllers){
  if([child isKindOfClass:DGImagePreview.class]&&((DGImagePreview *)child).inlinePreview)return YES;
 }
 return NO;
}
BOOL DGShowImageWithCompletion(UIViewController *host,NSString *url,UIImageView *source,dispatch_block_t completion){
 if(!host||!url.length)return NO;UIViewController *presenter=host;while(presenter.parentViewController&&![presenter.parentViewController isKindOfClass:UINavigationController.class])presenter=presenter.parentViewController;
 if(presenter.presentedViewController||!host.viewIfLoaded.window)return NO;
 DGImagePreview *page=[DGImagePreview new];page.url=url;page.source=source;page.reader=host;page.initialImage=source.image;page.originalSource=source;page.sourceOriginalAlpha=source.alpha;page.finished=completion;page.modalPresentationStyle=UIModalPresentationFullScreen;page.modalPresentationCapturesStatusBarAppearance=YES;
 if(source.clipsToBounds&&source.layer.cornerRadius>0){
  CGRect rect=source.image?[page fittedRectForImage:source.image inView:source]:source.bounds;
  const CGFloat edge=MIN(CGRectGetWidth(rect),CGRectGetHeight(rect));
  if(edge>0){
   page.sourceCornerRadius=MIN(source.layer.cornerRadius,edge/2);
   page.sourceCornerFraction=page.sourceCornerRadius/edge;
   page.sourceCornerCurve=source.layer.cornerCurve;
   page.sourceMaskedCorners=source.layer.maskedCorners;
  }
 }
 if([source isKindOfClass:DGImage.class]){
  DGImage *image=(DGImage *)source;
  if(completion&&[url isEqualToString:image.motionURL])page.stillMotionURL=image.motionURL;
  if(!completion)page.motionURL=image.motionURL;
  page.gif=image.isGIF;
 }
 if(completion){
  page.inlinePreview=YES;
  page.sourceOriginalMask=source.layer.mask;
  if([source isKindOfClass:DGImage.class])((DGImage *)source).animationPaused=YES;
  source.layer.mask=[CALayer layer];
  objc_setAssociatedObject(host,DGInlinePreviewKey,page,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  [page showInlineIn:presenter];
  return YES;
 }
 // A dedicated source participates in UIKit Zoom. Both backdrop snapshots omit
 // it, so the return animation never flies over a second copy of the image.
 if(source.superview&&source.bounds.size.width>0&&source.bounds.size.height>0){UIImageView *proxy=[[UIImageView alloc]initWithImage:source.image];proxy.bounds=source.bounds;proxy.center=source.center;proxy.transform=source.transform;proxy.contentMode=source.contentMode;proxy.clipsToBounds=source.clipsToBounds;proxy.layer.cornerRadius=source.layer.cornerRadius;proxy.autoresizingMask=source.autoresizingMask;proxy.alpha=source.alpha;proxy.userInteractionEnabled=NO;proxy.accessibilityElementsHidden=YES;proxy.hidden=YES;[source.superview insertSubview:proxy aboveSubview:source];page.transitionSource=proxy;page.source=proxy;source.alpha=0;}
 page.backgroundSnapshot=[presenter.view snapshotViewAfterScreenUpdates:NO];page.transitionSource.hidden=NO;
 if(!UIAccessibilityIsReduceMotionEnabled()){UIZoomTransitionOptions *options=[UIZoomTransitionOptions new];options.dimmingVisualEffect=[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];__weak UIImageView *weak=page.source;page.preferredTransition=[UIViewControllerTransition zoomWithOptions:options sourceViewProvider:^UIView *(UIZoomTransitionSourceViewProviderContext *context){return weak;}];}
 uint64_t priority=DGBeginAnimationPriority(1);[presenter presentViewController:page animated:YES completion:^{DGEndAnimationPriority(priority);}];page.presentationController.delegate=page;return YES;
}
void DGShowImage(UIViewController *host,NSString *url,UIImageView *source){DGShowImageWithCompletion(host,url,source,nil);}
BOOL DGImagePreviewKeepsPlayback(UIViewController *controller){return [controller isKindOfClass:DGImagePreview.class];}
