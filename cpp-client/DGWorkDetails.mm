#import "DGWorkDetails.h"
#import "DGFeedCache.h"
#import "DGDiagnostics.h"
#import <QuartzCore/QuartzCore.h>

@interface DGDetailJob:NSObject
@property(nonatomic,strong) DGBridge *bridge;
@property(nonatomic,copy) NSString *identifier,*scope,*key;
@property(nonatomic,strong) NSMutableArray *callbacks;
@end
@implementation DGDetailJob
@end
namespace {
void Pump();
NSMutableArray<DGDetailJob *> *Queue(){static NSMutableArray *queue;static dispatch_once_t once;dispatch_once(&once,^{queue=[NSMutableArray array];[NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){Pump();}];});return queue;}
NSMutableDictionary<NSString *,DGDetailJob *> *Pending(){static NSMutableDictionary *pending;static dispatch_once_t once;dispatch_once(&once,^{pending=[NSMutableDictionary dictionary];});return pending;}
NSCache *Cache(){static NSCache *cache;static dispatch_once_t once;dispatch_once(&once,^{cache=[NSCache new];cache.countLimit=90;cache.totalCostLimit=3*1024*1024;});return cache;}
NSCache<NSString *,NSNumber *> *GalleryMotionCache(){
 static NSCache<NSString *,NSNumber *> *cache;
 static dispatch_once_t once;
 dispatch_once(&once,^{cache=[NSCache new];cache.countLimit=192;});
 return cache;
}
NSString *GalleryMotionKey(NSString *identifier){
 return [DGCurrentFeedScope() stringByAppendingFormat:@"|%@",identifier];
}
NSCache<NSString *,NSDictionary *> *GallerySources(){
 static NSCache<NSString *,NSDictionary *> *cache;
 static dispatch_once_t once;
 dispatch_once(&once,^{cache=[NSCache new];cache.countLimit=80;});
 return cache;
}
NSMutableDictionary<NSString *,NSMutableArray *> *GalleryPending(){
 static NSMutableDictionary *pending;
 static dispatch_once_t once;
 dispatch_once(&once,^{pending=[NSMutableDictionary dictionary];});
 return pending;
}
NSUInteger Active=0;
void Pump(){
 if(UIApplication.sharedApplication.applicationState!=UIApplicationStateActive)return;
 while(Active<2&&Queue().count){DGDetailJob *job=Queue().firstObject;[Queue()removeObjectAtIndex:0];++Active;
  if(![job.scope isEqual:DGCurrentFeedScope()]){--Active;[Pending()removeObjectForKey:job.key];for(DGResult callback in job.callbacks)callback(nil,@"账号已变化");continue;}
  [job.bridge request:@"detail" parameters:@{@"id":job.identifier} completion:^(NSDictionary *result,NSString *error){
   if(Active)--Active;[Pending()removeObjectForKey:job.key];NSDictionary *record=nil;
   for(id item in Array(result[@"items"]))if([item isKindOfClass:NSDictionary.class]&&[Text(String(item[@"id"]))isEqualToString:job.identifier]&&ReadWork(item).playable()&&String(item[@"authorID"]).size()&&!DGWorkNeedsDetails(item)){record=item;break;}
   BOOL current=[job.scope isEqual:DGCurrentFeedScope()];
   if(current&&record){NSData *data=[NSJSONSerialization dataWithJSONObject:record options:0 error:nil];[Cache()setObject:@{@"at":@(NSDate.date.timeIntervalSince1970),@"record":record} forKey:job.key cost:data.length];DGRememberGalleryMotion(record);}
   DGDiagnostic(@"music.work_detail",[NSString stringWithFormat:@"resolved=%d",current&&record!=nil]);
   for(DGResult callback in job.callbacks)callback(current&&record?@{@"items":@[record]}:nil,current?(record?nil:(error?:@"平台未返回完整作品资料")):@"账号已变化");
   Pump();
  }];
 }
}
}
BOOL DGWorkNeedsDetails(NSDictionary *record){return [record[@"needsDetail"]boolValue]||(!String(record[@"authorID"]).size()&&[record[@"mobileBrief"]boolValue]);}
BOOL DGWorkHasGalleryMotion(NSDictionary *record){
 for(id clip in Array(record[@"imageMotions"]))if(!String(clip).empty())return YES;
 return NO;
}
BOOL DGWorkDeclaresGalleryMotion(NSDictionary *record){
 return [record[@"hasLivePhoto"] respondsToSelector:@selector(boolValue)]&&[record[@"hasLivePhoto"] boolValue];
}
BOOL DGKnownGalleryMotion(NSString *identifier){
 return identifier.length&&[GalleryMotionCache() objectForKey:GalleryMotionKey(identifier)]!=nil;
}
void DGRememberGalleryMotion(NSDictionary *record){
 if(!DGWorkHasGalleryMotion(record)&&!DGWorkDeclaresGalleryMotion(record))return;
 NSString *identifier=Text(String(record[@"id"]));
 if(identifier.length)[GalleryMotionCache() setObject:@YES forKey:GalleryMotionKey(identifier)];
}
NSDictionary *DGCachedGallerySources(NSString *identifier){
 NSDictionary *entry=[GallerySources() objectForKey:GalleryMotionKey(identifier)];
 if([entry[@"expires"] doubleValue]<=CACurrentMediaTime())return nil;
 return entry[@"sources"];
}
void DGResolveGalleryMotion(DGBridge *bridge,NSDictionary *record,BOOL priority,DGResult completion){
 NSString *identifier=Text(String(record[@"id"]));
 if(!bridge||!identifier.length||!Array(record[@"images"]).count){if(completion)completion(nil,@"作品暂无图片");return;}
 NSString *key=GalleryMotionKey(identifier),*pendingKey=[key stringByAppendingString:priority?@"|play":@"|list"];
 NSDictionary *cached=DGCachedGallerySources(identifier);
 if(cached&&(!priority||DGWorkHasGalleryMotion(cached)||[cached[@"priorityLookup"] boolValue])){
  if(completion)completion(cached,nil);
  return;
 }
 NSMutableArray *callbacks=GalleryPending()[pendingKey];
 if(callbacks){if(completion)[callbacks addObject:[completion copy]];return;}
 if(GalleryPending().count>=(priority?3:1)){if(completion)completion(nil,nil);return;}
 callbacks=[NSMutableArray array];if(completion)[callbacks addObject:[completion copy]];
 GalleryPending()[pendingKey]=callbacks;
 const CFTimeInterval start=CACurrentMediaTime();
 [bridge request:@"galleryMotion" parameters:@{@"id":identifier,@"priority":@(priority)} completion:^(NSDictionary *result,NSString *error){
  [GalleryPending() removeObjectForKey:pendingKey];
  if(![key isEqualToString:GalleryMotionKey(identifier)]){for(DGResult callback in callbacks)callback(nil,@"账号已变化");return;}
  NSDictionary *previous=DGCachedGallerySources(identifier);
  const BOOL playable=DGWorkHasGalleryMotion(result);
  if(result&&!error&&(playable||!DGWorkHasGalleryMotion(previous))){
   NSMutableDictionary *sources=[result mutableCopy];sources[@"priorityLookup"]=@(priority||[previous[@"priorityLookup"] boolValue]);
   [GallerySources() setObject:@{@"expires":@(CACurrentMediaTime()+(playable?180:35)),@"sources":sources} forKey:key];
  }
  if(playable||DGWorkDeclaresGalleryMotion(result))[GalleryMotionCache() setObject:@YES forKey:key];
  if(DGDiagnosticEnabled()){
   NSUInteger matches=0;for(id clip in Array(result[@"imageMotions"]))if(!String(clip).empty())++matches;
   DGDiagnostic(@"gallery.live.lookup",[NSString stringWithFormat:@"priority=%d source=%@ slots=%lu declared=%d motion=%lu unmatched=%lld elapsed_ms=%.0f web_ms=%lld error=%d",
    priority,Text(String(result[@"lookupSource"])),(unsigned long)Array(result[@"images"]).count,DGWorkDeclaresGalleryMotion(result),
    (unsigned long)matches,Number(result[@"unmatched"]),(CACurrentMediaTime()-start)*1000,Number(result[@"networkMs"]),error!=nil]);
  }
  for(DGResult callback in callbacks)callback(result,error);
 }];
}
NSDictionary *DGMergeGalleryMotion(NSDictionary *record,NSDictionary *sources){
 NSArray *original=Array(record[@"images"]),*detail=Array(sources[@"images"]),*clips=Array(sources[@"imageMotions"]);
 if(DGWorkDeclaresGalleryMotion(sources)&&!DGWorkDeclaresGalleryMotion(record)){
  NSMutableDictionary *marked=[record mutableCopy];marked[@"hasLivePhoto"]=@YES;record=marked;
 }
 if(!original.count||!detail.count||detail.count!=clips.count)return record;
 NSMutableDictionary<NSString *,NSNumber *> *slots=[NSMutableDictionary dictionary];
 for(NSUInteger index=0;index<detail.count;index++){
  NSString *url=Text(String(detail[index]));
  NSString *path=[NSURL URLWithString:url].path;
  if(path.length>1)slots[path]=slots[path]?@(-1):@(index);
 }
 NSMutableArray *matches=[NSMutableArray arrayWithCapacity:original.count];
 BOOL ordered=original.count==detail.count&&detail.count==(NSUInteger)Number(sources[@"imageSlotCount"]);
 for(NSUInteger index=0;index<original.count;index++){
  NSString *path=[NSURL URLWithString:Text(String(original[index]))].path;
  NSNumber *slot=path.length?slots[path]:nil;
  [matches addObject:slot?:@(-1)];
  if(slot&&slot.integerValue!=(NSInteger)index)ordered=NO;
 }
 NSArray *prior=Array(record[@"imageMotions"]);
 NSMutableArray *motions=[NSMutableArray arrayWithCapacity:original.count];
 BOOL changed=NO;
 for(NSUInteger index=0;index<original.count;index++){
  NSInteger matched=[matches[index] integerValue];
  if(matched<0&&ordered)matched=index;
  NSString *before=index<prior.count?Text(String(prior[index])):@"";
  NSString *after=matched>=0?Text(String(clips[matched])):@"";
  if(!after.length)after=before;
  changed|=![before isEqualToString:after];
  [motions addObject:after];
 }
 if(!changed)return record;
 NSMutableDictionary *merged=[record mutableCopy];
 merged[@"imageMotions"]=motions;
 return merged;
}
void DGResolveWorkDetails(DGBridge *bridge,NSDictionary *record,BOOL priority,DGResult completion){
 NSString *identifier=Text(String(record[@"id"]));if(!identifier.length){if(completion)completion(nil,@"作品标识缺失");return;}
 NSString *scope=DGCurrentFeedScope(),*key=[scope stringByAppendingFormat:@"|%@",identifier];NSDictionary *cached=[Cache()objectForKey:key];
 if(cached&&NSDate.date.timeIntervalSince1970-[cached[@"at"]doubleValue]<180){if(completion)dispatch_async(dispatch_get_main_queue(),^{BOOL current=[scope isEqualToString:DGCurrentFeedScope()];completion(current?@{@"items":@[cached[@"record"]]}:nil,current?nil:@"账号已变化");});return;}
 DGDetailJob *job=Pending()[key];if(!job){job=[DGDetailJob new];job.bridge=bridge;job.identifier=identifier;job.scope=scope;job.key=key;job.callbacks=[NSMutableArray array];Pending()[key]=job;[Queue()addObject:job];}
 if(completion)[job.callbacks addObject:[completion copy]];
 if(priority&&[Queue()containsObject:job]){[Queue()removeObject:job];[Queue()insertObject:job atIndex:0];}
 Pump();
}
