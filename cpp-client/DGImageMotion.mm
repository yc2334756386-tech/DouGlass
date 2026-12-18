#import "DGImageMotion.h"
#import "DGDiagnostics.h"
#include "PlayerCore.hpp"
#import <QuartzCore/QuartzCore.h>

@interface DGImageMotionView : UIView
@end

@implementation DGImageMotionView
+ (Class)layerClass { return AVPlayerLayer.class; }
@end

static char DGImageMotionStatus;
static char DGImageMotionFirstFrame;
static constexpr CGFloat DGImageMotionScale=douglass::MotionPlaybackCore::scale;

@implementation DGImageMotion {
    NSString *_url;
    AVPlayer *_player;
    AVPlayerLayer *_layer;
    UIView *_surface;
    __weak UIImageView *_image;
    id _end, _failure, _stall;
    void (^_completion)(BOOL);
    douglass::MotionPlaybackCore _core;

}

- (BOOL)isPlaying { return _core.state().playing; }
- (AVAsset *)displayedFrameAssetAtTime:(CMTime *)time {
    if(!_core.state().displayedFirstFrame||!_layer.readyForDisplay)return nil;
    CMTime position=_player.currentTime;
    if(!CMTIME_IS_NUMERIC(position))return nil;
    *time=position;
    return _player.currentItem.asset;
}
- (void)updateEmbeddedAudio:(BOOL)active {
    if(!_core.audio(active))return;
    _player.muted=!active;
    [self trace:@"image.motion.audio" note:active?@"embedded=1":@"embedded=0"];
}
- (void)trace:(NSString *)event note:(NSString *)note {
    if(!DGDiagnosticEnabled())return;
    CFTimeInterval now=CACurrentMediaTime();
    DGDiagnostic(event,[NSString stringWithFormat:@"source=%@ prepared_ms=%.0f request_ms=%.0f command_ms=%.0f item=%ld player=%ld warm=%d first_frame=%d %@",
        self.source?:@"unknown",_core.state().preparedAt?(now-_core.state().preparedAt)*1000:0,_core.state().requestedAt?(now-_core.state().requestedAt)*1000:0,
        _core.state().commandAt?(now-_core.state().commandAt)*1000:0,(long)_player.currentItem.status,(long)_player.status,
        _core.state().prerolled,_core.state().displayedFirstFrame,note?:@""]);
}
- (BOOL)isPreparedForURL:(NSString *)url {
    return url.length && [_url isEqualToString:url] && _player.currentItem.status != AVPlayerItemStatusFailed;
}

- (void)prepareURL:(NSString *)url {
    if ([self isPreparedForURL:url]) return;
    [self stop];
    if (!url.length) return;
    _url=[url copy];
    _core.prepared(CACurrentMediaTime());
    AVPlayerItem *item=[AVPlayerItem playerItemWithAsset:Asset(url)];
    item.preferredForwardBufferDuration=.6;
    _player=[AVPlayer playerWithPlayerItem:item];
    _player.muted=YES;
    _player.automaticallyWaitsToMinimizeStalling=NO;
    [_player addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:&DGImageMotionStatus];
    [item addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:&DGImageMotionStatus];
    __weak DGImageMotion *weak=self;
    NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
    _end=[center addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:item queue:NSOperationQueue.mainQueue
         usingBlock:^(NSNotification *note){[weak finish:note.object success:YES];}];
    _failure=[center addObserverForName:AVPlayerItemFailedToPlayToEndTimeNotification object:item queue:NSOperationQueue.mainQueue
         usingBlock:^(NSNotification *note){[weak trace:@"image.motion.failure" note:@"phase=playback"];[weak finish:note.object success:NO];}];
    _stall=[center addObserverForName:AVPlayerItemPlaybackStalledNotification object:item queue:NSOperationQueue.mainQueue
         usingBlock:^(NSNotification *note){
            if(weak.isPlaying)[weak trace:@"image.motion.stalled" note:nil];
         }];
    [self trace:@"image.motion.prepare" note:nil];
    [self playerStateChanged];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    const bool firstFrame=context==&DGImageMotionFirstFrame;
    if (!firstFrame && context!=&DGImageMotionStatus) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    __weak DGImageMotion *weak=self;
    __weak id observed=object;
    dispatch_async(dispatch_get_main_queue(),^{
        DGImageMotion *view=weak;
        id source=observed;
        if (!view || !source) return;
        if (firstFrame) {
            if (source==view->_layer) [view displayFirstFrame];
        } else if (source==view->_player || source==view->_player.currentItem) {
            [view playerStateChanged];
        }
    });
}

