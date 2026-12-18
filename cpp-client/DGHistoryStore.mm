#import "DGHistoryStore.h"
#import "DGCommon.h"
#import "DGDiagnostics.h"
#include "HistoryPolicy.hpp"
#include "CachePolicy.hpp"
#include <memory>

BOOL DGHistoryArchived(NSDictionary *record){return [record[@"_dgArchive"]isKindOfClass:NSString.class];}
NSUInteger DGHistoryPhotoCount(NSDictionary *record){return DGHistoryArchived(record)?Number(record[@"_dgPhotoCount"]):Array(record[@"images"]).count;}
static NSURL *HistoryRoot(){return [[NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"DouGlassHistory" isDirectory:YES];}
static dispatch_queue_t HistoryIO(){static dispatch_queue_t queue;static dispatch_once_t once;dispatch_once(&once,^{queue=dispatch_queue_create("com.douglass.history-write",dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_UTILITY,0));});return queue;}
@interface DGHistoryPageCache:NSObject
@property(nonatomic,readonly) NSUInteger epoch,bytes,count;
- (NSDictionary *)objectForKey:(NSString *)key;
- (void)storePage:(NSDictionary *)page forKey:(NSString *)key cost:(NSUInteger)cost;
- (void)purge;
@end
@implementation DGHistoryPageCache{
 std::unique_ptr<douglass::ByteCacheBudget> _budget;NSMutableDictionary<NSString *,NSDictionary *> *_pages;NSUInteger _epoch;
}
- (instancetype)init{if((self=[super init])){_budget=std::make_unique<douglass::ByteCacheBudget>(8*1024*1024,8);_pages=[NSMutableDictionary dictionary];[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(purge) name:UIApplicationDidReceiveMemoryWarningNotification object:nil];}return self;}
- (NSUInteger)epoch{return _epoch;}
- (NSUInteger)bytes{return _budget->bytes();}
- (NSUInteger)count{return _budget->size();}
- (NSDictionary *)objectForKey:(NSString *)key{return _budget->touch(String(key))?_pages[key]:nil;}
- (void)storePage:(NSDictionary *)page forKey:(NSString *)key cost:(NSUInteger)cost{
 const auto admitted=_budget->insert(String(key),cost);for(const auto &evicted:admitted.evicted)[_pages removeObjectForKey:Text(evicted)];if(admitted.accepted)_pages[key]=page;
}
- (void)purge{++_epoch;_budget->clear();[_pages removeAllObjects];}
- (void)dealloc{[NSNotificationCenter.defaultCenter removeObserver:self];}
@end
static DGHistoryPageCache *HistoryPages(){static DGHistoryPageCache *cache;static dispatch_once_t once;dispatch_once(&once,^{cache=[DGHistoryPageCache new];});return cache;}
static NSURL *HistoryFile(NSString *relative){
 if(!relative.length||[relative containsString:@".."]||[relative hasPrefix:@"/"]||relative.pathComponents.count!=2||![relative.pathExtension isEqual:@"json"])return nil;
 NSURL *root=HistoryRoot(),*file=[root URLByAppendingPathComponent:relative];return [file.URLByStandardizingPath.path hasPrefix:[root.path stringByAppendingString:@"/"]]?file:nil;
}
static NSDictionary *HistoryMetadata(NSDictionary *record,NSString *page){
 NSMutableDictionary *meta=[NSMutableDictionary dictionary];
 for(NSString *key in @[@"id",@"contentKey",@"caption",@"author",@"avatar",@"cover",@"play",@"alternate",@"music",@"musicID",@"musicTitle",@"musicAuthor",@"musicCover",@"musicCollected",@"authorID",@"authorUID",@"authorFollowStatus",@"authorFollowStatusKnown",@"duration",@"publishedAt",@"comments",@"likes",@"collects",@"liked",@"likedKnown",@"collected",@"isAd",@"isLive",@"location",@"locationKind",@"pinned",@"hasLivePhoto",@"newInBatch"])if(record[key])meta[key]=record[key];
 meta[@"_dgArchive"]=page;meta[@"_dgPhotoCount"]=@(Array(record[@"images"]).count);return meta;
}
static NSDictionary *HistoryMerge(NSDictionary *full,NSDictionary *meta){
 if(![full isKindOfClass:NSDictionary.class])return nil;NSMutableDictionary *merged=[full mutableCopy];
 for(NSString *key in meta)if(![key hasPrefix:@"_dg"]&&![key isEqual:@"needsDetail"])merged[key]=meta[key];merged[@"_dgOrigin"]=meta[@"_dgArchive"];return merged;
}
@implementation DGHistoryStore{
 NSMutableArray<NSDictionary *> *_records;douglass::HistoryWindow _window;
 DGHistoryPageCache *_pages;NSMutableDictionary<NSString *,NSMutableIndexSet *> *_loads;NSMutableSet<NSString *> *_failedPages;
 NSMutableDictionary<NSNumber *,NSDictionary *> *_notifications;BOOL _notifyQueued,_focusQueued;
 NSString *_folder;NSUInteger _page,_epoch,_revision,_knownCount,_center;BOOL _bound;NSTimeInterval _writeFailureUntil;
}
- (instancetype)initWithRecords:(NSMutableArray<NSDictionary *> *)records{
 if((self=[super init])){_records=records;_folder=NSUUID.UUID.UUIDString;_loads=[NSMutableDictionary dictionary];_failedPages=[NSMutableSet set];_notifications=[NSMutableDictionary dictionary];_pages=HistoryPages();}return self;
}
- (void)notifyRows:(NSIndexSet *)rows{
 [rows enumerateIndexesUsingBlock:^(NSUInteger row,BOOL *stop){if(row<self->_records.count)self->_notifications[@(row)]=self->_records[row];}];
 if(_notifyQueued||!_notifications.count)return;_notifyQueued=YES;NSUInteger epoch=_epoch;__weak DGHistoryStore *weak=self;
 dispatch_async(dispatch_get_main_queue(),^{DGHistoryStore *store=weak;if(!store||epoch!=store->_epoch)return;store->_notifyQueued=NO;NSDictionary *pending=store->_notifications.copy;[store->_notifications removeAllObjects];NSMutableIndexSet *valid=[NSMutableIndexSet indexSet];
  for(NSNumber *key in pending){NSUInteger row=key.unsignedIntegerValue;if(row<store->_records.count&&store->_records[row]==pending[key])[valid addIndex:row];}
  if(valid.count&&store.changed)store.changed(valid);
 });
}
- (void)invalidateLoads{++_epoch;[_loads removeAllObjects];[_notifications removeAllObjects];_notifyQueued=_focusQueued=NO;}
- (void)queueFocus{
 if(!_bound||_focusQueued)return;_focusQueued=YES;NSUInteger epoch=_epoch;__weak DGHistoryStore *weak=self;
 dispatch_async(dispatch_get_main_queue(),^{DGHistoryStore *store=weak;if(!store||epoch!=store->_epoch)return;store->_focusQueued=NO;[store focusRecords:store->_records at:store->_center revision:store->_revision];});
}
- (void)markMissingAt:(NSUInteger)index{
 if(index>=_records.count||!DGHistoryArchived(_records[index])||[_records[index][@"needsDetail"]boolValue])return;
 NSMutableDictionary *retry=[_records[index]mutableCopy];retry[@"needsDetail"]=@YES;_records[index]=retry;[self notifyRows:[NSIndexSet indexSetWithIndex:index]];
 DGDiagnostic(@"history.detail_fallback",[NSString stringWithFormat:@"row=%lu",(unsigned long)index]);
}
- (void)noteRecordAt:(NSUInteger)index{if(index<_records.count)_window.record(index,!DGHistoryArchived(_records[index]));}
- (void)reindex{_bound=NO;[self invalidateLoads];_window.reset();}
- (NSDictionary *)readyAt:(NSUInteger)index{
 if(index>=_records.count)return nil;NSDictionary *record=_records[index];if(!DGHistoryArchived(record)){[self noteRecordAt:index];return record;}
 NSDictionary *page=[_pages objectForKey:record[@"_dgArchive"]],*full=HistoryMerge(page[Text(String(record[@"id"]))],record);
 if(full){_records[index]=full;_window.record(index,true);}return full;
}
- (void)loadAt:(NSUInteger)index{
 if(index>=_records.count||!DGHistoryArchived(_records[index]))return;
 NSString *relative=_records[index][@"_dgArchive"];NSMutableIndexSet *waiting=_loads[relative];if(waiting){[waiting addIndex:index];return;}
 if([self readyAt:index]){[self notifyRows:[NSIndexSet indexSetWithIndex:index]];return;}
 if([_failedPages containsObject:relative]){[self markMissingAt:index];return;}if(_loads.count>=4)return;
 NSURL *file=HistoryFile(relative);if(!file){[self markMissingAt:index];return;}_loads[relative]=[NSMutableIndexSet indexSetWithIndex:index];NSUInteger epoch=_epoch,cacheEpoch=_pages.epoch;
 __weak DGHistoryStore *weak=self;
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{@autoreleasepool{
  NSNumber *size=nil;[file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];NSData *data=size.unsignedLongLongValue<=8*1024*1024?[NSData dataWithContentsOfURL:file]:nil;id value=data.length?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;NSDictionary *page=[value isKindOfClass:NSDictionary.class]?value:nil;
  dispatch_async(dispatch_get_main_queue(),^{
   DGHistoryStore *store=weak;if(!store||epoch!=store->_epoch)return;NSIndexSet *indices=[store->_loads[relative]copy];[store->_loads removeObjectForKey:relative];if(page&&cacheEpoch==store->_pages.epoch)[store->_pages storePage:page forKey:relative cost:data.length*3];else if(!page)[store->_failedPages addObject:relative];
   NSMutableIndexSet *changed=[NSMutableIndexSet indexSet];[indices enumerateIndexesUsingBlock:^(NSUInteger row,BOOL *stop){if(row>=store->_records.count)return;NSDictionary *meta=store->_records[row];if(![meta[@"_dgArchive"]isEqual:relative])return;NSDictionary *full=HistoryMerge(page[Text(String(meta[@"id"]))],meta);if(full){store->_records[row]=full;store->_window.record(row,true);[changed addIndex:row];}else{[store->_failedPages addObject:relative];NSMutableDictionary *retry=[meta mutableCopy];retry[@"needsDetail"]=@YES;store->_records[row]=retry;[changed addIndex:row];}}];
   [store notifyRows:changed];DGDiagnostic(@"history.page_loaded",[NSString stringWithFormat:@"rows=%lu success=%d cache_bytes=%lu cache_pages=%lu",(unsigned long)changed.count,page!=nil,(unsigned long)store->_pages.bytes,(unsigned long)store->_pages.count]);
   [store queueFocus];
  });
 }});
}
- (void)focusRecords:(NSMutableArray<NSDictionary *> *)records at:(NSUInteger)center revision:(NSUInteger)revision{
 if(!_bound||records!=_records||revision!=_revision||records.count<_knownCount){_records=records;_revision=revision;_bound=YES;[self invalidateLoads];_knownCount=0;_window.reset();[_failedPages removeAllObjects];}
 for(NSUInteger row=_knownCount;row<_records.count;++row)[self noteRecordAt:row];_knownCount=_records.count;_center=MIN(center,_records.count?_records.count-1:0);
 std::vector<std::size_t> pins;NSIndexSet *kept=self.pinnedIndices;for(NSUInteger row=kept?kept.firstIndex:NSNotFound;row!=NSNotFound;row=[kept indexGreaterThanIndex:row])pins.push_back(row);_window.pin(pins);
 NSUInteger first=_center>12?_center-12:0,last=MIN(_records.count,_center+17);for(NSUInteger row=first;row<last;++row)if(DGHistoryArchived(_records[row]))[self loadAt:row];
 for(auto row:pins)if(row<_records.count&&DGHistoryArchived(_records[row]))[self loadAt:row];
 if(NSDate.timeIntervalSinceReferenceDate<_writeFailureUntil)return;const auto victims=_window.archive(_records.count,_center);if(victims.empty())return;
 NSString *relative=[NSString stringWithFormat:@"%@/%lu.json",_folder,(unsigned long)++_page];NSURL *file=HistoryFile(relative);NSUInteger epoch=_epoch;NSMutableDictionary *page=[NSMutableDictionary dictionary];NSMutableArray *original=[NSMutableArray array],*positions=[NSMutableArray array];
 __weak DGHistoryStore *weak=self;NSMutableIndexSet *reused=[NSMutableIndexSet indexSet];
 for(auto row:victims){
  NSDictionary *record=_records[row];if(DGHistoryArchived(record)){_window.archived(row,true);continue;}
  NSString *origin=[record[@"_dgOrigin"]isKindOfClass:NSString.class]?record[@"_dgOrigin"]:nil;NSDictionary *prior=[_pages objectForKey:origin?:@""][Text(String(record[@"id"]))];BOOL same=prior!=nil;
  for(NSString *key in @[@"images",@"imageMotions",@"musicSources",@"variants",@"needsDetail",@"mobileBrief"]){id current=record[key],old=prior[key];if(current!=old&&![current isEqual:old])same=NO;}
  if(same){_records[row]=HistoryMetadata(record,origin);_window.archived(row,true);[reused addIndex:row];continue;}
  [original addObject:record];[positions addObject:@(row)];page[Text(String(record[@"id"]))]=record;
 }
 [self notifyRows:reused];
 if(!positions.count){if(reused.count)[self queueFocus];return;}
 dispatch_async(HistoryIO(),^{@autoreleasepool{
  NSData *data=[NSJSONSerialization dataWithJSONObject:page options:0 error:nil];BOOL ok=NO;if(data.length&&data.length<=8*1024*1024){[NSFileManager.defaultManager createDirectoryAtURL:file.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];ok=[data writeToURL:file options:NSDataWritingAtomic error:nil];}
  dispatch_async(dispatch_get_main_queue(),^{
   DGHistoryStore *store=weak;if(!store||epoch!=store->_epoch)return;if(!ok)store->_writeFailureUntil=NSDate.timeIntervalSinceReferenceDate+60;NSMutableIndexSet *changed=[NSMutableIndexSet indexSet];
   for(NSUInteger n=0;n<positions.count;++n){NSUInteger row=[positions[n]unsignedIntegerValue];BOOL valid=ok&&row<store->_records.count&&store->_records[row]==original[n]&&!store->_window.keeps(row,store->_center);store->_window.archived(row,valid);if(valid){store->_records[row]=HistoryMetadata(original[n],relative);[changed addIndex:row];}}
   [store notifyRows:changed];DGDiagnostic(@"history.window",[NSString stringWithFormat:@"rows=%lu resident_payloads=%lu archived=%lu bytes=%lu",(unsigned long)store->_records.count,(unsigned long)store->_window.resident(),(unsigned long)changed.count,(unsigned long)data.length]);
   if(ok)[store queueFocus];
  });
 }});
}
- (void)purge{[_pages purge];}
@end
