#import "DGImageMotion.h"
#import "DGDiagnostics.h"
#include "ImageBudget.hpp"

namespace {
dispatch_queue_t ExportQueue() {
    static dispatch_queue_t queue=dispatch_queue_create("com.douglass.photo-save",DISPATCH_QUEUE_SERIAL);
    return queue;
}

void DownloadImageResource(NSString *address, NSURL *folder, NSString *name,
                           void (^completion)(NSURL *,NSURLResponse *)) {
    NSURL *url=[NSURL URLWithString:address];
    NSString *scheme=url.scheme.lowercaseString;
    if(!url.host.length||!([scheme isEqualToString:@"https"]||[scheme isEqualToString:@"http"])){
        completion(nil,nil);return;
    }
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReturnCacheDataElseLoad timeoutInterval:60];
    [request setValue:DGUserAgent() forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://www.douyin.com/" forHTTPHeaderField:@"Referer"];
    [[NSURLSession.sharedSession downloadTaskWithRequest:request completionHandler:^(NSURL *temporary,NSURLResponse *response,NSError *error){
        NSInteger status=[response isKindOfClass:NSHTTPURLResponse.class]?[(NSHTTPURLResponse *)response statusCode]:0;
        NSURL *saved=[folder URLByAppendingPathComponent:name];
        NSNumber *bytes=nil;
        [temporary getResourceValue:&bytes forKey:NSURLFileSizeKey error:nil];
        const BOOL valid=!error&&temporary&&status>=200&&status<300&&bytes.unsignedLongLongValue>0&&bytes.unsignedLongLongValue<=64ULL*1024*1024;
        if(!valid||![NSFileManager.defaultManager moveItemAtURL:temporary toURL:saved error:nil])saved=nil;
        dispatch_async(ExportQueue(),^{completion(saved,response);});
    }]resume];
}

BOOL WriteLiveStill(CGImageRef image, NSURL *target, NSString *identifier) {
    if(!image)return NO;
    CGImageDestinationRef output=CGImageDestinationCreateWithURL((__bridge CFURLRef)target,CFSTR("public.jpeg"),1,nullptr);
    BOOL written=NO;
    if(output){
        NSDictionary *metadata=@{(__bridge NSString *)kCGImagePropertyMakerAppleDictionary:@{@"17":identifier},
                                  (__bridge NSString *)kCGImageDestinationLossyCompressionQuality:@.96};
        CGImageDestinationAddImage(output,image,(__bridge CFDictionaryRef)metadata);
        written=CGImageDestinationFinalize(output);
        CFRelease(output);
    }
    return written;
}

void PrepareLiveStill(NSURL *sourceURL, NSURL *clip, NSURL *target, NSString *identifier, void (^completion)(BOOL)) {
    if(sourceURL){
        CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)sourceURL,nullptr);
        if(source){
            NSDictionary *options=@{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES,
                (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@4096};
            CGImageRef still=CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)options);
            CFRelease(source);
            if(still){
                BOOL written=WriteLiveStill(still,target,identifier);
                CGImageRelease(still);
                if(written){completion(YES);return;}
            }
        }
    }
    AVAssetImageGenerator *generator=[[AVAssetImageGenerator alloc] initWithAsset:[AVURLAsset URLAssetWithURL:clip options:nil]];
    generator.appliesPreferredTrackTransform=YES;
    generator.maximumSize=CGSizeMake(4096,4096);
    [generator generateCGImagesAsynchronouslyForTimes:@[[NSValue valueWithCMTime:kCMTimeZero]]
        completionHandler:^(CMTime requested,CGImageRef image,CMTime actual,AVAssetImageGeneratorResult result,NSError *error){
            UIImage *frame=image?[UIImage imageWithCGImage:image]:nil;
            dispatch_async(ExportQueue(),^{(void)generator;completion(WriteLiveStill(frame.CGImage,target,identifier));});
        }];
}