- (void)displayFirstFrame {
    if(!_core.firstFrame(_layer.readyForDisplay,CACurrentMediaTime()))return;
    [self trace:@"image.motion.first_frame" note:_image.image?@"poster=1":@"poster=0"];
    if (UIAccessibilityIsReduceMotionEnabled()) {
        _surface.alpha=1;
        return;
    }
    [UIView animateWithDuration:douglass::MotionPlaybackCore::introDuration delay:0
        options:UIViewAnimationOptionCurveEaseOut|UIViewAnimationOptionAllowUserInteraction
        animations:^{
            self->_surface.alpha=1;
            self->_surface.transform=CGAffineTransformMakeScale(DGImageMotionScale,DGImageMotionScale);
        }
        completion:nil];
}

- (void)playerStateChanged {
 if(!_player)return;
 const auto action=_core.observe(_player.status==AVPlayerStatusReadyToPlay&&_player.currentItem.status==AVPlayerItemStatusReadyToPlay,_player.status==AVPlayerStatusFailed||_player.currentItem.status==AVPlayerItemStatusFailed,CACurrentMediaTime());
 if(action==douglass::MotionAction::fail){NSError *error=_player.currentItem.error?:_player.error;[self trace:@"image.motion.failure" note:[NSString stringWithFormat:@"phase=item error_code=%ld",(long)error.code]];[self finish:_player.currentItem success:NO];return;}
 if(action==douglass::MotionAction::start){
  for(AVPlayerItemTrack *track in _player.currentItem.tracks)if(track.enabled&&[track.assetTrack.mediaType isEqualToString:AVMediaTypeAudio]){_core.hasAudio(true);break;}
  [self updateEmbeddedAudio:_core.state().hasEmbeddedAudio];[self trace:@"image.motion.start" note:nil];[_player playImmediatelyAtRate:1];
 }else if(action==douglass::MotionAction::preroll){
  __weak DGImageMotion *weak=self;__weak AVPlayer *prepared=_player;
  [_player prerollAtRate:1 completionHandler:^(BOOL complete){dispatch_async(dispatch_get_main_queue(),^{DGImageMotion *view=weak;AVPlayer *player=prepared;if(!view||!player||player!=view->_player||!view->_core.completePreroll(complete))return;[view trace:@"image.motion.preroll" note:complete?@"result=ready":@"result=incomplete"];});}];
 }
}

- (void)playURL:(NSString *)url inImage:(UIImageView *)image completion:(void (^)(BOOL))completion {
    if (_core.state().playing) return;
    if (!url.length || !image.window) { if(completion)completion(NO); return; }
    [self prepareURL:url];
    const BOOL warming=_core.state().prerolling;_core.play(CACurrentMediaTime());
    _completion=[completion copy];
    _image=image;
    [self trace:@"image.motion.request" note:_core.state().rewindNeeded||_core.state().rewinding?@"rewind_pending=1":@"rewind_pending=0"];
    if(warming)[_player cancelPendingPrerolls];
    _surface=[[UIView alloc] initWithFrame:image.bounds];
    _surface.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    _surface.userInteractionEnabled=NO;
    _surface.alpha=UIAccessibilityIsReduceMotionEnabled()?1:.015;
    DGImageMotionView *video=[[DGImageMotionView alloc] initWithFrame:_surface.bounds];
    video.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    [_surface addSubview:video];
    _layer=(AVPlayerLayer *)video.layer;
    _layer.videoGravity=AVLayerVideoGravityResizeAspect;
    [_layer addObserver:self forKeyPath:@"readyForDisplay" options:NSKeyValueObservingOptionNew context:&DGImageMotionFirstFrame];
    [image insertSubview:_surface atIndex:0];
    if (_core.state().rewindNeeded || _core.state().rewinding) {
        [self rewind];
    } else {
        _layer.player=_player;
        [self playerStateChanged];
    }
    [self watchPlayback];
}

- (void)watchPlayback {
    const NSUInteger token=_core.watch();
    __weak DGImageMotion *weak=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,6*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        DGImageMotion *view=weak;
        if(view&&view->_core.timeout(token,true,view->_layer.readyForDisplay)){
            [view trace:@"image.motion.timeout" note:@"phase=first_frame"];
            [view finish:view->_player.currentItem success:NO];
        }
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,15*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        DGImageMotion *view=weak;
        if(view&&view->_core.timeout(token,false,view->_layer.readyForDisplay)){
            [view trace:@"image.motion.timeout" note:@"phase=duration"];
            [view finish:view->_player.currentItem success:NO];
        }
    });
}

