#pragma once
#import <Foundation/Foundation.h>
BOOL DGHistoryArchived(NSDictionary *record);
NSUInteger DGHistoryPhotoCount(NSDictionary *record);
@interface DGHistoryStore:NSObject
@property(nonatomic,copy) void (^changed)(NSIndexSet *indices);
@property(nonatomic,copy) NSIndexSet *pinnedIndices;
- (instancetype)initWithRecords:(NSMutableArray<NSDictionary *> *)records;
- (void)focusRecords:(NSMutableArray<NSDictionary *> *)records at:(NSUInteger)center revision:(NSUInteger)revision;
- (NSDictionary *)readyAt:(NSUInteger)index;
- (void)loadAt:(NSUInteger)index;
- (void)noteRecordAt:(NSUInteger)index;
- (void)reindex;
- (void)purge;
@end
