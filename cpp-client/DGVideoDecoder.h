#pragma once
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AVFoundation/AVSampleBufferDisplayLayer.h>

extern NSString *const DGVideoDecoderKey;
enum class DGVideoDecodeMode : NSInteger { automatic, software, hardware };
DGVideoDecodeMode DGVideoDecodePreference();

@interface DGVideoDecoder : NSObject
@property(nonatomic,readonly) AVSampleBufferDisplayLayer *layer;
@property(nonatomic,readonly) BOOL primed;
@property(nonatomic,copy) void (^updated)(void);
@property(nonatomic,copy) void (^failed)(OSStatus status);
- (instancetype)initWithItem:(AVPlayerItem *)item mode:(DGVideoDecodeMode)mode;
- (void)active:(BOOL)active;
- (void)reset;
- (void)stop;
- (void)layoutInBounds:(CGRect)bounds gravity:(AVLayerVideoGravity)gravity;
@end