void WriteLiveMovie(NSURL *source, NSURL *target, NSString *identifier, void (^completion)(BOOL)) {
    AVURLAsset *asset=[AVURLAsset URLAssetWithURL:source options:@{AVURLAssetPreferPreciseDurationAndTimingKey:@YES}];
    [asset loadValuesAsynchronouslyForKeys:@[@"tracks",@"duration"] completionHandler:^{
        dispatch_async(ExportQueue(),^{
            if([asset statusOfValueForKey:@"tracks" error:nil]!=AVKeyValueStatusLoaded||
               [asset statusOfValueForKey:@"duration" error:nil]!=AVKeyValueStatusLoaded){completion(NO);return;}
            AVAssetTrack *video=[asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
            AVAssetTrack *audio=[asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
            if(!video||!CMTIME_IS_NUMERIC(asset.duration)||CMTimeCompare(asset.duration,kCMTimeZero)<=0){completion(NO);return;}
            AVAssetReader *reader=[[AVAssetReader alloc]initWithAsset:asset error:nil];
            AVAssetWriter *writer=[[AVAssetWriter alloc]initWithURL:target fileType:AVFileTypeQuickTimeMovie error:nil];
            if(!reader||!writer){completion(NO);return;}
            AVMutableMetadataItem *contentID=[AVMutableMetadataItem metadataItem];
            contentID.identifier=@"mdta/com.apple.quicktime.content.identifier";
            contentID.dataType=(__bridge NSString *)kCMMetadataBaseDataType_UTF8;
            contentID.value=identifier;
            writer.metadata=@[contentID];
            NSMutableArray<AVAssetReaderTrackOutput *> *outputs=[NSMutableArray array];
            NSMutableArray<AVAssetWriterInput *> *inputs=[NSMutableArray array];
            NSArray<AVAssetTrack *> *tracks=audio?@[video,audio]:@[video];
            for(AVAssetTrack *track in tracks){
                AVAssetReaderTrackOutput *output=[[AVAssetReaderTrackOutput alloc]initWithTrack:track outputSettings:nil];
                output.alwaysCopiesSampleData=NO;
                CMFormatDescriptionRef hint=(__bridge CMFormatDescriptionRef)track.formatDescriptions.firstObject;
                AVAssetWriterInput *input=[AVAssetWriterInput assetWriterInputWithMediaType:track.mediaType outputSettings:nil sourceFormatHint:hint];
                if(![reader canAddOutput:output]||![writer canAddInput:input]){completion(NO);return;}
                if(track==video)input.transform=track.preferredTransform;
                [reader addOutput:output];[writer addInput:input];
                [outputs addObject:output];[inputs addObject:input];
            }
            NSDictionary *spec=@{(__bridge NSString *)kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier:@"mdta/com.apple.quicktime.still-image-time",
                                 (__bridge NSString *)kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType:(__bridge NSString *)kCMMetadataBaseDataType_SInt8};
            CMMetadataFormatDescriptionRef description=nullptr;
            OSStatus status=CMMetadataFormatDescriptionCreateWithMetadataSpecifications(kCFAllocatorDefault,kCMMetadataFormatType_Boxed,
                (__bridge CFArrayRef)@[spec],&description);
            if(status!=noErr||!description){completion(NO);return;}
            AVAssetWriterInput *metadata=[AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeMetadata outputSettings:nil sourceFormatHint:description];
            CFRelease(description);
            if(![writer canAddInput:metadata]){completion(NO);return;}
            [writer addInput:metadata];
            AVAssetWriterInputMetadataAdaptor *adaptor=[AVAssetWriterInputMetadataAdaptor assetWriterInputMetadataAdaptorWithAssetWriterInput:metadata];
            if(![writer startWriting]||![reader startReading]){[writer cancelWriting];completion(NO);return;}
            [writer startSessionAtSourceTime:kCMTimeZero];
            AVMutableMetadataItem *stillTime=[AVMutableMetadataItem metadataItem];
            stillTime.identifier=@"mdta/com.apple.quicktime.still-image-time";
            stillTime.dataType=(__bridge NSString *)kCMMetadataBaseDataType_SInt8;
            stillTime.value=@0;
            const CMTime start=CMTimeMaximum(video.timeRange.start,kCMTimeZero);
            const CMTime duration=CMTimeMinimum(CMTimeMake(1,30),CMTimeSubtract(asset.duration,start));
            if(CMTimeCompare(duration,kCMTimeZero)<=0){
                [reader cancelReading];[writer cancelWriting];completion(NO);return;
            }
            AVTimedMetadataGroup *group=[[AVTimedMetadataGroup alloc]initWithItems:@[stillTime] timeRange:CMTimeRangeMake(start,duration)];
            if(![adaptor appendTimedMetadataGroup:group]){[reader cancelReading];[writer cancelWriting];completion(NO);return;}
            [metadata markAsFinished];
            __block NSUInteger remaining=inputs.count;
            __block BOOL done=NO;
            void (^fail)(void)=^{
                if(done)return;
                done=YES;[reader cancelReading];[writer cancelWriting];completion(NO);
            };
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,25*NSEC_PER_SEC),ExportQueue(),^{if(!done)fail();});
            for(NSUInteger index=0;index<inputs.count;index++){
                AVAssetWriterInput *input=inputs[index];AVAssetReaderTrackOutput *output=outputs[index];
                __block BOOL finished=NO;
                [input requestMediaDataWhenReadyOnQueue:ExportQueue() usingBlock:^{
                    if(done||finished)return;
                    while(input.readyForMoreMediaData){
                        @autoreleasepool {
                            CMSampleBufferRef sample=[output copyNextSampleBuffer];
                            if(sample){
                                BOOL appended=[input appendSampleBuffer:sample];CFRelease(sample);
                                if(!appended){fail();return;}
                                continue;
                            }
                            if(reader.status==AVAssetReaderStatusFailed){fail();return;}
                            finished=YES;[input markAsFinished];
                            if(--remaining==0){
                                done=YES;
                                [writer finishWritingWithCompletionHandler:^{
                                    dispatch_async(ExportQueue(),^{completion(writer.status==AVAssetWriterStatusCompleted);});
                                }];
                            }
                            return;
                        }
                    }
                }];
            }
        });
    }];
}

