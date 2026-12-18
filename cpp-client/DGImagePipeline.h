#pragma once
#import <UIKit/UIKit.h>

@interface DGDecodedImage : NSObject
@property(nonatomic,strong) UIImage *poster;
@property(nonatomic,copy) NSArray<UIImage *> *frames;
@property(nonatomic,copy) NSArray<NSNumber *> *times;
@property(nonatomic) double duration;
@property(nonatomic) BOOL gif;
@property(nonatomic) NSUInteger cost;
@property(nonatomic) BOOL animationDeferred;
@property(nonatomic,strong) id animationLease;
@end
FOUNDATION_EXPORT NSString *const DGAnimationBudgetAvailable;

// These functions are main-thread owned. Delivery is always asynchronous.
uint64_t DGRequestImage(NSString *url,NSUInteger pixels,BOOL animated,BOOL lowPriority,
                       void (^completion)(DGDecodedImage *image));
void DGCancelImageRequest(uint64_t ticket);
DGDecodedImage *DGCachedImage(NSString *url,NSUInteger pixels,BOOL animated);
void DGPurgeDecodedImages(void);
