#import "DGImagePipeline.h"
#import "DGCommon.h"
#import "DGDiagnostics.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include "ImageBudget.hpp"
#include "ImagePipelinePolicy.hpp"
#include <atomic>
#include <cstring>

@implementation DGDecodedImage
@end
NSString *const DGAnimationBudgetAvailable=@"DGAnimationBudgetAvailable";
static douglass::AnimationMemoryBudget &AnimationBudget(){static auto *budget=new douglass::AnimationMemoryBudget;return *budget;}
@interface DGAnimationLease:NSObject{
@public uint64_t ticket;BOOL resident;
}
@end
@implementation DGAnimationLease
- (void)dealloc{
 const auto released=AnimationBudget().release(ticket);if(!resident||!released)return;
 dispatch_async(dispatch_get_main_queue(),^{static BOOL pending=NO;if(pending)return;pending=YES;dispatch_after(dispatch_time(DISPATCH_TIME_NOW,150*NSEC_PER_MSEC),dispatch_get_main_queue(),^{pending=NO;[NSNotificationCenter.defaultCenter postNotificationName:DGAnimationBudgetAvailable object:nil];});});
}
@end

@interface DGImageJob : NSObject {
@public
    std::atomic_bool cancelled;
}
@property(nonatomic) uint64_t identifier;
@property(nonatomic) uint64_t cacheEpoch;
@property(nonatomic,copy) NSString *url,*key;
@property(nonatomic) NSUInteger pixels;
@property(nonatomic) BOOL animated;
@property(nonatomic) BOOL lowPriority;
@property(nonatomic,weak) NSURLSessionDataTask *task;
@property(nonatomic,strong) NSOperation *decode;
// Only the serial URLSession delegate queue reads or writes this buffer.
@property(nonatomic,strong) NSMutableData *bytes;
@end
@implementation DGImageJob
- (instancetype)init {if((self=[super init]))cancelled.store(false);return self;}
@end

static char DGImageJobKey;
static constexpr NSUInteger DGMaximumImageTransfer=24*1024*1024;

static DGDecodedImage *DecodeImage(NSData *data,DGImageJob *job) {
    if(job->cancelled.load(std::memory_order_relaxed)||!data.length)return nil;
    CGImageSourceRef source=CGImageSourceCreateWithData((__bridge CFDataRef)data,
        (__bridge CFDictionaryRef)@{(__bridge NSString *)kCGImageSourceShouldCache:@NO});
    if(!source)return nil;
    const size_t frames=CGImageSourceGetCount(source);
    const auto base=douglass::imageDecodePlan(job.pixels,frames,data.length,job.animated);
    douglass::AnimationMemoryBudget::Reservation reservation;DGAnimationLease *lease=nil;
    const NSUInteger requested=(job.pixels>640?8:3)*1024*1024;
    if(base.maximumFrames>1){reservation=AnimationBudget().reserve(requested);if(reservation.ticket){lease=[DGAnimationLease new];lease->ticket=reservation.ticket;}}
    const auto plan=base.maximumFrames<=1?base:reservation.ticket?douglass::imageDecodePlan(job.pixels,frames,data.length,YES,reservation.bytes):douglass::imageDecodePlan(MIN(job.pixels,480),frames,data.length,NO);
    NSDictionary *options=@{
        (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
        (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES,
        (__bridge NSString *)kCGImageSourceShouldCacheImmediately:@YES,
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@(plan.edge)};
    CGImageRef thumbnail=CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)options);
    DGDecodedImage *decoded=thumbnail?[DGDecodedImage new]:nil;
    if(thumbnail){
        decoded.poster=[UIImage imageWithCGImage:thumbnail];
        decoded.cost=CGImageGetBytesPerRow(thumbnail)*CGImageGetHeight(thumbnail);
        CGImageRelease(thumbnail);
    }
    decoded.gif=data.length>=6&&std::memcmp(data.bytes,"GIF8",4)==0;
    if(decoded&&plan.maximumFrames>1){
        NSMutableArray<UIImage *> *images=[NSMutableArray arrayWithObject:decoded.poster];
        NSMutableArray<NSNumber *> *starts=[NSMutableArray arrayWithObject:@0];
        double duration=0;
        NSUInteger cost=decoded.cost;
        const NSUInteger frameBudget=reservation.bytes;
        for(size_t index=0;index<frames;++index){
            if(job->cancelled.load(std::memory_order_relaxed))break;
            @autoreleasepool {
                if(index&&index%plan.frameStride==0&&images.count<plan.maximumFrames){
                    CGImageRef frame=CGImageSourceCreateThumbnailAtIndex(source,index,(__bridge CFDictionaryRef)options);
                    if(frame){
                        const size_t bytes=CGImageGetBytesPerRow(frame)*CGImageGetHeight(frame);
                        if(cost<=frameBudget&&bytes<=frameBudget-cost){
                            cost+=bytes;
                            [images addObject:[UIImage imageWithCGImage:frame]];
                            [starts addObject:@(duration)];
                        }
                        CGImageRelease(frame);
                    }
                }
                NSDictionary *properties=CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source,index,NULL));
                NSDictionary *timing=properties[(__bridge NSString *)kCGImagePropertyGIFDictionary]?:
                    properties[(__bridge NSString *)kCGImagePropertyWebPDictionary]?:
                    properties[(__bridge NSString *)kCGImagePropertyPNGDictionary];
                duration+=douglass::imageFrameDelay([timing[@"UnclampedDelayTime"] doubleValue],[timing[@"DelayTime"] doubleValue]);
            }
        }
        if(images.count>1&&duration>0){
            for(NSUInteger index=0;index<starts.count;++index)starts[index]=@([starts[index] doubleValue]/duration);
            [starts addObject:@1];
            decoded.frames=images;decoded.times=starts;decoded.duration=duration;decoded.cost=cost;
            if(AnimationBudget().commit(reservation.ticket,cost)){lease->resident=YES;decoded.animationLease=lease;}
            else {decoded.frames=nil;decoded.times=nil;decoded.duration=0;}
        }
    }
    decoded.animationDeferred=base.maximumFrames>1&&decoded.frames.count<2&&reservation.bytes<requested;
    CFRelease(source);
    return job->cancelled.load(std::memory_order_relaxed)?nil:decoded;
}

