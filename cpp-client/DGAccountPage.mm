#import "DGAccountPage.h"

@interface DGAccountPage : UIViewController <WKNavigationDelegate, WKUIDelegate>
@property(nonatomic,copy) NSString *pagePath;
@property(nonatomic,copy) dispatch_block_t finished;
@end

@implementation DGAccountPage {
    WKWebView *_web;
    BOOL _reported;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    DGStyleSurface(self.view,NO,1);
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc]initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
    WKWebViewConfiguration *configuration=[WKWebViewConfiguration new];
    configuration.defaultWebpagePreferences.preferredContentMode=WKContentModeDesktop;
    DGSessionConfigure(configuration);
    _web=[[WKWebView alloc]initWithFrame:CGRectZero configuration:configuration];
    _web.customUserAgent=DGUserAgent();
    _web.navigationDelegate=self;
    _web.UIDelegate=self;
    _web.translatesAutoresizingMaskIntoConstraints=NO;
    [self.view addSubview:_web];
    [NSLayoutConstraint activateConstraints:@[
        [_web.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [_web.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_web.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_web.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]
    ]];
    __weak DGAccountPage *weak=self;
    DGSessionPrepare(_web,NO,^{
        DGAccountPage *page=weak;
        NSURL *url=[NSURL URLWithString:[@"https://www.douyin.com" stringByAppendingString:page.pagePath?:@"/"]];
        if(page&&url)[page->_web loadRequest:[NSURLRequest requestWithURL:url]];
    });
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if(_reported||(!self.isBeingDismissed&&!self.navigationController.isBeingDismissed))return;
    _reported=YES;
    dispatch_block_t finished=self.finished;
    DGSessionCapture(finished);
}
- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))decision {
    NSURL *url=action.request.URL;
    NSString *host=url.host.lowercaseString;
    BOOL allowed=[url.scheme isEqualToString:@"about"]||
        ([url.scheme isEqualToString:@"https"]&&([host isEqualToString:@"douyin.com"]||[host hasSuffix:@".douyin.com"]||[host hasSuffix:@".bytedance.com"]));
    decision(allowed?WKNavigationActionPolicyAllow:WKNavigationActionPolicyCancel);
}
- (WKWebView *)webView:(WKWebView *)web createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration forNavigationAction:(WKNavigationAction *)action windowFeatures:(WKWindowFeatures *)features {
    if(!action.targetFrame)[web loadRequest:action.request];
    return nil;
}
@end

UIViewController *DGMakeAccountPage(NSString *title,NSString *path,dispatch_block_t finished) {
    DGAccountPage *page=[DGAccountPage new];
    page.title=title;
    page.pagePath=path;
    page.finished=finished;
    return [[DGNavigationController alloc]initWithRootViewController:page];
}
