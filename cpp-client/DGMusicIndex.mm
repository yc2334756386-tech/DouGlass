#import "DGMusicIndex.h"
#import "DGFeedCache.h"
#include "CachePolicy.hpp"

namespace {
constexpr NSUInteger Limit=240;
NSString *IndexedScope;
NSMutableArray<NSDictionary *> *Rows;
NSMutableDictionary<NSString *,NSDictionary *> *ByWork;
NSMutableDictionary<NSString *,NSString *> *Covers;
NSString *ArtworkScope;
void PrepareArtwork(){NSString *scope=DGCurrentFeedScope();if(![ArtworkScope isEqualToString:scope]){ArtworkScope=scope.copy;Covers=[NSMutableDictionary dictionary];}}
NSURL *IndexFile(){return [[NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"KnownOriginalSoundWorks.json"];}
dispatch_queue_t IndexIO(){static dispatch_queue_t queue;static dispatch_once_t once;dispatch_once(&once,^{queue=dispatch_queue_create("com.douglass.music-index",DISPATCH_QUEUE_SERIAL);});return queue;}
BOOL Pending=NO,Restoring=NO,Dirty=NO;NSUInteger Generation=0;
void SaveSoon();
void Load(){
 NSString *scope=DGCurrentFeedScope();if([IndexedScope isEqualToString:scope])return;
 IndexedScope=scope.copy;const NSUInteger generation=++Generation;Pending=Dirty=NO;Restoring=YES;
 Rows=[NSMutableArray array];ByWork=[NSMutableDictionary dictionary];PrepareArtwork();
 dispatch_async(IndexIO(),^{@autoreleasepool{
  NSURL *file=IndexFile();NSNumber *bytes=nil;[file getResourceValue:&bytes forKey:NSURLFileSizeKey error:nil];
  NSData *data=bytes.unsignedLongLongValue<=2*1024*1024?[NSData dataWithContentsOfURL:file]:nil;
  id saved=data.length?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
  NSMutableArray *valid=[NSMutableArray array];double now=NSDate.date.timeIntervalSince1970;
  if([saved isKindOfClass:NSDictionary.class]&&[saved[@"scope"]isEqual:scope])for(id raw in Array(saved[@"items"])){
   if(![raw isKindOfClass:NSDictionary.class]||!douglass::snapshotIsFresh([raw[@"at"]doubleValue],now,7200))continue;
   id work=raw[@"work"];if([work isKindOfClass:NSDictionary.class]&&String(work[@"id"]).size())[valid addObject:raw];if(valid.count==Limit)break;
  }
  dispatch_async(dispatch_get_main_queue(),^{
   if(generation!=Generation||![IndexedScope isEqual:scope])return;Restoring=NO;
   for(NSDictionary *entry in valid){NSDictionary *work=entry[@"work"];NSString *key=Text(String(work[@"id"]));if(ByWork[key])continue;[Rows addObject:entry];ByWork[key]=entry;DGRememberMusicArtwork(Text(String(work[@"musicID"])),Text(String(work[@"musicCover"])));}
   while(Rows.count>Limit){NSString *key=Text(String(Rows.lastObject[@"work"][@"id"]));[ByWork removeObjectForKey:key];[Rows removeLastObject];}
   [NSNotificationCenter.defaultCenter postNotificationName:@"DGMusicIndexLoaded" object:nil];if(Dirty){Dirty=NO;SaveSoon();}
  });
 }});
}
void SaveSoon(){
 if(Restoring){Dirty=YES;return;}if(Pending)return;Pending=YES;NSUInteger generation=Generation;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC),dispatch_get_main_queue(),^{
  if(generation!=Generation)return;Pending=NO;
  NSDictionary *index=@{@"scope":IndexedScope,@"items":Rows.copy};
  dispatch_async(IndexIO(),^{NSData *data=[NSJSONSerialization dataWithJSONObject:index options:0 error:nil];if(data.length&&data.length<2*1024*1024)[data writeToURL:IndexFile() options:NSDataWritingAtomic error:nil];});
 });
}
}
void DGRememberMusicArtwork(NSString *musicID,NSString *cover){if(!musicID.length||!cover.length)return;PrepareArtwork();Covers[musicID]=cover;while(Covers.count>Limit){NSString *old=Covers.allKeys.firstObject;if([old isEqualToString:musicID])old=Covers.allKeys.lastObject;[Covers removeObjectForKey:old];}}
NSString *DGKnownMusicArtwork(NSString *musicID){if(!musicID.length)return @"";PrepareArtwork();return Covers[musicID]?:@"";}
NSString *DGMusicArtworkForRecord(NSDictionary *work){NSString *cover=Text(String(work[@"musicCover"]));return cover.length?cover:DGKnownMusicArtwork(Text(String(work[@"musicID"])));}
void DGIndexMusicWorks(NSArray<NSDictionary *> *records){
 if(!records.count)return;
 BOOL changed=NO;
 for(NSDictionary *record in records){
  if(![record isKindOfClass:NSDictionary.class])continue;
  NSString *music=Text(String(record[@"musicID"])),*work=Text(String(record[@"id"]));
  if(!music.length||!work.length||(!String(record[@"play"]).size()&&!Array(record[@"images"]).count))continue;
  Load();DGRememberMusicArtwork(music,Text(String(record[@"musicCover"])));NSDictionary *previous=ByWork[work];
  if(previous&&[previous[@"work"]isEqual:record])continue;
  if(previous)[Rows removeObjectIdenticalTo:previous];
  NSDictionary *entry=@{@"work":record,@"at":@(NSDate.date.timeIntervalSince1970)};
  [Rows insertObject:entry atIndex:0];ByWork[work]=entry;changed=YES;
 }
 while(Rows.count>Limit){NSString *work=Text(String(Rows.lastObject[@"work"][@"id"]));[ByWork removeObjectForKey:work];[Rows removeLastObject];}
 if(changed)SaveSoon();
}
NSArray<NSDictionary *> *DGIndexedMusicWorks(NSString *musicID){
 if(!musicID.length)return @[];
 Load();NSMutableArray *results=[NSMutableArray array];double now=NSDate.date.timeIntervalSince1970;
 for(NSDictionary *entry in Rows){NSDictionary *work=entry[@"work"];if(douglass::snapshotIsFresh([entry[@"at"]doubleValue],now,7200)&&[Text(String(work[@"musicID"]))isEqualToString:musicID])[results addObject:work];}
 return results;
}