@interface DGImagePipeline : NSObject<NSURLSessionDataDelegate>
- (uint64_t)request:(NSString *)url pixels:(NSUInteger)pixels animated:(BOOL)animated
        lowPriority:(BOOL)lowPriority completion:(void (^)(DGDecodedImage *))completion;
- (void)cancel:(uint64_t)ticket;
- (DGDecodedImage *)cached:(NSString *)key;
- (void)purge;
@end

@implementation DGImagePipeline {
    douglass::ImageRequestQueue _requests;
    douglass::ImageCacheBudget _cacheBudget;
    NSMutableDictionary<NSNumber *,DGImageJob *> *_jobs;
    NSMutableDictionary<NSNumber *,id> *_callbacks;
    NSMutableDictionary<NSString *,DGDecodedImage *> *_cache;
    NSURLSession *_session;
    NSOperationQueue *_decodeQueue;
    uint64_t _requested,_joined,_cancelled,_failed,_hits,_cacheEpoch;
    CFTimeInterval _lastTrace;
}
- (instancetype)init {
    if((self=[super init])){
        _jobs=[NSMutableDictionary dictionary];_callbacks=[NSMutableDictionary dictionary];_cache=[NSMutableDictionary dictionary];
        _decodeQueue=[NSOperationQueue new];
        _decodeQueue.name=@"com.douglass.image-decode";
        _decodeQueue.maxConcurrentOperationCount=2;
        _decodeQueue.qualityOfService=NSQualityOfServiceUserInitiated;
        NSOperationQueue *network=[NSOperationQueue new];
        network.name=@"com.douglass.image-transfer";network.maxConcurrentOperationCount=1;
        network.qualityOfService=NSQualityOfServiceUtility;
        NSURLSessionConfiguration *configuration=NSURLSessionConfiguration.defaultSessionConfiguration;
        configuration.HTTPMaximumConnectionsPerHost=4;
        configuration.timeoutIntervalForRequest=20;
        configuration.timeoutIntervalForResource=30;
        _session=[NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:network];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(purge)
            name:UIApplicationDidReceiveMemoryWarningNotification object:nil];
    }
    return self;
}
- (DGDecodedImage *)cached:(NSString *)key {
    if(!_cacheBudget.touch(String(key)))return nil;
    ++_hits;
    return _cache[key];
}
- (void)trace {
    if(!DGDiagnosticEnabled()||CACurrentMediaTime()-_lastTrace<5)return;
    _lastTrace=CACurrentMediaTime();
    const auto counts=_requests.counts();
    DGDiagnostic(@"image.pipeline",[NSString stringWithFormat:
        @"active=%lu queued=%lu subscribers=%lu cache_bytes=%lu cache_count=%lu requests=%llu joined=%llu hits=%llu cancelled=%llu failed=%llu animation_bytes=%lu animation_limit=%lu",
        (unsigned long)counts.active,(unsigned long)(counts.jobs-counts.active),(unsigned long)counts.subscribers,
        (unsigned long)_cacheBudget.bytes(),(unsigned long)_cacheBudget.size(),
        (unsigned long long)_requested,(unsigned long long)_joined,(unsigned long long)_hits,
        (unsigned long long)_cancelled,(unsigned long long)_failed,(unsigned long)AnimationBudget().bytes(),(unsigned long)douglass::AnimationMemoryBudget::maximumBytes]);
}
- (uint64_t)request:(NSString *)url pixels:(NSUInteger)pixels animated:(BOOL)animated
        lowPriority:(BOOL)lowPriority completion:(void (^)(DGDecodedImage *))completion {
    NSString *key=[NSString stringWithFormat:@"%@|%lu|%d",url,(unsigned long)pixels,animated];
    DGDecodedImage *cached=[self cached:key];
    if(cached){dispatch_async(dispatch_get_main_queue(),^{completion(cached);});[self trace];return 0;}
    ++_requested;
    const auto request=_requests.request(String(key),lowPriority);
    if(!request.ticket){dispatch_async(dispatch_get_main_queue(),^{completion(nil);});return 0;}
    _callbacks[@(request.ticket)]=[completion copy];
    DGImageJob *job=_jobs[@(request.job)];
    if(request.created){
        job=[DGImageJob new];
        job.identifier=request.job;job.cacheEpoch=_cacheEpoch;
        job.url=url;job.key=key;job.pixels=pixels;job.animated=animated;
        _jobs[@(request.job)]=job;
    }else ++_joined;
    if(request.promoted){
        job.lowPriority=NO;
        job.task.priority=NSURLSessionTaskPriorityHigh;
        job.decode.queuePriority=NSOperationQueuePriorityHigh;
    }
    [self pump];
    return request.ticket;
}
- (void)cancel:(uint64_t)ticket {
    if(!ticket)return;
    [_callbacks removeObjectForKey:@(ticket)];
    const auto cancelled=_requests.cancel(ticket);
    if(!cancelled)return;
    ++_cancelled;
    DGImageJob *job=_jobs[@(*cancelled)];
    job->cancelled.store(true,std::memory_order_relaxed);
    [job.task cancel];[job.decode cancel];
    [_jobs removeObjectForKey:@(*cancelled)];
    [self pump];
}
- (void)pump {
    for(const auto ready:_requests.takeReady()){
        DGImageJob *job=_jobs[@(ready.job)];
        if(!job)continue;
        NSURL *url=[NSURL URLWithString:job.url];
        if(!url||![@[@"http",@"https"] containsObject:url.scheme.lowercaseString]){
            dispatch_async(dispatch_get_main_queue(),^{[self finish:job image:nil];});
            continue;
        }
        NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url
            cachePolicy:NSURLRequestReturnCacheDataElseLoad timeoutInterval:20];
        [request setValue:DGUserAgent() forHTTPHeaderField:@"User-Agent"];
        [request setValue:@"https://www.douyin.com/" forHTTPHeaderField:@"Referer"];
        NSURLSessionDataTask *task=[_session dataTaskWithRequest:request];
        job.lowPriority=ready.lowPriority;
        job.task=task;
        task.priority=ready.lowPriority?NSURLSessionTaskPriorityLow:NSURLSessionTaskPriorityDefault;
        objc_setAssociatedObject(task,&DGImageJobKey,job,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [task resume];
    }
    [self trace];
}
- (void)finish:(DGImageJob *)job image:(DGDecodedImage *)image {
    if(_jobs[@(job.identifier)]!=job)return;
    job.decode=nil;
    const auto subscribers=_requests.finish(job.identifier);
    [_jobs removeObjectForKey:@(job.identifier)];
    if(image&&!image.animationDeferred&&job.cacheEpoch==_cacheEpoch&&douglass::cacheDecodedImage(job.pixels,image.cost)){
        const auto admission=_cacheBudget.insert(String(job.key),image.cost);
        for(const std::string &key:admission.evicted)[_cache removeObjectForKey:Text(key)];
        if(admission.accepted)_cache[job.key]=image;
    }
    if(!image)++_failed;
    for(const auto ticket:subscribers){
        void (^callback)(DGDecodedImage *)=_callbacks[@(ticket)];
        [_callbacks removeObjectForKey:@(ticket)];
        if(callback)callback(image);
    }
    [self pump];
}
- (void)purge {
    if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{[self purge];});return;}
    ++_cacheEpoch;_cacheBudget.clear();[_cache removeAllObjects];
    [self trace];
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
        didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
    DGImageJob *job=objc_getAssociatedObject(task,&DGImageJobKey);
    const BOOL invalid=!job||job->cancelled.load(std::memory_order_relaxed)||
        (response.expectedContentLength>0&&(unsigned long long)response.expectedContentLength>DGMaximumImageTransfer)||
        ([response isKindOfClass:NSHTTPURLResponse.class]&&((NSHTTPURLResponse *)response).statusCode>=400);
    if(!invalid)job.bytes=[NSMutableData data];
    completion(invalid?NSURLSessionResponseCancel:NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    DGImageJob *job=objc_getAssociatedObject(task,&DGImageJobKey);
    if(!job||job->cancelled.load(std::memory_order_relaxed))return;
    if(data.length>DGMaximumImageTransfer||job.bytes.length>DGMaximumImageTransfer-data.length){
        [task cancel];job.bytes=nil;return;
    }
    [job.bytes appendData:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    DGImageJob *job=objc_getAssociatedObject(task,&DGImageJobKey);
    if(!job)return;
    objc_setAssociatedObject(task,&DGImageJobKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSData *data=error?nil:job.bytes;
    job.bytes=nil;
    if(job->cancelled.load(std::memory_order_relaxed))return;
    dispatch_async(dispatch_get_main_queue(),^{
        if(self->_jobs[@(job.identifier)]!=job)return;
        if(!data.length){[self finish:job image:nil];return;}
        __weak DGImageJob *weakJob=job;
        NSBlockOperation *decode=[NSBlockOperation blockOperationWithBlock:^{
            @autoreleasepool {
                DGImageJob *current=weakJob;
                if(!current||current->cancelled.load(std::memory_order_relaxed))return;
                DGDecodedImage *image=DecodeImage(data,current);
                if(current->cancelled.load(std::memory_order_relaxed))return;
                dispatch_async(dispatch_get_main_queue(),^{[self finish:current image:image];});
            }
        }];
        decode.queuePriority=job.lowPriority?NSOperationQueuePriorityLow:NSOperationQueuePriorityNormal;
        job.decode=decode;
        [self->_decodeQueue addOperation:decode];
    });
}
@end

static DGImagePipeline *Pipeline(){
    static DGImagePipeline *pipeline;
    static dispatch_once_t once;
    dispatch_once(&once,^{pipeline=[DGImagePipeline new];});
    return pipeline;
}
uint64_t DGRequestImage(NSString *url,NSUInteger pixels,BOOL animated,BOOL lowPriority,void (^completion)(DGDecodedImage *)){
    return [Pipeline() request:url pixels:pixels animated:animated lowPriority:lowPriority completion:completion];
}
void DGCancelImageRequest(uint64_t ticket){
    if(!ticket)return;
    if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{[Pipeline() cancel:ticket];});return;}
    [Pipeline() cancel:ticket];
}
DGDecodedImage *DGCachedImage(NSString *url,NSUInteger pixels,BOOL animated){
    return [Pipeline() cached:[NSString stringWithFormat:@"%@|%lu|%d",url,(unsigned long)pixels,animated]];
}
void DGPurgeDecodedImages(void){[Pipeline() purge];}
