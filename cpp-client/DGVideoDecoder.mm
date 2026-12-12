#import "DGVideoDecoder.h"
#import "DGDiagnostics.h"
#import <AVFoundation/AVSampleBufferGenerator.h>
#import <AVFoundation/AVSampleBufferVideoRenderer.h>
#import <AVFoundation/AVSampleCursor.h>
#import <QuartzCore/QuartzCore.h>
#import <VideoToolbox/VideoToolbox.h>
#include <algorithm>
#include <cmath>
#include <atomic>

NSString *const DGVideoDecoderKey=@"douglass.videoDecoder";

DGVideoDecodeMode DGVideoDecodePreference() {
    const NSInteger value=[NSUserDefaults.standardUserDefaults integerForKey:DGVideoDecoderKey];
    return static_cast<DGVideoDecodeMode>(std::clamp<NSInteger>(value,0,2));
}

// The worker owns the sample cursor and decoder. AVPlayer's audio continues to
// provide the clock for pause, scrubbing and changes in playback speed.
@interface DGCompressedVideo : NSObject
@property(nonatomic,readonly) CGAffineTransform transform;
- (instancetype)initWithTrack:(AVAssetTrack *)track mode:(DGVideoDecodeMode)mode;
- (OSStatus)queueFramesAt:(CMTime)position horizon:(double)horizon
                 renderer:(AVSampleBufferVideoRenderer *)renderer
                   queued:(BOOL *)queued reset:(BOOL)reset;
@end

struct DGDecodedSample {
    AVSampleBufferVideoRenderer *__unsafe_unretained renderer;
    BOOL queued=NO;
    OSStatus error=noErr;
};

static void DGOutputDecodedSample(void *,void *context,OSStatus status,VTDecodeInfoFlags,
                                  CVImageBufferRef pixels,CMTime timestamp,CMTime duration) {
    if(!context)return;
    auto &result=*static_cast<DGDecodedSample *>(context);
    if(status!=noErr){result.error=status;return;}
    if(!pixels||!CMTIME_IS_NUMERIC(timestamp))return;
    CMVideoFormatDescriptionRef format=nullptr;
    status=CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault,pixels,&format);
    if(status!=noErr){result.error=status;return;}
    CMSampleTimingInfo timing{duration,timestamp,kCMTimeInvalid};
    CMSampleBufferRef frame=nullptr;
    status=CMSampleBufferCreateReadyWithImageBuffer(kCFAllocatorDefault,pixels,format,&timing,&frame);
    CFRelease(format);
    if(status!=noErr){result.error=status;return;}
    [result.renderer enqueueSampleBuffer:frame];
    CFRelease(frame);
    result.queued=YES;
}

