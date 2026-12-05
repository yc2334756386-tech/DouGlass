#import "DGCommon.h"
#import "DGAnimation.h"
#import <QuartzCore/QuartzCore.h>
#import "DGImagePipeline.h"
NSString *DGPublicationDateText(std::int64_t timestamp){
 timestamp=douglass::normalizedPublicationTime(timestamp);
 if(!timestamp||timestamp>NSDate.date.timeIntervalSince1970+86400)return @"";
 static NSDateFormatter *format;static dispatch_once_t once;
 dispatch_once(&once,^{
  format=[NSDateFormatter new];
  format.locale=[[NSLocale alloc]initWithLocaleIdentifier:@"en_US_POSIX"];
  format.calendar=[[NSCalendar alloc]initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
  format.timeZone=NSTimeZone.localTimeZone;
  format.dateFormat=@"yyyy-MM-dd HH:mm";
 });
 return [format stringFromDate:[NSDate dateWithTimeIntervalSince1970:timestamp]];
}
static NSString *const FrameAnimationKey=@"DGImageFrames";
void DGHaptic(void){dispatch_async(dispatch_get_main_queue(),^{static CFTimeInterval last=0;CFTimeInterval now=CACurrentMediaTime();if(now-last<.08)return;last=now;[[[UIImpactFeedbackGenerator alloc]initWithStyle:UIImpactFeedbackStyleLight]impactOccurred];});}
@implementation DGImage {
    uint64_t _requestTicket;
    NSString *_source;
    NSUInteger _loadGeneration;
    BOOL _needsLoad;
    BOOL _loading,_loadFailed,_showsLoadingIndicator,_previewLoading;
    BOOL _animationPaused;
    CFTimeInterval _animationClock;
    double _animationElapsed;
    DGDecodedImage *_pendingImage,*_decoded;
    BOOL _commitScheduled;
    BOOL _budgetObserver,_awaitingAnimation,_resumeAnimation,_listInvisible;
    UIActivityIndicatorView *_loadingSpinner;
    UILabel *_failureLabel;
}
- (BOOL)showsLoadingIndicator{return _showsLoadingIndicator;}
- (void)setShowsLoadingIndicator:(BOOL)value{_showsLoadingIndicator=value;[self updateLoadingState];}
- (BOOL)previewLoading{return _previewLoading;}
- (BOOL)animationPaused{return _animationPaused;}
- (BOOL)isGIF{return _decoded.gif;}
- (void)setPreviewLoading:(BOOL)value{_previewLoading=value;[self updateLoadingState];}
- (void)updateLoadingState{
    if(_showsLoadingIndicator&&!_loadingSpinner){
        _loadingSpinner=[[UIActivityIndicatorView alloc]initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];_loadingSpinner.color=UIColor.secondaryLabelColor;_loadingSpinner.hidesWhenStopped=YES;_loadingSpinner.userInteractionEnabled=NO;[self addSubview:_loadingSpinner];
        _failureLabel=Label(12,UIFontWeightRegular);_failureLabel.text=@"加载失败";_failureLabel.textColor=UIColor.secondaryLabelColor;_failureLabel.textAlignment=NSTextAlignmentCenter;_failureLabel.userInteractionEnabled=NO;[self addSubview:_failureLabel];[self setNeedsLayout];
    }
    BOOL loading=_showsLoadingIndicator&&(_loading||_previewLoading);
    if(loading&&self.window)[_loadingSpinner startAnimating];else [_loadingSpinner stopAnimating];
    _failureLabel.hidden=!_showsLoadingIndicator||loading||!_loadFailed;
    if(_showsLoadingIndicator)self.accessibilityValue=loading?@"加载中":_loadFailed?@"加载失败":nil;
}
- (void)layoutSubviews{[super layoutSubviews];_loadingSpinner.center=CGPointMake(self.bounds.size.width/2,self.bounds.size.height/2);_failureLabel.text=self.bounds.size.width<60?@"!":@"加载失败";_failureLabel.frame=CGRectMake(4,(self.bounds.size.height-22)/2,MAX(0,self.bounds.size.width-8),22);}
- (void)suspendImageLoading{
    if(_loading||_commitScheduled||_pendingImage){
        DGCancelImageRequest(_requestTicket);_requestTicket=0;++_loadGeneration;
        _loading=NO;_commitScheduled=NO;_pendingImage=nil;_needsLoad=YES;_resumeAnimation=_resumeAnimation||_animationElapsed>0;
    }
    [self updateFrameAnimation];
    if(_decoded.frames.count>1){
        DGDecodedImage *poster=[DGDecodedImage new];poster.poster=_decoded.poster;poster.gif=_decoded.gif;poster.duration=_decoded.duration;
        poster.cost=poster.poster.CGImage?CGImageGetBytesPerRow(poster.poster.CGImage)*CGImageGetHeight(poster.poster.CGImage):0;
        _decoded=poster;_needsLoad=YES;_resumeAnimation=YES;
    }
    [self updateLoadingState];
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if(!_budgetObserver){_budgetObserver=YES;[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(animationBudgetAvailable) name:DGAnimationBudgetAvailable object:nil];}
    if(!self.window){
        [self suspendImageLoading];
    }else if(!_listInvisible&&_needsLoad&&_source.length){
        [self remote:_source];
    }
    [self updateLoadingState];
    [self updateFrameAnimation];
}
- (void)animationBudgetAvailable{if(self.window&&!_listInvisible&&_awaitingAnimation&&!_loading&&_source.length){_needsLoad=YES;_resumeAnimation=YES;[self remote:_source];}}
- (void)setListVisible:(BOOL)visible{
 if(_listInvisible==!visible)return;_listInvisible=!visible;
 if(!visible){
  [self suspendImageLoading];
 }else{if(_needsLoad&&_source.length)[self remote:_source];[self updateFrameAnimation];}
}
- (void)setAnimationPaused:(BOOL)paused{
    if(_animationPaused==paused)return;
    _animationPaused=paused;
    [self updateFrameAnimation];
}
- (void)updateFrameAnimation{
    if(!self.window||_listInvisible||_animationPaused||_decoded.frames.count<2){
        if([self.layer animationForKey:FrameAnimationKey]){
            _animationElapsed=std::fmod(_animationElapsed+MAX(0.,CACurrentMediaTime()-_animationClock),MAX(.01,_decoded.duration));
            _animationClock=0;
        }
        [self.layer removeAnimationForKey:FrameAnimationKey];
        return;
    }
    if([self.layer animationForKey:FrameAnimationKey])return;
    NSMutableArray *values=[NSMutableArray arrayWithCapacity:_decoded.frames.count+1];
    for(UIImage *frame in _decoded.frames)[values addObject:(__bridge id)frame.CGImage];
    [values addObject:values.firstObject];
    CAKeyframeAnimation *animation=[CAKeyframeAnimation animationWithKeyPath:@"contents"];
    animation.calculationMode=kCAAnimationDiscrete;
    animation.values=values;
    animation.keyTimes=_decoded.times;
    animation.duration=_decoded.duration;
    animation.repeatCount=HUGE_VALF;
    _animationClock=CACurrentMediaTime();
    animation.beginTime=[self.layer convertTime:_animationClock fromLayer:nil]-_animationElapsed;
    [self.layer addAnimation:animation forKey:FrameAnimationKey];
}
- (void)commitImage:(DGDecodedImage *)decoded source:(NSString *)url generation:(NSUInteger)load{
    if(load!=_loadGeneration||![_source isEqualToString:url])return;
    if(self.lowPriority&&DGAnimationPriorityActive()){
        _pendingImage=decoded;
        if(!_commitScheduled){
            _commitScheduled=YES;
            __weak DGImage *weak=self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,50*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
                DGImage *view=weak;
                if(!view||view->_loadGeneration!=load)return;
                view->_commitScheduled=NO;
                DGDecodedImage *pending=view->_pendingImage;view->_pendingImage=nil;
                [view commitImage:pending source:url generation:load];
            });
        }
        return;
    }
    _pendingImage=nil;_commitScheduled=NO;
    _requestTicket=0;_loading=NO;_loadFailed=decoded==nil;_decoded=decoded;
    _awaitingAnimation=decoded.animationDeferred;if(_awaitingAnimation)_resumeAnimation=YES;
    self.image=decoded.poster?:self.placeholderImage;
    [self updateLoadingState];
    [self updateFrameAnimation];
    if(decoded.poster&&self.imageReady)self.imageReady(decoded.poster);
}
+ (void)purgeCache { DGPurgeDecodedImages(); }
- (void)remote:(NSString *)url {
    if([_source isEqualToString:url]&&!_needsLoad)return;
    const BOOL resume=[_source isEqualToString:url]&&_resumeAnimation;UIImage *poster=resume?self.image:nil;
    DGCancelImageRequest(_requestTicket);
    _requestTicket=0;_needsLoad=NO;
    [self.layer removeAnimationForKey:FrameAnimationKey];
    if(!resume)_animationElapsed=0;_animationClock=0;_resumeAnimation=NO;_awaitingAnimation=NO;
    _decoded=nil;_pendingImage=nil;_commitScheduled=NO;
    const NSUInteger generation=++_loadGeneration;
    _source=url.copy;
    self.image=poster?:self.placeholderImage;
    _loading=NO;_loadFailed=NO;
    [self updateLoadingState];
    if(!url.length)return;
    if(_listInvisible){_needsLoad=YES;_resumeAnimation=resume;return;}
    const NSUInteger pixels=std::clamp(self.maximumPixelSize?:1200,(NSUInteger)32,(NSUInteger)2048);
    if(pixels>480){
        DGDecodedImage *preview=DGCachedImage(url,480,NO);
        if(preview)self.image=preview.poster;
    }
    __weak DGImage *weak=self;
    _loading=YES;[self updateLoadingState];
    _requestTicket=DGRequestImage(url,pixels,self.animatedPlayback,self.lowPriority,^(DGDecodedImage *image){
        [weak commitImage:image source:url generation:generation];
    });
}
- (void)dealloc { DGCancelImageRequest(_requestTicket);[NSNotificationCenter.defaultCenter removeObserver:self]; }

