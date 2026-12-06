#pragma once
#import "DGCommon.h"
NSString *DGCurrentFeedScope(void);
void DGRestoreFeedScope(void);
BOOL DGIsSeenWork(const Work &work);
NSUInteger DGSeenRevision(void);
void DGRecordViewed(const Work &work);
void DGLearnRecommendation(NSDictionary *work, int strength);
std::vector<std::size_t> DGRecommendationOrder(NSArray<NSDictionary *> *works);
void DGSeedDiscoveryRecommendations(NSArray<NSDictionary *> *records);
NSArray<NSDictionary *> *DGDiscoveryRecommendations(void);
void DGPrefetchDiscoveryRecommendations(DGBridge *bridge);
void DGFlushSeen(void);

void DGCacheSetScope(NSString *scope);
NSArray<NSDictionary *> *DGCacheReadyItems(void);
NSUInteger DGCachePendingCount(void);
void DGCacheIngest(NSArray<NSDictionary *> *records);
void DGCacheSelectWork(NSString *identifier);
void DGCacheConsume(NSString *identifier);
NSURL *DGCacheLocalVideo(NSString *identifier);
void DGCacheSetIdle(BOOL idle);

void DGCacheCancelPrefetch(void);
