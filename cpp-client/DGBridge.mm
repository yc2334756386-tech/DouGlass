#import "DGCommon.h"
#import "DGDiagnostics.h"
#import "DGSession.h"
#import "DGVerification.h"
#import "DGMobileMusic.h"
#import "DGMusicIndex.h"
#include "ReadRequests.hpp"
#include "WebPayload.hpp"

NSString *DGUserAgent(void) {
    return @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15";
}
@implementation DGBridge {
    WKWebView *_web;
    BOOL _ready, _started, _webReloadPending;
    NSUInteger _generation;
    NSMutableArray *_waiters;
    NSMutableArray *_profileWaiters;
    NSUInteger _profileToken;
    NSString *_script, *_failure;
    douglass::ReadRequestFlights _readFlights;
    NSMutableDictionary<NSNumber *,NSMutableArray *> *_readCallbacks;
    NSMutableDictionary<NSNumber *,DGResult> *_readDeliveries;
}
- (instancetype)init {
    if ((self = [super init])) {
        _waiters = [NSMutableArray array];
        _profileWaiters=[NSMutableArray array];
        _readCallbacks=[NSMutableDictionary dictionary];_readDeliveries=[NSMutableDictionary dictionary];
        _script=DGWebScript(@"bridge");
        WKWebViewConfiguration *configuration = [WKWebViewConfiguration new];
        DGSessionConfigure(configuration);
        configuration.websiteDataStore = WKWebsiteDataStore.defaultDataStore;
        configuration.allowsInlineMediaPlayback = YES;
        configuration.allowsPictureInPictureMediaPlayback = NO;
        configuration.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeAll;
        [configuration.userContentController addUserScript:[[WKUserScript alloc] initWithSource:_script injectionTime:WKUserScriptInjectionTimeAtDocumentEnd forMainFrameOnly:YES]];
        _web = [[WKWebView alloc] initWithFrame:CGRectMake(0, 0, 1280, 900) configuration:configuration];
        _web.customUserAgent = DGUserAgent();
        _web.navigationDelegate = self;
        _web.userInteractionEnabled = NO;
        [_web setAllMediaPlaybackSuspended:YES completionHandler:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(applicationActive) name:UIApplicationDidBecomeActiveNotification object:nil];
        NSString *rules = @"[{\"trigger\":{\"url-filter\":\".*\",\"resource-type\":[\"media\"]},\"action\":{\"type\":\"block\"}}]";
        __weak DGBridge *weakSelf = self;
        [WKContentRuleListStore.defaultStore compileContentRuleListForIdentifier:@"douglass-signer-media-v2" encodedContentRuleList:rules completionHandler:^(WKContentRuleList *list, NSError *error) {
            DGBridge *strongSelf = weakSelf;
            if (strongSelf && list) [strongSelf->_web.configuration.userContentController addContentRuleList:list];
        }];
    }
    return self;
}
- (WKWebView *)web { return _web; }
- (void)mount:(UIView *)host {
    if (!_web.superview) {
        UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 1, 1)];
        container.clipsToBounds = YES;
        container.alpha = 0.01;
        container.userInteractionEnabled = NO;
        container.accessibilityElementsHidden = YES;
        [host insertSubview:container atIndex:0];
        [container addSubview:_web];
    }
    if (!_started) { _started = YES; [self reload]; }
}
- (void)flush:(NSString *)error {
    NSArray *blocks = _waiters.copy;
    [_waiters removeAllObjects];
    for (void (^block)(NSString *) in blocks) block(error);
}
- (void)fail:(NSString *)message {
    _ready = NO;
    _failure = message;
    [self cancelReadFlights:message];
    [self flush:message];
}
- (void)reload {
    ++_generation;_ready=NO;_failure=nil;[self cancelReadFlights:@"登录状态已更新，请刷新重试"];
    [self finishProfile:nil error:@"账号连接正在恢复，请稍后重试"];
    [_web stopLoading];
    [self flush:@"登录状态已更新，请刷新重试"];
    _ready = NO; _failure = nil;
    NSUInteger generation = _generation;
    DGSessionRestore(^{if(generation!=self->_generation)return;DGSessionPrepare(self->_web,YES,^{if(generation==self->_generation)[self->_web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://www.douyin.com/jingxuan"] cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:25]];});});
    __weak DGBridge *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 28 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        DGBridge *self = weakSelf;
        if (self && generation == self->_generation && !self->_ready) [self fail:@"官网连接超时，请打开登录网页或重新刷新"];
    });
}
- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    NSUInteger generation = _generation;
    if (!_script.length) { [self fail:@"网页接口脚本缺失，请重新安装"]; return; }
    __weak DGBridge *weakSelf = self;
    // The script is also installed at document-end. No unconditional two-second sleep.
    [webView evaluateJavaScript:_script completionHandler:^(id result, NSError *error) {
        DGBridge *self = weakSelf;
        if (!self || generation != self->_generation) return;
        if (error) { [self fail:@"网页初始化失败，请刷新重试"]; return; }
        self->_ready = YES; self->_failure = nil;
        [self flush:nil];
    }];
}
- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (error.code != NSURLErrorCancelled) [self fail:@"官网暂时无法连接，请检查网络后刷新"];
}
- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self webView:webView didFailNavigation:navigation withError:error];
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    _ready=NO;DGDiagnostic(@"webkit.process_terminated",nil);
    if(UIApplication.sharedApplication.applicationState==UIApplicationStateActive)[self reload];
    else _webReloadPending=YES;
}
- (void)applicationActive {if(_webReloadPending){_webReloadPending=NO;[self reload];}}
- (void)dealloc {[NSNotificationCenter.defaultCenter removeObserver:self];}
- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    NSString *scheme = action.request.URL.scheme.lowercaseString;
    decisionHandler(([@[@"http", @"https", @"about"] containsObject:scheme]) ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}
