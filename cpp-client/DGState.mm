#import "DGFeedCache.h"
#include "RecommendationPolicy.hpp"

namespace {
NSString *Scope=@"anonymous";
douglass::SeenWorks Seen;
BOOL Loaded=NO,Dirty=NO,WritePending=NO;
douglass::RecommendationPolicy Interests;
BOOL InterestsLoaded=NO,InterestsDirty=NO;
NSString *SeenKey(){return [@"douglass.seen." stringByAppendingString:Scope];}
NSString *InterestsKey(){return [@"douglass.recommendation." stringByAppendingString:Scope];}

douglass::FeedInterest WorkInterest(NSDictionary *record){
 douglass::FeedInterest interest;
 interest.workID=String(record[@"id"]);
 interest.authorID=String(record[@"authorID"]);if(interest.authorID.empty())interest.authorID=String(record[@"authorUID"]);
 interest.musicID=String(record[@"musicID"]);
 interest.strength=[record[@"collected"]boolValue]?3:[record[@"liked"]boolValue]?2:1;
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
  interest.strength=(int)std::clamp(Number(entry[@"strength"]),1LL,3LL);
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
 [NSUserDefaults.standardUserDefaults setObject:Scope forKey:@"douglass.feed.scope"];
 DGCacheSetScope(Scope);ReadSeen();
}
void DGRestoreFeedScope(void){DGSeenScope([NSUserDefaults.standardUserDefaults stringForKey:@"douglass.feed.scope"]?:@"");DGCacheSetScope(Scope);}
BOOL DGIsSeenWork(const Work &work){ReadSeen();return Seen.contains(work);}
BOOL DGContentAllowed(const Work &work){
 NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
 if([prefs boolForKey:@"douglass.filter.ads"]&&work.isAd)return NO;
 BOOL filterLive=[prefs objectForKey:@"douglass.filter.live"]?[prefs boolForKey:@"douglass.filter.live"]:YES;
 return !(filterLive&&work.isLive)&&!DGIsSeenWork(work);
}
void DGRecordViewed(const Work &work){
 if(work.id.empty())return;
 ReadSeen();
 if(Seen.mark(work))Dirty=YES;
 DGCacheConsume(Text(work.id));
 FlushSoon();
}
void DGLearnRecommendation(NSDictionary *record){
 if(!record||[record[@"isAd"]boolValue]||[record[@"isLive"]boolValue])return;
 ReadInterests();
 if(Interests.observe(WorkInterest(record))){InterestsDirty=YES;FlushSoon();}
}
NSArray<NSDictionary *> *DGRankRecommendations(NSArray<NSDictionary *> *works){
 if(works.count<2)return works;
 ReadInterests();
 if(Interests.history().empty())return works;
 std::vector<douglass::FeedInterest> candidates;
 candidates.reserve(works.count);
 for(NSDictionary *record in works)candidates.push_back(WorkInterest(record));
 const auto order=Interests.order(candidates);
 NSMutableArray *sorted=[NSMutableArray arrayWithCapacity:works.count];
 for(auto index:order)[sorted addObject:works[index]];
 return sorted;
}