@implementation DGCompressedVideo {
    AVAssetTrack *_track;
    AVSampleBufferGenerator *_generator;
    AVSampleCursor *_cursor;
    VTDecompressionSessionRef _session;
    CMFormatDescriptionRef _format;
    CMTime _lastDecodeTime;
    BOOL _exhausted;
    DGVideoDecodeMode _mode;
}
- (instancetype)initWithTrack:(AVAssetTrack *)track mode:(DGVideoDecodeMode)mode {
    if((self=[super init])){
        _track=track;
        _mode=mode;
        _transform=track.preferredTransform;
        _generator=[[AVSampleBufferGenerator alloc]initWithAsset:track.asset timebase:nullptr];
    }
    return self;
}
- (void)clearSession {
    if(_session){VTDecompressionSessionInvalidate(_session);CFRelease(_session);_session=nullptr;}
    if(_format){CFRelease(_format);_format=nullptr;}
}
- (void)dealloc {[self clearSession];}
- (OSStatus)useFormat:(CMFormatDescriptionRef)format {
    if(_session&&CMFormatDescriptionEqual(_format,format))return noErr;
    [self clearSession];
    NSDictionary *specification=_mode==DGVideoDecodeMode::hardware
        ?@{(__bridge NSString *)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder:@YES}
        :@{(__bridge NSString *)kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder:@NO};
    NSDictionary *attributes=@{(__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey:@{}};
    VTDecompressionOutputCallbackRecord callback{DGOutputDecodedSample,nullptr};
    OSStatus status=VTDecompressionSessionCreate(kCFAllocatorDefault,format,
        (__bridge CFDictionaryRef)specification,(__bridge CFDictionaryRef)attributes,&callback,&_session);
    if(status!=noErr)return status;
    _format=(CMFormatDescriptionRef)CFRetain(format);
    VTSessionSetProperty(_session,kVTDecompressionPropertyKey_RealTime,kCFBooleanTrue);
    DGDiagnostic(@"playback.decoder",_mode==DGVideoDecodeMode::hardware?@"active=hardware":@"active=software");
    return noErr;
}
- (void)seek:(CMTime)position {
    [self clearSession];
    _exhausted=NO;
    _cursor=[_track makeSampleCursorWithPresentationTimeStamp:position];
    for(unsigned count=0;count<720&&_cursor&&!_cursor.currentSampleSyncInfo.sampleIsFullSync;count++){
        if([_cursor stepInDecodeOrderByCount:-1]==0)break;
    }
    if(!_cursor||!_cursor.currentSampleSyncInfo.sampleIsFullSync)
        _cursor=[_track makeSampleCursorAtFirstSampleInDecodeOrder];
    _lastDecodeTime=kCMTimeInvalid;
}
- (OSStatus)queueFramesAt:(CMTime)position horizon:(double)horizon
                 renderer:(AVSampleBufferVideoRenderer *)renderer
                   queued:(BOOL *)queued reset:(BOOL)reset {
    if(reset)[self seek:position];
    if(!_cursor)return kVTVideoDecoderUnsupportedDataFormatErr;
    const double now=CMTimeGetSeconds(position);
    for(unsigned count=0;count<32&&!_exhausted&&renderer.readyForMoreMediaData;count++){
        const CMTime dts=_cursor.decodeTimeStamp;
        const double decodeSeconds=CMTimeGetSeconds(dts);
        if(std::isfinite(decodeSeconds)&&decodeSeconds>now+horizon&&CMTIME_IS_VALID(_lastDecodeTime))break;
        AVSampleBufferRequest *request=[[AVSampleBufferRequest alloc]initWithStartCursor:_cursor];
        CMSampleBufferRef sample=[_generator createSampleBufferForRequest:request error:nil];
        if(!sample)return kVTVideoDecoderBadDataErr;
        OSStatus status=[self useFormat:CMSampleBufferGetFormatDescription(sample)];
        if(status==noErr){
            double pts=CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample));
            const double duration=CMTimeGetSeconds(CMSampleBufferGetDuration(sample));
            const BOOL earlier=std::isfinite(pts)&&pts+(std::isfinite(duration)&&duration>0?duration:.04)<now-.002;
            DGDecodedSample result{renderer};
            VTDecodeInfoFlags info=0;
            // With neither asynchronous nor temporal processing enabled, the
            // callback has completed when DecodeFrame returns.
            status=VTDecompressionSessionDecodeFrame(_session,sample,
                earlier?kVTDecodeFrame_DoNotOutputFrame:0,&result,&info);
            if(status==noErr)status=result.error;
            *queued|=result.queued;
        }
        CFRelease(sample);
        if(status!=noErr)return status;
        _lastDecodeTime=dts;
        _exhausted=[_cursor stepInDecodeOrderByCount:1]==0;
    }
    return noErr;
}
@end

