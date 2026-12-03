#pragma once
#import "DGCommon.h"

@interface DGImageMotion : NSObject
@property(nonatomic,readonly,getter=isPlaying) BOOL playing;
@property(nonatomic,copy) NSString *source;
- (void)prepareURL:(NSString *)url;
- (BOOL)isPreparedForURL:(NSString *)url;
- (void)playURL:(NSString *)url inImage:(UIImageView *)image completion:(void (^)(BOOL))completion;
- (void)setPlaybackPaused:(BOOL)paused;
- (AVAsset *)displayedFrameAssetAtTime:(CMTime *)time;
- (void)stop;
@end

void DGSavePhotoBatch(UIViewController *host, NSArray *images, NSArray *motions);
void DGConfirmMediaSave(UIViewController *host, NSString *image, NSString *motion, BOOL gif);
