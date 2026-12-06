#import "DGCommon.h"
#include "WorkInteractions.hpp"

@interface DGInteraction : NSObject
@property(nonatomic,strong) DGBridge *bridge;
@property(nonatomic,weak) UIViewController *presenter;
@property(nonatomic,copy) NSString *identifier;
- (void)seed:(NSDictionary *)record;
- (void)select:(BOOL)add kind:(NSString *)kind;
@end

static NSMutableDictionary<NSString *,DGInteraction *> *DGInteractionEntries(void) {
    static NSMutableDictionary *entries;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ entries = [NSMutableDictionary dictionary]; });
    return entries;
}

@implementation DGInteraction {
    douglass::OptimisticToggle _like, _collect;
}
- (void)seed:(NSDictionary *)record {
    _like.reset([record[@"liked"] boolValue], Number(record[@"likes"]));
    _collect.reset([record[@"collected"] boolValue], Number(record[@"collects"]));
}
- (void)publishWithInterest:(int)interest {
    const auto like = _like.snapshot();
    const auto collect = _collect.snapshot();
    [NSNotificationCenter.defaultCenter postNotificationName:@"DouGlassWorkStateChanged" object:nil userInfo:@{
        @"id":self.identifier, @"liked":@(like.selected), @"collected":@(collect.selected),
        @"likes":@(like.count), @"collects":@(collect.count),
        @"pendingLike":@(like.pending), @"pendingCollect":@(collect.pending), @"recommendationInterest":@(interest)
    }];
}
- (void)send:(NSString *)kind {
    const bool isLike = [kind isEqualToString:@"digg"];
    auto &toggle = isLike ? _like : _collect;
    const auto request = toggle.beginRequest();
    if (!request) return;
    [self publishWithInterest:0];
    [self.bridge request:kind parameters:@{@"id":self.identifier, @"add":@(*request)} completion:^(NSDictionary *result, NSString *error) {
        if (DGInteractionEntries()[self.identifier] != self) return;
        const BOOL confirmed = !error && [result[@"ok"] boolValue];
        (isLike ? self->_like : self->_collect).finishRequest(confirmed);
        if (!confirmed) DGToast(self.presenter, error ?: @"平台未确认操作，已恢复显示；请稍后核对");
        [self publishWithInterest:confirmed&&*request?(isLike?2:3):0];
        if (confirmed) [self send:kind];
    }];
}
- (void)select:(BOOL)add kind:(NSString *)kind {
    ([kind isEqualToString:@"digg"] ? _like : _collect).select(add);
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    [self publishWithInterest:0];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (DGInteractionEntries()[self.identifier] == self) [self send:kind];
    });
}
@end

void DGOptimisticAction(DGBridge *bridge, UIViewController *presenter, NSDictionary *snapshot, NSString *kind, BOOL add) {
    NSString *identifier = Text(String(snapshot[@"id"]));
    if (!identifier.length) return;
    DGInteraction *state = DGInteractionEntries()[identifier];
    if (!state) {
        state = [DGInteraction new];
        state.identifier = identifier;
        [state seed:snapshot];
        DGInteractionEntries()[identifier] = state;
    }
    state.bridge = bridge;
    state.presenter = presenter;
    [state select:add kind:kind];
}
void DGResetInteractions(void) { [DGInteractionEntries() removeAllObjects]; }