@implementation DGVideoDecoder {
    __weak AVPlayerItem *_item;
    NSArray<AVPlayerItemTrack *> *_disabledTracks;
    DGCompressedVideo *_video; // Accessed only on the decode queue.
    AVAssetTrack *_track;
    DGVideoDecodeMode _mode;
    dispatch_queue_t _queue;
    NSTimer *_timer;
    std::atomic_uint _revision;
    BOOL _busy,_reset,_flushing,_stopped;
    CFTimeInterval _pendingSince;
    double _lastPosition;
    CGAffineTransform _orientation;
}
- (instancetype)initWithItem:(AVPlayerItem *)item mode:(DGVideoDecodeMode)mode {
    AVAssetTrack *track=nil;
    BOOL hasAudio=NO;
    NSMutableArray<AVPlayerItemTrack *> *videoTracks=[NSMutableArray array];
    for(AVPlayerItemTrack *itemTrack in item.tracks){
        if(!itemTrack.enabled)continue;
        AVAssetTrack *assetTrack=itemTrack.assetTrack;
        if([assetTrack.mediaType isEqualToString:AVMediaTypeAudio])hasAudio=YES;
        if([assetTrack.mediaType isEqualToString:AVMediaTypeVideo]){
            if(!track)track=assetTrack;
            [videoTracks addObject:itemTrack];
        }
    }
    if(!track||!hasAudio||!item.timebase)return nil;
    if((self=[super init])){
        _item=item;
        _track=track;
        _mode=mode;
        _orientation=CGAffineTransformIdentity;
        _lastPosition=NAN;
        _revision.store(0);
        _queue=dispatch_queue_create("io.douglass.video.decode",DISPATCH_QUEUE_SERIAL);
        _layer=[AVSampleBufferDisplayLayer layer];
        _layer.controlTimebase=item.timebase;
        _layer.masksToBounds=YES;
        _disabledTracks=videoTracks.copy;
        for(AVPlayerItemTrack *videoTrack in _disabledTracks)videoTrack.enabled=NO;
        _reset=YES;
        _pendingSince=CACurrentMediaTime();
    }
    return self;
}
- (void)active:(BOOL)value {
    if(value&&!_stopped){
        if(_timer)return;
        _pendingSince=CACurrentMediaTime();
        __weak DGVideoDecoder *weak=self;
        _timer=[NSTimer timerWithTimeInterval:.05 repeats:YES block:^(NSTimer *timer){[weak pump];}];
        [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
        [self pump];
    }else{
        [_timer invalidate];
        _timer=nil;
    }
}
- (void)reset {
    if(_stopped)return;
    ++_revision;
    _primed=NO;
    _reset=YES;
    _lastPosition=NAN;
    _pendingSince=CACurrentMediaTime();
    [self pump];
}
- (void)stop {
    if(_stopped)return;
    _stopped=YES;
    ++_revision;
    [self active:NO];
    for(AVPlayerItemTrack *track in _disabledTracks)track.enabled=YES;
    _disabledTracks=nil;
    [_layer removeFromSuperlayer];
}
- (void)dealloc {[_timer invalidate];}
- (void)layoutInBounds:(CGRect)bounds gravity:(AVLayerVideoGravity)gravity {
    const BOOL rotated=fabs(_orientation.b)>fabs(_orientation.a);
    const CGSize size=rotated?CGSizeMake(bounds.size.height,bounds.size.width):bounds.size;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _layer.bounds=(CGRect){CGPointZero,size};
    _layer.position=CGPointMake(CGRectGetMidX(bounds),CGRectGetMidY(bounds));
    _layer.videoGravity=gravity;
    _layer.affineTransform=_orientation;
    [CATransaction commit];
}
- (void)pump {
    AVPlayerItem *item=_item;
    if(_stopped||!_timer||!item)return;
    AVSampleBufferVideoRenderer *renderer=_layer.sampleBufferRenderer;
    if(renderer.status==AVQueuedSampleBufferRenderingStatusFailed||
       (!_primed&&CACurrentMediaTime()-_pendingSince>4)){
        if(self.failed)self.failed((OSStatus)(renderer.error?renderer.error.code:kVTVideoDecoderNotAvailableNowErr));
        return;
    }
    if(_busy||_flushing)return;
    if(!item.timebase)return;
    if(_layer.controlTimebase!=item.timebase)_layer.controlTimebase=item.timebase;
    CMTime position=item.currentTime;
    double seconds=CMTimeGetSeconds(position);
    if(!std::isfinite(seconds))return;
    if(std::isfinite(_lastPosition)&&(seconds<_lastPosition-.12||seconds>_lastPosition+.8)){
        [self reset];
        return;
    }
    _lastPosition=seconds;
    if(_primed&&CMTimebaseGetRate(item.timebase)==0&&!renderer.requiresFlushToResumeDecoding)return;
    const unsigned revision=_revision.load();
    if(renderer.requiresFlushToResumeDecoding&&!_reset){[self reset];return;}
    if(_reset){
        _flushing=YES;
        __weak DGVideoDecoder *weak=self;
        [renderer flushWithRemovalOfDisplayedImage:YES completionHandler:^{
            dispatch_async(dispatch_get_main_queue(),^{
                DGVideoDecoder *decoder=weak;
                if(!decoder)return;
                decoder->_flushing=NO;
                if(revision==decoder->_revision.load())[decoder decodeAt:position revision:revision reset:YES];
                else [decoder pump];
            });
        }];
        return;
    }
    [self decodeAt:position revision:revision reset:NO];
}
- (void)decodeAt:(CMTime)position revision:(unsigned)revision reset:(BOOL)reset {
    if(_stopped||!_timer)return;
    _reset=NO;
    _busy=YES;
    CMTimebaseRef timebase=_layer.controlTimebase;
    const double horizon=.18*std::max(1.,timebase?CMTimebaseGetRate(timebase):1.);
    AVSampleBufferVideoRenderer *renderer=_layer.sampleBufferRenderer;
    dispatch_async(_queue,^{@autoreleasepool{
        if(revision!=self->_revision.load()){
            dispatch_async(dispatch_get_main_queue(),^{self->_busy=NO;[self pump];});
            return;
        }
        if(!self->_video)self->_video=[[DGCompressedVideo alloc]initWithTrack:self->_track mode:self->_mode];
        BOOL queued=NO;
        const OSStatus status=[self->_video queueFramesAt:position horizon:horizon renderer:renderer queued:&queued reset:reset];
        CGAffineTransform orientation=self->_video.transform;
        orientation.tx=orientation.ty=0;
        dispatch_async(dispatch_get_main_queue(),^{
            self->_busy=NO;
            if(self->_stopped||revision!=self->_revision.load()){[self pump];return;}
            if(status!=noErr){if(self.failed)self.failed(status);return;}
            self->_orientation=orientation;
            const BOOL justPrimed=queued&&!self->_primed;
            self->_primed|=queued;
            if((justPrimed||!self.layer.readyForDisplay)&&self.updated)self.updated();
        });
    }});
}
@end
