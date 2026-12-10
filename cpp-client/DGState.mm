#import "DGFeedCache.h"
#include "RecommendationPolicy.hpp"
#include "ChannelState.hpp"
#include <numeric>

namespace {
NSString *Scope=@"anonymous";
douglass::SeenWorks Seen;
BOOL Loaded=NO,Dirty=NO,WritePending=NO;
NSUInteger SeenRevision=0;
douglass::RecommendationPolicy Interests;
BOOL InterestsLoaded=NO,InterestsDirty=NO;
NSArray<NSDictionary *> *DiscoveryRecords;
douglass::FeedPagination DiscoveryPrefetchPage;
CFTimeInterval NextDiscoveryPrefetch=0;
CFTimeInterval LatestDiscoveryBatch=0;
NSUInteger DiscoveryScopeRevision=0;
BOOL DiscoveryPrefetchLoading=NO;
constexpr NSUInteger discoveryLimit=32;
NSString *SeenKey(){return [@"douglass.seen." stringByAppendingString:Scope];}
NSString *InterestsKey(){return [@"douglass.recommendation." stringByAppendingString:Scope];}

douglass::FeedInterest WorkInterest(NSDictionary *record){
 douglass::FeedInterest interest;
 interest.workID=String(record[@"id"]);
 interest.authorID=String(record[@"authorID"]);if(interest.authorID.empty())interest.authorID=String(record[@"authorUID"]);
 interest.musicID=String(record[@"musicID"]);
 NSString *caption=Text(String(record[@"caption"]));
 if(![caption containsString:@"#"])return interest;
 static NSRegularExpression *tag;static dispatch_once_t once;
 dispatch_once(&once,^{tag=[NSRegularExpression regularExpressionWithPattern:@"#([\\p{L}\\p{M}\\p{N}_]{2,40})" options:0 error:nil];});
 NSMutableOrderedSet<NSString *> *topics=[NSMutableOrderedSet orderedSetWithCapacity:6];
 [tag enumerateMatchesInString:caption options:0 range:NSMakeRange(0,caption.length) usingBlock:^(NSTextCheckingResult *match,NSMatchingFlags flags,BOOL *stop){
  if(!match)return;
  NSString *topic=[caption substringWithRange:[match rangeAtIndex:1]];
  [topics addObject:topic.lowercaseString.precomposedStringWithCanonicalMapping];
  if(topics.count==6)*stop=YES;
 }];
 for(NSString *topic in topics)interest.topics.push_back(String(topic));
 return interest;
}
void ReadInterests(){
 if(InterestsLoaded)return;
 InterestsLoaded=YES;
 NSArray *saved=[NSUserDefaults.standardUserDefaults arrayForKey:InterestsKey()];
 const auto count=MIN(saved.count,douglass::RecommendationPolicy::historyLimit);
 for(NSUInteger i=count;i>0;--i){
  id entry=saved[i-1];
  if(![entry isKindOfClass:NSDictionary.class])continue;
  douglass::FeedInterest interest{String(entry[@"id"]),String(entry[@"authorID"]),String(entry[@"musicID"]),{}};
  interest.strength=static_cast<int>(std::clamp<NSInteger>([entry[@"strength"] integerValue],1,3));
  for(id topic in Array(entry[@"topics"])){
   if(interest.topics.size()>=6)break;
   if([topic isKindOfClass:NSString.class]&&[topic length]<=40)interest.topics.push_back(String(topic));
  }
  Interests.observe(std::move(interest));
 }
}
void FlushInterests(){
 if(!InterestsDirty)return;
 InterestsDirty=NO;
 NSMutableArray *saved=[NSMutableArray arrayWithCapacity:Interests.history().size()];
 for(const auto &entry:Interests.history()){
  NSMutableArray *topics=[NSMutableArray arrayWithCapacity:entry.topics.size()];
  for(const auto &topic:entry.topics)[topics addObject:Text(topic)];
  [saved addObject:@{@"id":Text(entry.workID),@"authorID":Text(entry.authorID),@"musicID":Text(entry.musicID),@"topics":topics,@"strength":@(entry.strength)}];
 }
 [NSUserDefaults.standardUserDefaults setObject:saved forKey:InterestsKey()];
}
void FlushSoon(){
 if(WritePending)return;
 WritePending=YES;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1300*NSEC_PER_MSEC),dispatch_get_main_queue(),^{WritePending=NO;DGFlushSeen();});
}
void ReadSeen(){
 if(Loaded)return;
 NSArray *saved=[NSUserDefaults.standardUserDefaults arrayForKey:SeenKey()];
 std::vector<std::string> keys;
 keys.reserve(saved.count);
 for(id key in saved)if([key isKindOfClass:NSString.class])keys.push_back(String(key));
 Seen.restore(keys);
 Loaded=YES;
}
}
NSString *DGCurrentFeedScope(void){return Scope;}
void DGFlushSeen(void){
 FlushInterests();
 if(!Dirty||!Loaded)return;
 Dirty=NO;
 NSMutableArray *keys=[NSMutableArray arrayWithCapacity:Seen.records().size()];
 for(const auto &key:Seen.records())[keys addObject:Text(key)];
 [NSUserDefaults.standardUserDefaults setObject:keys forKey:SeenKey()];
}
void DGSeenScope(NSString *uid){
 NSString *scope=uid.length?uid:@"anonymous";
 if([scope isEqualToString:Scope])return;
 DGFlushSeen();Scope=scope.copy;Loaded=NO;InterestsLoaded=NO;Interests.clear();
 ++SeenRevision;
 ++DiscoveryScopeRevision;
 DiscoveryRecords=nil;
 DiscoveryPrefetchPage.reset();
 NextDiscoveryPrefetch=0;
 LatestDiscoveryBatch=0;
 DiscoveryPrefetchLoading=NO;
 [NSUserDefaults.standardUserDefaults setObject:Scope forKey:@"douglass.feed.scope"];
 DGCacheSetScope(Scope);ReadSeen();
}
void DGRestoreFeedScope(void){DGSeenScope([NSUserDefaults.standardUserDefaults stringForKey:@"douglass.feed.scope"]?:@"");DGCacheSetScope(Scope);}
BOOL DGIsSeenWork(const Work &work){ReadSeen();return Seen.contains(work);}
NSUInteger DGSeenRevision(void){return SeenRevision;}
BOOL DGContentAllowed(const Work &work){
 NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
 if([prefs boolForKey:@"douglass.filter.ads"]&&work.isAd)return NO;
 BOOL filterLive=[prefs objectForKey:@"douglass.filter.live"]?[prefs boolForKey:@"douglass.filter.live"]:YES;
 return !(filterLive&&work.isLive)&&!DGIsSeenWork(work);
}
void DGRecordViewed(const Work &work){
 if(work.id.empty())return;
 ReadSeen();
 if(Seen.mark(work)){Dirty=YES;++SeenRevision;}
 DGCacheConsume(Text(work.id));
 FlushSoon();
}
void DGLearnRecommendation(NSDictionary *record,int strength){
 if(!record||[record[@"isAd"]boolValue]||[record[@"isLive"]boolValue])return;
 ReadInterests();
 auto interest=WorkInterest(record);
 interest.strength=strength;
 if(Interests.observe(std::move(interest))){InterestsDirty=YES;FlushSoon();}
}
std::vector<std::size_t> DGRecommendationOrder(NSArray<NSDictionary *> *works){
 ReadInterests();
 if(works.count<2||Interests.history().empty()){
  std::vector<std::size_t> order(works.count);
  std::iota(order.begin(),order.end(),0);
  return order;
 }
 std::vector<douglass::FeedInterest> candidates;
 candidates.reserve(works.count);
 for(NSDictionary *record in works)candidates.push_back(WorkInterest(record));
 return Interests.order(candidates);
}
NSArray<NSDictionary *> *DGDiscoveryRecommendations(void){
 NSMutableArray<NSDictionary *> *available=[NSMutableArray arrayWithCapacity:DiscoveryRecords.count];
 for(NSDictionary *record in DiscoveryRecords){
  const Work work=ReadWorkSummary(record);
  if(!work.isLive&&DGContentAllowed(work))[available addObject:record];
 }
 return available;
}
void DGSeedDiscoveryRecommendations(NSArray<NSDictionary *> *records){
 if(!records.count)return;
 douglass::WorkAdmission admission;
 NSMutableArray<NSDictionary *> *available=[NSMutableArray arrayWithCapacity:discoveryLimit];
 BOOL admittedBatch=NO;
 for(NSArray *source in @[records,DiscoveryRecords?:@[]]){
  for(id record in source){
   if(![record isKindOfClass:NSDictionary.class])continue;
   const Work work=ReadWorkSummary(record);
   if(work.isLive||!DGContentAllowed(work)||!admission.accept(work))continue;
   [available addObject:record];
   if(source==records)admittedBatch=YES;
   if(available.count==discoveryLimit)break;
  }
  if(available.count==discoveryLimit)break;
 }
 DiscoveryRecords=available.copy;
 if(admittedBatch)LatestDiscoveryBatch=CACurrentMediaTime();
}
void DGPrefetchDiscoveryRecommendations(DGBridge *bridge){
 const CFTimeInterval now=CACurrentMediaTime();
 if(!bridge||DiscoveryPrefetchLoading||now<NextDiscoveryPrefetch||NSProcessInfo.processInfo.lowPowerModeEnabled||
    UIApplication.sharedApplication.applicationState!=UIApplicationStateActive)return;
 if(now-LatestDiscoveryBatch<180&&DGDiscoveryRecommendations().count>=12){
  NextDiscoveryPrefetch=now+45;
  return;
 }
 DiscoveryPrefetchLoading=YES;
 NextDiscoveryPrefetch=now+75;
 const NSUInteger revision=DiscoveryScopeRevision;
 [bridge request:@"feed" parameters:@{@"refresh":@(DiscoveryPrefetchPage.nextRefresh()),
    @"cursor":Text(DiscoveryPrefetchPage.cursor()),@"manual":@YES,@"_backgroundSearch":@YES}
    completion:^(NSDictionary *result,NSString *error){
  if(revision!=DiscoveryScopeRevision)return;
  DiscoveryPrefetchLoading=NO;
  if(error)return;
  NSArray *records=Array(result[@"items"]);
  DiscoveryPrefetchPage.accept(String(result[@"cursor"]),records.count,[result[@"more"] boolValue]);
  DGSeedDiscoveryRecommendations(records);
 }];
}