NSURL *PhotoFile(NSURL *file, NSURL *folder) {
    CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)file,nullptr);
    if(!source)return nil;
    NSString *type=[(__bridge NSString *)CGImageSourceGetType(source) copy];
    const auto count=CGImageSourceGetCount(source);
    const bool convertWebP=[type isEqualToString:@"org.webmproject.webp"]&&count>1;
    if(convertWebP){
        NSURL *target=[folder URLByAppendingPathComponent:@"photo.gif"];
        if(count>1000){CFRelease(source);return nil;}
        CGImageDestinationRef output=CGImageDestinationCreateWithURL((__bridge CFURLRef)target,CFSTR("com.compuserve.gif"),count,nullptr);
        BOOL success=output&&count<=1000;
        if(success){
            NSDictionary *loop=@{(__bridge NSString *)kCGImagePropertyGIFDictionary:@{(__bridge NSString *)kCGImagePropertyGIFLoopCount:@0}};
            CGImageDestinationSetProperties(output,(__bridge CFDictionaryRef)loop);
            NSDictionary *options=@{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                                    (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@1280};
            for(size_t index=0;index<count;index++)@autoreleasepool{
                CGImageRef frame=CGImageSourceCreateThumbnailAtIndex(source,index,(__bridge CFDictionaryRef)options);
                if(!frame){success=NO;break;}
                NSDictionary *properties=CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source,index,nullptr));
                NSDictionary *timing=properties[(__bridge NSString *)kCGImagePropertyWebPDictionary];
                const auto delay=douglass::imageFrameDelay([timing[@"UnclampedDelayTime"] doubleValue],[timing[@"DelayTime"] doubleValue]);
                NSDictionary *metadata=@{(__bridge NSString *)kCGImagePropertyGIFDictionary:@{(__bridge NSString *)kCGImagePropertyGIFDelayTime:@(delay)}};
                CGImageDestinationAddImage(output,frame,(__bridge CFDictionaryRef)metadata);
                CGImageRelease(frame);
            }
            success=success&&CGImageDestinationFinalize(output);
        }
        if(output)CFRelease(output);
        CFRelease(source);
        return success?target:nil;
    }
    CFRelease(source);
    NSString *suffix=@"jpg";
    if([type isEqualToString:@"com.compuserve.gif"])suffix=@"gif";
    else if([type isEqualToString:@"public.png"])suffix=@"png";
    else if([type isEqualToString:@"public.heic"])suffix=@"heic";
    else if([type isEqualToString:@"org.webmproject.webp"])suffix=@"webp";
    NSURL *target=[folder URLByAppendingPathComponent:[@"photo" stringByAppendingPathExtension:suffix]];
    return [NSFileManager.defaultManager moveItemAtURL:file toURL:target error:nil]?target:nil;
}

