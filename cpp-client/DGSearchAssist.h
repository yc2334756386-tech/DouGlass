#pragma once
#import "DGCommon.h"
@interface DGSearchAssist:UIView
@property(nonatomic,copy) void (^selected)(NSString *keyword);
@property(nonatomic,copy) void (^fill)(NSString *keyword);
@property(nonatomic,copy) dispatch_block_t onHistoryChanged;
@property(nonatomic) NSUInteger historyLimit;
@property(nonatomic) BOOL twoColumnHistory;
@property(nonatomic,readonly) CGFloat preferredHeight;
- (instancetype)initWithBridge:(DGBridge *)bridge;
- (void)setPresented:(BOOL)presented;
- (void)keyword:(NSString *)keyword;
- (void)remember:(NSString *)keyword;
@end
