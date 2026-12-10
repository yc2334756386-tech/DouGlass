#import "DGFeedCache.h"
#import "DGDiagnostics.h"
#include "CachePolicy.hpp"

namespace {
using douglass::VideoCacheBudget;
NSString *SafeKey(NSString *key){
 return douglass::safeCacheKey(String(key))?key:nil;
}
NSURL *Root(){return [[NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"Unwatched" isDirectory:YES];}
dispatch_queue_t Disk(){static dispatch_queue_t queue;static dispatch_once_t once;dispatch_once(&once,^{queue=dispatch_queue_create("com.douglass.feed-cache",DISPATCH_QUEUE_SERIAL);});return queue;}
dispatch_queue_t Transfers(){
 static dispatch_queue_t queue;static dispatch_once_t once;
 dispatch_once(&once,^{queue=dispatch_queue_create("com.douglass.feed-cache-transfers",dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_UTILITY,0));});
 return queue;
}
void Remove(NSURL *file){if(file)dispatch_async(Disk(),^{[NSFileManager.defaultManager removeItemAtURL:file error:nil];});}
BOOL LooksLikeVideo(NSURL *file){
 NSFileHandle *handle=[NSFileHandle fileHandleForReadingFromURL:file error:nil];if(!handle)return NO;
 NSData *head=[handle readDataUpToLength:64 error:nil];[handle closeAndReturnError:nil];
 return douglass::looksLikeMP4({static_cast<const unsigned char *>(head.bytes),head.length});
}
}
@interface DGUnwatchedCache:NSObject<NSURLSessionDownloadDelegate>
- (void)setScope:(NSString *)scope;
- (NSArray<NSDictionary *> *)ready;
- (NSUInteger)pendingCount;
- (void)ingest:(NSArray<NSDictionary *> *)records;
- (void)select:(NSString *)identifier;
- (void)consume:(NSString *)identifier;
- (NSURL *)urlFor:(NSString *)identifier;
- (void)setIdle:(BOOL)idle;
- (void)cancelPrefetch;
@end
@implementation DGUnwatchedCache {
 NSString *_scope,*_current,*_downloading;
 NSURL *_folder,*_currentFile;
 douglass::VideoCacheQueue _queue;
 NSMutableDictionary<NSString *,NSDictionary *> *_records;
 douglass::VideoCacheBudget _budget;
 NSMutableSet<NSString *> *_failed,*_staging;
 NSURLSession *_session;
 NSURLSessionDownloadTask *_task;
 BOOL _idle,_suspended,_persistQueued;
 NSUInteger _generation;
}
- (instancetype)init {
 if((self=[super init])){
  NSURLSessionConfiguration *config=NSURLSessionConfiguration.ephemeralSessionConfiguration;
  config.URLCache=nil;config.HTTPCookieStorage=nil;config.HTTPShouldSetCookies=NO;
  config.timeoutIntervalForRequest=25;config.timeoutIntervalForResource=60;config.HTTPMaximumConnectionsPerHost=1;
  config.allowsConstrainedNetworkAccess=NO;config.allowsExpensiveNetworkAccess=NO;
  NSOperationQueue *delegate=[NSOperationQueue new];delegate.qualityOfService=NSQualityOfServiceUtility;delegate.maxConcurrentOperationCount=1;
  _session=[NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:delegate];
 }
 return self;
}
- (NSURL *)file:(NSString *)identifier {
 NSString *safe=SafeKey(identifier);return safe?[_folder URLByAppendingPathComponent:[safe stringByAppendingPathExtension:@"mp4"]]:nil;
}
- (void)setScope:(NSString *)scope {
 scope=SafeKey(scope)?:@"anonymous";
 if([_scope isEqualToString:scope])return;
 ++_generation;NSURL *oldFolder=_folder;[_task cancel];_task=nil;_downloading=nil;_suspended=NO;_persistQueued=NO;_current=nil;_currentFile=nil;
 _scope=scope.copy;_folder=[Root() URLByAppendingPathComponent:scope isDirectory:YES];
 _queue.clear();_records=[NSMutableDictionary dictionary];_budget.reset();_failed=[NSMutableSet set];_staging=[NSMutableSet set];
 NSData *manifest=[NSData dataWithContentsOfURL:[_folder URLByAppendingPathComponent:@"unwatched.json"]];
 NSDictionary *saved=manifest.length?[NSJSONSerialization JSONObjectWithData:manifest options:0 error:nil]:nil;
 NSMutableSet *cachedFiles=[NSMutableSet set];
 if([saved isKindOfClass:NSDictionary.class])for(NSDictionary *row in Array(saved[@"records"])){
  if(![row isKindOfClass:NSDictionary.class])continue;
  Work work=ReadWorkSummary(row);
  work.videoSource=!DGReadPlaybackSources(row).first.empty();
  NSString *identifier=SafeKey(Text(work.id));
  if(!identifier.length||DGIsSeenWork(work)||!_queue.enqueue(work))continue;
  _records[identifier]=row;NSURL *file=[self file:identifier];
  NSNumber *bytes=nil;[file getResourceValue:&bytes forKey:NSURLFileSizeKey error:nil];
  if(_budget.insert(work.id,bytes.unsignedLongLongValue))[cachedFiles addObject:identifier];
  if(_queue.works().size()==VideoCacheBudget::queueLimit)break;
 }
 NSURL *folder=_folder;NSSet *files=cachedFiles.copy;
 dispatch_async(Disk(),^{
  NSFileManager *manager=NSFileManager.defaultManager;
  if(oldFolder&&![oldFolder isEqual:folder])[manager removeItemAtURL:oldFolder error:nil];
  [manager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
  for(NSURL *file in [manager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil options:0 error:nil])
   if([file.pathExtension isEqualToString:@"mp4"]&&![files containsObject:file.lastPathComponent.stringByDeletingPathExtension])[manager removeItemAtURL:file error:nil];
 });
}
- (NSArray<NSDictionary *> *)ready {
 NSMutableArray *items=[NSMutableArray array];
 for(const Work &work:_queue.works()){
  if(!_budget.contains(work.id)||!DGContentAllowed(work))continue;
  [items addObject:_records[Text(work.id)]];
 }
 return items;
}
- (NSUInteger)pendingCount {
 NSUInteger count=0;
 for(const Work &work:_queue.works())if(_budget.contains(work.id)||![_failed containsObject:Text(work.id)])++count;
 return count;
}
- (void)persist {
 if(_persistQueued||!_folder)return;_persistQueued=YES;NSUInteger generation=_generation;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,120*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
  if(generation!=self->_generation)return;self->_persistQueued=NO;
  NSMutableArray *snapshot=[NSMutableArray arrayWithCapacity:self->_queue.works().size()];
  for(const Work &work:self->_queue.works())[snapshot addObject:self->_records[Text(work.id)]];
  NSURL *folder=self->_folder;
  dispatch_async(Disk(),^{
   NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"records":snapshot} options:0 error:nil];if(data)[data writeToURL:[folder URLByAppendingPathComponent:@"unwatched.json"] options:NSDataWritingAtomic error:nil];
  });
 });
}
- (void)ingest:(NSArray<NSDictionary *> *)records {
 if(!_folder)return;
 std::vector<std::string> failed;
 for(const Work &work:_queue.works()){
  if(_budget.contains(work.id))continue;
  NSString *key=Text(work.id);
  if([_failed containsObject:key]&&![_downloading isEqualToString:key])failed.push_back(work.id);
 }
 for(const auto &identifier:failed){_queue.erase(identifier);[_records removeObjectForKey:Text(identifier)];}
 BOOL changed=!failed.empty();
 for(NSDictionary *row in records){
  if(_queue.works().size()>=VideoCacheBudget::queueLimit)break;
  auto key=String(row[@"id"]);
  if(!douglass::safeCacheKey(key)||_queue.contains(key))continue;
  NSString *identifier=Text(key);
  if([_failed containsObject:identifier])continue;
  Work work=ReadWorkSummary(row);
  if(work.photo()||work.isLive||!DGContentAllowed(work))continue;
  work.videoSource=douglass::isProgressiveCacheSource(DGReadPlaybackSources(row).first);
  if(!work.videoSource||!_queue.enqueue(std::move(work)))continue;
  _records[identifier]=row;changed=YES;
 }
 if(changed)[self persist];[self pump];
}
- (void)select:(NSString *)identifier {
 if([_current isEqualToString:identifier])return;
 Remove(_currentFile);_currentFile=nil;_current=identifier.copy;
}
- (void)consume:(NSString *)identifier {
 if(!identifier.length)return;
 const auto key=String(identifier);
 if(!_queue.erase(key))return;
 [_records removeObjectForKey:identifier];
 if(_budget.remove(key)){NSURL *file=[self file:identifier];if([_current isEqualToString:identifier])_currentFile=file;else Remove(file);}
 if([_downloading isEqualToString:identifier]){[_task cancel];_task=nil;_downloading=nil;_suspended=NO;}
 [self persist];DGDiagnostic(@"cache.consume",[NSString stringWithFormat:@"queued=%lu ready=%lu",(unsigned long)_queue.works().size(),(unsigned long)_budget.count()]);[self pump];
}
- (NSURL *)urlFor:(NSString *)identifier {
 if([_current isEqualToString:identifier]&&_currentFile)return _currentFile;
 return _budget.contains(String(identifier))?[self file:identifier]:nil;
}
- (void)setIdle:(BOOL)idle {
 idle=idle&&!NSProcessInfo.processInfo.lowPowerModeEnabled;
 if(_idle!=idle)DGDiagnostic(@"cache.idle",[NSString stringWithFormat:@"enabled=%d queued=%lu ready=%lu downloading=%d",idle,(unsigned long)_queue.works().size(),(unsigned long)_budget.count(),_task!=nil]);
 _idle=idle;
 NSURLSessionDownloadTask *task=_task;
 if(task&&!idle&&!_suspended){_suspended=YES;dispatch_async(Transfers(),^{[task suspend];});}
 else if(task&&idle&&_suspended){_suspended=NO;dispatch_async(Transfers(),^{[task resume];});}
 if(idle)[self pump];
}
- (void)cancelPrefetch {
 _idle=NO;
 NSURLSessionDownloadTask *task=_task;_task=nil;_downloading=nil;_suspended=NO;dispatch_async(Transfers(),^{[task cancel];});
}
- (void)pump {
 if(!_idle||_task||_staging.count||!_folder||UIApplication.sharedApplication.applicationState!=UIApplicationStateActive)return;
 if(_budget.bytes()>=VideoCacheBudget::diskLimit)return;
 for(const Work &work:_queue.works()){
  if(_budget.contains(work.id))continue;
  NSString *identifier=Text(work.id);
  if([_staging containsObject:identifier]||[_failed containsObject:identifier]||[_current isEqualToString:identifier]||DGIsSeenWork(work))continue;
  const auto play=DGReadPlaybackSources(_records[identifier]).first;
  if(!douglass::isProgressiveCacheSource(play))continue;
  NSURL *url=[NSURL URLWithString:Text(play)];if(![url.scheme.lowercaseString isEqualToString:@"https"]&&![url.scheme.lowercaseString isEqualToString:@"http"])continue;
  NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:25];
  [request setValue:DGUserAgent() forHTTPHeaderField:@"User-Agent"];[request setValue:@"https://www.douyin.com/" forHTTPHeaderField:@"Referer"];
  _downloading=identifier;_task=[_session downloadTaskWithRequest:request];_task.priority=NSURLSessionTaskPriorityLow;_suspended=NO;[_task resume];return;
 }
}
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didWriteData:(int64_t)bytesWritten totalBytesWritten:(int64_t)written totalBytesExpectedToWrite:(int64_t)expected {
 if(written>(int64_t)VideoCacheBudget::fileLimit||expected>(int64_t)VideoCacheBudget::fileLimit)[task cancel];
}
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)location {
 NSInteger status=[task.response isKindOfClass:NSHTTPURLResponse.class]?((NSHTTPURLResponse *)task.response).statusCode:0;
 NSNumber *size=nil;[location getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
 if(status!=200||size.unsignedLongLongValue==0||size.unsignedLongLongValue>VideoCacheBudget::fileLimit||!LooksLikeVideo(location)){
  dispatch_async(dispatch_get_main_queue(),^{if(task==self->_task&&self->_downloading)[self->_failed addObject:self->_downloading];});return;
 }
 NSFileManager *files=NSFileManager.defaultManager;NSURL *stage=[[files temporaryDirectory] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
 if(![files moveItemAtURL:location toURL:stage error:nil]){dispatch_async(dispatch_get_main_queue(),^{if(task==self->_task&&self->_downloading)[self->_failed addObject:self->_downloading];});return;}
 dispatch_async(dispatch_get_main_queue(),^{
  if(task!=self->_task){Remove(stage);return;}
  NSString *identifier=self->_downloading;NSURL *destination=[self file:identifier];NSUInteger generation=self->_generation;
  if(!self->_budget.canFit(size.unsignedLongLongValue)||!destination){[self->_failed addObject:identifier];Remove(stage);return;}
  [self->_staging addObject:identifier];
  dispatch_async(Disk(),^{
   BOOL moved=[NSFileManager.defaultManager moveItemAtURL:stage toURL:destination error:nil];if(!moved)Remove(stage);
   dispatch_async(dispatch_get_main_queue(),^{
    // The disk queue removes the previous account's folder after its pending moves.
    if(generation!=self->_generation)return;
    [self->_staging removeObject:identifier];
    if(!moved){[self->_failed addObject:identifier];[self pump];return;}
    if(!self->_queue.contains(String(identifier))){Remove(destination);[self pump];return;}
    if(!self->_budget.insert(String(identifier),size.unsignedLongLongValue)){
     [self->_failed addObject:identifier];Remove(destination);[self pump];return;
    }
    DGDiagnostic(@"cache.ready",[NSString stringWithFormat:@"files=%lu bytes=%llu",(unsigned long)self->_budget.count(),(unsigned long long)self->_budget.bytes()]);[self pump];
   });
  });
 });
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
 dispatch_async(dispatch_get_main_queue(),^{
  if(task!=self->_task)return;
  if(self->_downloading&&error)[self->_failed addObject:self->_downloading];
  self->_task=nil;self->_downloading=nil;self->_suspended=NO;
  if(error)DGDiagnostic(@"cache.download.error",[NSString stringWithFormat:@"code=%ld",(long)error.code]);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,280*NSEC_PER_MSEC),dispatch_get_main_queue(),^{[self pump];});
 });
}
@end

static DGUnwatchedCache *Cache(){static DGUnwatchedCache *cache;static dispatch_once_t once;dispatch_once(&once,^{cache=[DGUnwatchedCache new];});return cache;}
void DGCacheSetScope(NSString *scope){[Cache() setScope:scope];}
NSArray<NSDictionary *> *DGCacheReadyItems(void){return [Cache() ready];}
NSUInteger DGCachePendingCount(void){return [Cache() pendingCount];}
void DGCacheIngest(NSArray<NSDictionary *> *records){[Cache() ingest:records];}
void DGCacheSelectWork(NSString *identifier){[Cache() select:identifier];}
void DGCacheConsume(NSString *identifier){[Cache() consume:identifier];}
NSURL *DGCacheLocalVideo(NSString *identifier){return [Cache() urlFor:identifier];}
void DGCacheSetIdle(BOOL idle){[Cache() setIdle:idle];}

void DGCacheCancelPrefetch(void){[Cache() cancelPrefetch];}