- (void)finishProfile:(NSDictionary *)result error:(NSString *)error{
    ++_profileToken;NSArray *callbacks=_profileWaiters.copy;[_profileWaiters removeAllObjects];
    for(DGResult callback in callbacks)callback(result,error);
}
- (void)readProfile:(DGResult)completion{
    if(_failure)[self reload];
    [_profileWaiters addObject:[completion copy]];if(_profileWaiters.count>1)return;
    NSUInteger token=++_profileToken;__weak DGBridge *weak=self;
    DGSessionRestore(^{DGBridge *self=weak;if(self&&token==self->_profileToken)[self lookupProfile:token attempt:0];});
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,30*NSEC_PER_SEC),dispatch_get_main_queue(),^{DGBridge *self=weak;if(self&&token==self->_profileToken)[self finishProfile:nil error:@"账号状态暂未确认，请稍后重试"];});
}
- (void)lookupProfile:(NSUInteger)token attempt:(NSUInteger)attempt{
    if(token!=_profileToken)return;__weak DGBridge *weak=self;
    [self request:@"profile" parameters:@{@"_profileRaw":@YES} completion:^(NSDictionary *result,NSString *error){
        DGBridge *self=weak;if(!self||token!=self->_profileToken)return;
        const auto state=douglass::assessAccount(!error,[result[@"loggedIn"]boolValue],String(result[@"uid"]),[result[@"authenticationExpired"]boolValue],DGSessionMayBeSignedIn(),static_cast<unsigned>(attempt));
        if(state==douglass::AccountState::authenticated){DGDiagnostic(@"session.profile",@"state=authenticated");[self finishProfile:result error:nil];return;}
        if(state==douglass::AccountState::expired){DGDiagnostic(@"session.profile",@"state=expired");[self finishProfile:@{@"loggedIn":@NO,@"authConfirmed":@YES} error:nil];return;}
        if(state==douglass::AccountState::signedOut){DGDiagnostic(@"session.profile",@"state=signed_out");NSMutableDictionary *confirmed=[result mutableCopy];confirmed[@"authConfirmed"]=@YES;[self finishProfile:confirmed error:nil];return;}
        DGDiagnostic(@"session.profile",[NSString stringWithFormat:@"state=unconfirmed attempt=%lu",(unsigned long)attempt]);
        if(attempt<2){dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)((attempt+1)*NSEC_PER_SEC)),dispatch_get_main_queue(),^{DGBridge *self=weak;if(!self||token!=self->_profileToken)return;DGSessionRestore(^{DGBridge *self=weak;if(self&&token==self->_profileToken)[self lookupProfile:token attempt:attempt+1];});});}
        else [self finishProfile:nil error:@"账号状态暂未确认，请稍后重试或打开安全验证"];
    }];
}
- (void)finishReadFlight:(uint64_t)ticket result:(NSDictionary *)result error:(NSString *)error{
    if(!_readFlights.finish(ticket))return;
    NSNumber *key=@(ticket);NSArray *callbacks=_readCallbacks[key].copy;
    [_readCallbacks removeObjectForKey:key];[_readDeliveries removeObjectForKey:key];
    for(DGResult callback in callbacks)callback(result,error);
}
- (void)cancelReadFlights:(NSString *)error{
    NSArray *deliveries=_readDeliveries.allValues.copy;
    for(DGResult deliver in deliveries)deliver(nil,error);
}
- (void)request:(NSString *)operation parameters:(NSDictionary *)parameters completion:(DGResult)completion {
    if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{[self request:operation parameters:parameters completion:completion];});return;}
    if([operation isEqualToString:@"profile"]&&![parameters[@"_profileRaw"]boolValue]){[self readProfile:completion];return;}
    if([operation isEqualToString:@"musicWorks"]||[operation isEqualToString:@"musicDetail"]){DGReadMobileMusic(self,operation,parameters,completion);return;}
    if (_failure) { completion(nil, _failure); return; }
    if([@[@"danmaku",@"comments",@"replies"]containsObject:operation]){NSMutableDictionary *withCatalog=[parameters mutableCopy]?:[NSMutableDictionary dictionary];withCatalog[@"emojiCatalogKnown"]=@(DGWebEmojiCatalogKnown());parameters=withCatalog;}
    std::vector<douglass::ReadRequestField> fields;fields.reserve(parameters.count);
    if(douglass::ReadRequestFlights::sharedOperation(String(operation)))for(NSString *name in parameters){
        NSData *value=[NSJSONSerialization dataWithJSONObject:parameters[name] options:NSJSONWritingFragmentsAllowed|NSJSONWritingSortedKeys error:nil];
        if(!value){completion(nil,@"请求参数无效");return;}
        fields.push_back({String(name),String([[NSString alloc]initWithData:value encoding:NSUTF8StringEncoding])});
    }
    const auto flight=_readFlights.begin(String(operation),fields);
    if(flight.kind==douglass::ReadFlightKind::full){completion(nil,@"正在处理的请求较多，请稍后重试");return;}
    if(flight.kind==douglass::ReadFlightKind::joined){[_readCallbacks[@(flight.ticket)]addObject:[completion copy]];DGDiagnostic(@"bridge.read_shared",[NSString stringWithFormat:@"operation=%@ active=%lu joined=%llu",operation,(unsigned long)_readFlights.active(),(unsigned long long)_readFlights.joined()]);return;}
    DGResult response=[completion copy];
    if(flight.kind==douglass::ReadFlightKind::start){
        _readCallbacks[@(flight.ticket)]=[NSMutableArray arrayWithObject:response];
        const auto ticket=flight.ticket;__weak DGBridge *weak=self;
        response=^(NSDictionary *result,NSString *error){[weak finishReadFlight:ticket result:result error:error];};
    }
    NSUInteger generation = _generation;CFTimeInterval started=CACurrentMediaTime();
    __block DGResult pending=response;__block dispatch_source_t deadline=nil;
    void (^deliver)(NSDictionary *, NSString *) = ^(NSDictionary *result, NSString *error) {
        DGResult callback=pending;pending=nil;if(deadline){dispatch_source_cancel(deadline);deadline=nil;}if(callback){if(error)DGDiagnostic(@"bridge.request_error",operation);callback(result,error);}
    };
    if(flight.kind==douglass::ReadFlightKind::start)_readDeliveries[@(flight.ticket)]=[deliver copy];
    // Includes queueing and JS execution. A stuck page may not strand a screen forever.
    deadline=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,dispatch_get_main_queue());
    dispatch_source_set_timer(deadline,dispatch_time(DISPATCH_TIME_NOW,32*NSEC_PER_SEC),DISPATCH_TIME_FOREVER,100*NSEC_PER_MSEC);
    dispatch_source_set_event_handler(deadline,^{deliver(nil,@"请求超时，请稍后刷新或打开登录网页完成验证");});dispatch_resume(deadline);
    __weak DGBridge *weakSelf = self;
    void (^execute)(NSString *) = ^(NSString *error) {
        DGBridge *self = weakSelf;
        if (!pending) return;
        if (!self || error) { deliver(nil, error ?: @"网页已关闭"); return; }
        if (generation != self->_generation) { deliver(nil, @"账号状态已变化，请刷新"); return; }
        CFTimeInterval sent=CACurrentMediaTime();
        [self->_web callAsyncJavaScript:@"return await window.DouGlass.request(operation, params);"
            arguments:@{@"operation": operation, @"params": parameters} inFrame:nil inContentWorld:WKContentWorld.pageWorld
            completionHandler:^(id value, NSError *failure) {
                DGBridge *self = weakSelf;
                if (!self || generation != self->_generation) { deliver(nil, @"账号状态已变化，请刷新"); return; }
                NSDictionary *result = [value isKindOfClass:NSDictionary.class] ? value : nil;
                if(([operation isEqualToString:@"profile"]||[operation isEqualToString:@"userProfile"])&&result[@"nickname"])result=DGNormalizeWebPerson(result);
                CFTimeInterval received=CACurrentMediaTime();BOOL rawWorks=result[@"workCards"]!=nil,raw=rawWorks||result[@"peopleRows"]!=nil||result[@"danmakuRows"]!=nil||result[@"commentPayload"]!=nil;
                DGNormalizeWebPage(result,^(NSDictionary *native){
                    DGBridge *self=weakSelf;if(!self||generation!=self->_generation){deliver(nil,@"账号状态已变化，请刷新");return;}if(!pending)return;
                    NSString *message=[native[@"error"]isKindOfClass:NSString.class]?native[@"error"]:nil;
                    if(failure||!native)message=@"网页请求未完成，请刷新或在登录网页完成验证";
                    if(douglass::retryCommentRead(String(operation),String(native[@"commentStage"]),std::max(1LL,Number(parameters[@"nativeAttempt"])),[native[@"verificationRequired"]boolValue],[native[@"authenticationExpired"]boolValue])){
                        NSMutableDictionary *retry=[parameters mutableCopy];retry[@"nativeAttempt"]=@2;
                        [self request:operation parameters:retry completion:^(NSDictionary *second,NSString *error){
                            DGBridge *owner=weakSelf;if(!owner||generation!=owner->_generation||!pending){deliver(nil,@"账号状态已变化，请刷新");return;}
                            NSMutableDictionary *merged=[second mutableCopy]?:[NSMutableDictionary dictionary];DGCopyNativeComments(second,merged);merged[@"firstSchema"]=native[@"schema"]?:@"";merged[@"firstStage"]=native[@"commentStage"]?:@"request";merged[@"attempt"]=@2;merged[@"networkMs"]=@(Number(native[@"networkMs"])+Number(second[@"networkMs"]));deliver(merged,error);
                        }];return;
                    }
                    if(!message)self->_readFlights.completed(String(operation));
                    if(rawWorks&&!message)DGIndexMusicWorks(Array(native[@"items"]));
                    if(raw||[operation isEqualToString:@"searchUsers"]||[operation isEqualToString:@"suggest"])DGDiagnostic([operation isEqualToString:@"danmaku"]?@"danmaku.bridge":@"search.bridge",[NSString stringWithFormat:@"operation=%@ queue_ms=%.1f web_ms=%.1f native_ms=%.1f rows=%lu success=%d",operation,(sent-started)*1000,(received-sent)*1000,(CACurrentMediaTime()-received)*1000,(unsigned long)DGCommentRowCount(native),!message]);
                    deliver(native,message);
                    if([native[@"verificationRequired"]boolValue]&&![operation isEqualToString:@"suggest"]&&![parameters[@"_backgroundSearch"] boolValue])dispatch_async(dispatch_get_main_queue(),^{DGOpenVerification(self,operation,parameters);});
                    if(!message&&[operation isEqualToString:@"profile"]&&[native[@"loggedIn"]boolValue])DGSessionCapture(nil);
                });
            }];
    };
    if (_ready) execute(nil); else [_waiters addObject:[execute copy]];
}
- (void)signOut:(void (^)(void))completion {
    DGSessionForget();
    ++_generation; _ready = NO;_failure=nil;[self cancelReadFlights:@"已退出当前账号"];
    [self finishProfile:nil error:@"已退出当前账号"];
    [_web stopLoading];
    [self flush:@"已退出当前账号"];
    [WKWebsiteDataStore.defaultDataStore removeDataOfTypes:WKWebsiteDataStore.allWebsiteDataTypes modifiedSince:NSDate.distantPast completionHandler:^{
        [self reload];
        completion();
    }];
}
@end