void AddPhoto(NSURL *photo, NSURL *motion, void (^complete)(BOOL)) {
    [PHPhotoLibrary.sharedPhotoLibrary performChanges:^{
        PHAssetCreationRequest *creation=[PHAssetCreationRequest creationRequestForAsset];
        [creation addResourceWithType:PHAssetResourceTypePhoto fileURL:photo options:nil];
        if(motion)[creation addResourceWithType:PHAssetResourceTypePairedVideo fileURL:motion options:nil];
    } completionHandler:^(BOOL success,NSError *error){
        if(!success)DGDiagnostic(@"photo.save.error",[NSString stringWithFormat:@"paired=%d code=%ld",motion!=nil,(long)error.code]);
        dispatch_async(ExportQueue(),^{complete(success);});
    }];
}

void SavePhoto(NSString *image, NSString *motion, void (^complete)(BOOL)) {
    NSURL *folder=[[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    if(![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil]){
        complete(NO);return;
    }
    void (^finish)(BOOL)=^(BOOL success){
        [NSFileManager.defaultManager removeItemAtURL:folder error:nil];complete(success);
    };
    if(!motion.length){
        DownloadImageResource(image,folder,@"original",^(NSURL *original,NSURLResponse *response){
            if(!original){finish(NO);return;}
            NSURL *file=PhotoFile(original,folder);
            if(!file){finish(NO);return;}
            AddPhoto(file,nil,finish);
        });
        return;
    }
    void (^savePair)(NSURL *)=^(NSURL *original){
        NSString *identifier=NSUUID.UUID.UUIDString;
        NSURL *still=[folder URLByAppendingPathComponent:@"photo.jpg"];
        DownloadImageResource(motion,folder,@"source.mp4",^(NSURL *clip,NSURLResponse *unused){
            if(!clip){finish(NO);return;}
            PrepareLiveStill(original,clip,still,identifier,^(BOOL hasStill){
                if(!hasStill){finish(NO);return;}
                NSURL *movie=[folder URLByAppendingPathComponent:@"photo.mov"];
                WriteLiveMovie(clip,movie,identifier,^(BOOL written){
                    if(written)AddPhoto(still,movie,finish);else finish(NO);
                });
            });
        });
    };
    if([image isEqualToString:motion])savePair(nil);
    else DownloadImageResource(image,folder,@"original",^(NSURL *original,NSURLResponse *response){savePair(original);});
}

void SaveRemaining(UIViewController *host,NSArray *images,NSArray *motions,NSUInteger index,NSUInteger saved) {
    if(index==images.count){
        if(saved)DGHaptic();
        if(images.count==1)DGToast(host,saved?@"已保存到相册":@"保存失败，请稍后重试");
        else DGToast(host,[NSString stringWithFormat:@"已保存 %lu / %lu 张",(unsigned long)saved,(unsigned long)images.count]);
        return;
    }
    SavePhoto(Text(String(images[index])),index<motions.count?Text(String(motions[index])):@"",^(BOOL ok){
        dispatch_async(ExportQueue(),^{SaveRemaining(host,images,motions,index+1,saved+(ok?1:0));});
    });
}
}

void DGSavePhotoBatch(UIViewController *host, NSArray *images, NSArray *motions) {
    if(!images.count)return;
    NSArray *photos=images.copy,*clips=motions.copy;
    DGHaptic();
    DGToast(host,photos.count>1?@"正在保存图集…":@"正在保存…");
    [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus status){
        if(status!=PHAuthorizationStatusAuthorized&&status!=PHAuthorizationStatusLimited){
            DGToast(host,@"请在系统设置允许添加照片");return;
        }
        dispatch_async(ExportQueue(),^{SaveRemaining(host,photos,clips,0,0);});
    }];
}

void DGConfirmMediaSave(UIViewController *host, NSString *image, NSString *motion, BOOL gif) {
    if(!host||host.presentedViewController||!image.length)return;
    NSString *title=motion.length?@"保存实况？":gif?@"保存 GIF？":@"保存图片？";
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"确认保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        DGSavePhotoBatch(host,@[image],@[motion?:@""]);
    }]];
    [host presentViewController:alert animated:YES completion:nil];
}
