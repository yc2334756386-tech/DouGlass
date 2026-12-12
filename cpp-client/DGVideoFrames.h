#pragma once
#import <AVFoundation/AVFoundation.h>
#import <AVFoundation/AVSampleBufferVideoRenderer.h>

void DGPrepareVideoFrameOutput(AVPlayerItem *item);
void DGSetVideoFrameRenderer(AVPlayerItem *item, AVSampleBufferVideoRenderer *renderer);
CVPixelBufferRef DGCopyVideoFrame(AVPlayerItem *item, CFTimeInterval hostTime, CMTime *presentationTime) CF_RETURNS_RETAINED;
void DGReleaseVideoFrameCache(AVPlayerItem *item);
