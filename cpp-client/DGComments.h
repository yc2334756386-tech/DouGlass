#pragma once
#import "DGCommon.h"
typedef NS_ENUM(NSInteger,DGCommentDragPhase) {
    DGCommentDragBegan, DGCommentDragChanged, DGCommentDragDismissed, DGCommentDragCancelled
};
// Fixed-height child panel. The owner supplies its frame and close action;
// opening comments does not alter playback or introduce sheet detents.
@interface DGComments : UIViewController
@property(nonatomic,copy) NSString *coverURL;
@property(nonatomic) NSInteger expectedCount;
@property(nonatomic) BOOL photoWork;
@property(nonatomic,copy) void (^closeAction)(void);
@property(nonatomic,copy) void (^profileAction)(NSString *sec,NSString *name);
@property(nonatomic,copy) void (^dragAction)(CGFloat offset,DGCommentDragPhase phase);
- (instancetype)initWithBridge:(DGBridge *)bridge work:(NSString *)work parent:(NSString *)parent;
- (void)setWorkAuthorID:(NSString *)sec uid:(NSString *)uid;
- (void)focusComment:(NSString *)identifier parent:(NSString *)parent;
- (void)rememberPosition;
- (void)restorePosition;
@end