- (void)setPlaybackPaused:(BOOL)paused {
    if(!_core.pause(paused))return;
    [self trace:@"image.motion.pause" note:paused?@"paused=1":@"paused=0"];
    if (paused) {
        [_player pause];
        [self updateEmbeddedAudio:NO];
        return;
    }
    if (_core.state().started) {
        [self updateEmbeddedAudio:_core.state().hasEmbeddedAudio];
        [_player playImmediatelyAtRate:1];
    } else [self playerStateChanged];
    [self displayFirstFrame];
    [self watchPlayback];
}

- (void)rewind {
    if(!_core.beginRewind())return;
    __weak DGImageMotion *weak=self;
    __weak AVPlayer *prepared=_player;
    [_player seekToTime:kCMTimeZero toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished){
        dispatch_async(dispatch_get_main_queue(),^{
            DGImageMotion *view=weak;AVPlayer *player=prepared;
            if(!view||!player||view->_player!=player)return;
            view->_core.rewound(finished);
            if(!finished){
                if(view->_core.state().playing)[view finish:player.currentItem success:NO];
                else [view stop];
                return;
            }
            if(view->_core.state().playing)view->_layer.player=player;
            [view playerStateChanged];
        });
    }];
}

- (void)finish:(AVPlayerItem *)item success:(BOOL)success {
    if(!item||item!=_player.currentItem||!_core.beginFinish())return;
    [_player pause];
    [self updateEmbeddedAudio:NO];
    const BOOL dissolve=success&&_surface&&_image.image&&!UIAccessibilityIsReduceMotionEnabled();
    [self trace:@"image.motion.finish" note:[NSString stringWithFormat:@"success=%d crossfade=%d visible_ms=%.0f",
        success,dissolve,_core.state().firstFrameAt?(CACurrentMediaTime()-_core.state().firstFrameAt)*1000:0]];
    NSUInteger sequence=_core.state().sequence;
    __weak DGImageMotion *weak=self;
    void (^done)(void)=^{
        DGImageMotion *view=weak;
        if(!view||view->_core.state().sequence!=sequence)return;
        void (^completion)(BOOL)=view->_completion;
        if(success){
            [view removeSurface];
            view->_core.finished();view->_completion=nil;
            [view rewind];
        }else [view stop];
        if(completion)completion(success);
    };
    if(dissolve){
        [UIView animateWithDuration:douglass::MotionPlaybackCore::outroDuration delay:0
            options:UIViewAnimationOptionCurveEaseInOut|UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction
            animations:^{
                self->_surface.transform=CGAffineTransformIdentity;
                self->_surface.alpha=0;
            } completion:^(BOOL finished){done();}];
    }else done();
}

- (void)removeSurface {
    [_layer removeObserver:self forKeyPath:@"readyForDisplay" context:&DGImageMotionFirstFrame];
    _layer.player=nil;
    [_surface removeFromSuperview];
    _surface=nil;_layer=nil;_image=nil;
    _core.surfaceRemoved();
}

- (void)stop {
    if(_core.state().playing&&!_core.state().finishing)[self trace:@"image.motion.cancel" note:nil];
    [self updateEmbeddedAudio:NO];_core.stop();
    if(_end)[NSNotificationCenter.defaultCenter removeObserver:_end];
    if(_failure)[NSNotificationCenter.defaultCenter removeObserver:_failure];
    if(_stall)[NSNotificationCenter.defaultCenter removeObserver:_stall];
    _end=nil;_failure=nil;_stall=nil;_completion=nil;
    if(_player){
        [_player removeObserver:self forKeyPath:@"status" context:&DGImageMotionStatus];
        [_player.currentItem removeObserver:self forKeyPath:@"status" context:&DGImageMotionStatus];
        [_player cancelPendingPrerolls];
        [_player.currentItem cancelPendingSeeks];
        [_player.currentItem.asset cancelLoading];
        [_player pause];
    }
    [self removeSurface];
    [_player replaceCurrentItemWithPlayerItem:nil];
    _player=nil;_url=nil;
}

- (void)dealloc { [self stop]; }
@end
