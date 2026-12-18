#pragma once
#import <AVFoundation/AVFoundation.h>

@interface DGHoldDiagnostics : NSObject
- (instancetype)initWithPlayer:(AVPlayer *)player layer:(AVPlayerLayer *)layer;
- (BOOL)active;
- (void)event:(NSString *)name detail:(NSString *)detail;
- (void)commandRate:(double)rate path:(NSString *)path;
- (void)commandReturned;
- (void)endGesture:(NSString *)reason;
- (void)finish:(NSString *)reason;
@end