@end

@implementation DGLogin {
 WKWebView *_web;NSString *_baseline;BOOL _closing,_saving;NSTimer *_poll;
}
- (void)viewDidLoad {
 [super viewDidLoad];self.title=@"抖音账号登录";self.view.backgroundColor=DGPageBackground();
 self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc]initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(cancel)];
 self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc]initWithTitle:@"完成" style:UIBarButtonItemStyleDone target:self action:@selector(done)];
 WKWebViewConfiguration *configuration=[WKWebViewConfiguration new];DGSessionConfigure(configuration);configuration.allowsInlineMediaPlayback=YES;configuration.mediaTypesRequiringUserActionForPlayback=WKAudiovisualMediaTypeAll;
 _web=[[WKWebView alloc]initWithFrame:CGRectZero configuration:configuration];_web.navigationDelegate=self;_web.UIDelegate=self;_web.allowsBackForwardNavigationGestures=YES;_web.customUserAgent=DGUserAgent();_web.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:_web];
 [NSLayoutConstraint activateConstraints:@[[_web.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],[_web.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],[_web.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],[_web.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]]];
 [configuration.websiteDataStore.httpCookieStore getAllCookies:^(NSArray<NSHTTPCookie *> *cookies){for(NSHTTPCookie *cookie in cookies)if([cookie.name isEqualToString:@"sessionid"]&&[cookie.domain hasSuffix:@"douyin.com"])self->_baseline=cookie.value;DGSessionPrepare(self->_web,NO,^{[self->_web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://www.douyin.com/login_page?service=https%3A%2F%2Fwww.douyin.com"]]];});}];
 __weak DGLogin *weak=self;_poll=[NSTimer scheduledTimerWithTimeInterval:.8 repeats:YES block:^(NSTimer *timer){[weak inspectSession];}];
}
- (void)cancel {if(_closing)return;_closing=YES;[_poll invalidate];[_web stopLoading];[self dismissViewControllerAnimated:YES completion:^{if(self.finished)self.finished();}];}
- (BOOL)dgHasPreviousPage{return _web.canGoBack;}
- (void)dgDidReturnToPreviousPage{if(_closing)return;_closing=YES;[_poll invalidate];[_web stopLoading];DGSessionCapture(^{if(self.finished)self.finished();});}
- (void)finish {if(_closing)return;DGSessionCapture(^{if(self->_closing)return;self->_closing=YES;self->_completedSignIn=DGSessionMayBeSignedIn();[self->_poll invalidate];[self->_web stopLoading];[self dismissViewControllerAnimated:YES completion:^{if(self.finished)self.finished();}];});}
- (void)saveAndFinish {if(_saving||_closing)return;_saving=YES;self.title=@"正在保存登录信息…";[self waitForTrust:NSDate.date];}
- (void)waitForTrust:(NSDate *)started {if(_closing)return;[_web evaluateJavaScript:@"window.__dgTrustSaved || 0" completionHandler:^(id value,NSError *error){if(self->_closing)return;double at=[value respondsToSelector:@selector(doubleValue)]?[value doubleValue]:0;BOOL settled=at>0&&NSDate.date.timeIntervalSince1970-at/1000.0>1.5;if(settled||[NSDate.date timeIntervalSinceDate:started]>=8){[self finish];return;}dispatch_after(dispatch_time(DISPATCH_TIME_NOW,350*NSEC_PER_MSEC),dispatch_get_main_queue(),^{[self waitForTrust:started];});}];}
- (void)done {[WKWebsiteDataStore.defaultDataStore.httpCookieStore getAllCookies:^(NSArray<NSHTTPCookie *> *cookies){for(NSHTTPCookie *cookie in cookies)if([cookie.name isEqualToString:@"sessionid"]&&[cookie.domain hasSuffix:@"douyin.com"]&&cookie.value.length){[self saveAndFinish];return;}DGToast(self,@"请先在页面完成登录和安全验证");}];}
- (void)inspectSession {if(_saving||_closing)return;[WKWebsiteDataStore.defaultDataStore.httpCookieStore getAllCookies:^(NSArray<NSHTTPCookie *> *cookies){for(NSHTTPCookie *cookie in cookies)if([cookie.name isEqualToString:@"sessionid"]&&[cookie.domain hasSuffix:@"douyin.com"]&&cookie.value.length&&![cookie.value isEqualToString:self->_baseline]){[self saveAndFinish];break;}}];}
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation {[self inspectSession];}
- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))decision {decision([@[@"https",@"http",@"about",@"blob",@"data"]containsObject:action.request.URL.scheme.lowercaseString]?WKNavigationActionPolicyAllow:WKNavigationActionPolicyCancel);}
- (WKWebView *)webView:(WKWebView *)web createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration forNavigationAction:(WKNavigationAction *)action windowFeatures:(WKWindowFeatures *)features {if(!action.targetFrame)[web loadRequest:action.request];return nil;}
- (void)webView:(WKWebView *)web runJavaScriptAlertPanelWithMessage:(NSString *)message initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(void))completion {UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"抖音登录" message:message preferredStyle:UIAlertControllerStyleAlert];[alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){completion();}]];[self presentViewController:alert animated:YES completion:nil];}
- (void)dealloc {[_poll invalidate];}
@end
