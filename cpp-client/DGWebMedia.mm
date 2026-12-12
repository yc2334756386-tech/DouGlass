#import "DGCommon.h"
#import "DGMusicIndex.h"
#include "MediaSources.hpp"
#include "WebPayload.hpp"
#import "DGDiagnostics.h"
#include <atomic>
#import <objc/runtime.h>

@interface DGCommentPayload:NSObject{
@public std::shared_ptr<const std::vector<Comment>> rows;
}
@end
@implementation DGCommentPayload
@end
static char DGNativeCommentKey;
std::shared_ptr<const std::vector<Comment>> DGNativeComments(NSDictionary *page){DGCommentPayload *payload=objc_getAssociatedObject(page,&DGNativeCommentKey);return payload?payload->rows:nullptr;}
NSUInteger DGCommentRowCount(NSDictionary *page){auto rows=DGNativeComments(page);return rows?rows->size():Array(page[@"items"]).count;}
void DGCopyNativeComments(NSDictionary *source,NSDictionary *destination){id payload=objc_getAssociatedObject(source,&DGNativeCommentKey);if(payload)objc_setAssociatedObject(destination,&DGNativeCommentKey,payload,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}

namespace {
std::vector<std::string> SourceURLs(id value) {
    std::vector<std::string> urls;
    for (id item in Array(value)) {
        if (![item isKindOfClass:NSString.class]) continue;
        std::string url=String(item);
        if (url.starts_with("//")) url="https:"+url;
        if (url.starts_with("https://")||url.starts_with("http://")) urls.push_back(std::move(url));
    }
    return urls;
}

double FiniteNumber(id value) {
    if(![value respondsToSelector:@selector(doubleValue)])return 0;
    double number=[value doubleValue];return std::isfinite(number)?std::max(0.,number):0;
}
void AddVariant(NSMutableDictionary *variants,NSString *key,const douglass::PlaybackSource &source) {
    if(!source.primary.empty())variants[key]=@{@"play":Text(source.primary),@"alternate":Text(source.alternate),@"fps":@(source.fps),@"shortSide":@(source.shortSide)};
}
}
namespace {
std::atomic_bool EmojiCatalogKnown{false};
douglass::DanmakuCatalog &SharedEmojiCatalog(){static douglass::DanmakuCatalog catalog;return catalog;}
class FoundationWebReader final:public douglass::WebReader {
    NSMutableDictionary<NSString *,id> *decoded_=[NSMutableDictionary dictionary];
    mutable std::unordered_map<std::string,NSString *> names_;
    static id object(const void *value){return (__bridge id)value;}
    static const void *handle(id value){return value&&value!=NSNull.null?(__bridge const void *)value:nullptr;}
public:
    douglass::WebKind kind(const void *value) const override {
        id raw=object(value);if(!raw||raw==NSNull.null)return douglass::WebKind::none;
        if([raw isKindOfClass:NSDictionary.class])return douglass::WebKind::object;
        if([raw isKindOfClass:NSArray.class])return douglass::WebKind::array;
        if([raw isKindOfClass:NSString.class])return douglass::WebKind::string;
        if([raw isKindOfClass:NSNumber.class])return douglass::WebKind::number;
        return douglass::WebKind::none;
    }
    const void *field(const void *value,std::string_view key) const override {
        id raw=object(value);if(![raw isKindOfClass:NSDictionary.class])return nullptr;
        auto [entry,inserted]=names_.try_emplace(std::string(key),nil);
        if(inserted)entry->second=[[NSString alloc]initWithBytes:key.data() length:key.size() encoding:NSUTF8StringEncoding];NSString *name=entry->second;
        return handle(raw[name]);
    }
    const void *at(const void *value,std::size_t index) const override {
        id raw=object(value);return [raw isKindOfClass:NSArray.class]&&index<[raw count]?handle(raw[index]):nullptr;
    }
    std::size_t size(const void *value) const override {
        id raw=object(value);return [raw isKindOfClass:NSArray.class]||[raw isKindOfClass:NSDictionary.class]?[raw count]:0;
    }
    std::vector<std::string> keys(const void *value,std::size_t limit) const override {
        std::vector<std::string> keys;id raw=object(value);if(![raw isKindOfClass:NSDictionary.class])return keys;
        for(id key in raw){if([key isKindOfClass:NSString.class])keys.push_back(String(key));if(keys.size()>=limit)break;}return keys;
    }
    std::string text(const void *value) const override {
        id raw=object(value);return [raw isKindOfClass:NSString.class]||[raw isKindOfClass:NSNumber.class]?String(raw):std::string{};
    }
    double number(const void *value) const override {id raw=object(value);return [raw respondsToSelector:@selector(doubleValue)]?[raw doubleValue]:0;}
    const void *decode(const void *value) const override {
        id raw=object(value);if(![raw isKindOfClass:NSString.class]||[raw length]>65536)return value;
        NSString *text=[raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if(![text hasPrefix:@"{"]&&![text hasPrefix:@"["])return value;
        id cached=decoded_[text];if(!cached){cached=[NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil]?:NSNull.null;decoded_[text]=cached;}
        return handle(cached);
    }
};
NSArray *NativeStrings(const std::vector<std::string> &strings){NSMutableArray *values=[NSMutableArray arrayWithCapacity:strings.size()];for(const auto &text:strings)[values addObject:Text(text)];return values;}
NSDictionary *NativeWork(const douglass::WebWork &row){
    const auto &w=row.work;NSMutableDictionary *variants=[NSMutableDictionary dictionary];
    AddVariant(variants,@"quality",row.sources.quality);AddVariant(variants,@"smooth",row.sources.smooth);AddVariant(variants,@"qualityFPS",row.sources.qualityFPS);
    AddVariant(variants,@"original",row.sources.original);
    return @{@"id":Text(w.id),@"contentKey":Text(w.contentKey),@"caption":Text(w.caption),@"author":Text(w.author),@"authorID":Text(w.authorID),@"authorUID":Text(w.authorUID),@"avatar":Text(w.avatar),@"cover":Text(w.cover),@"play":Text(w.play),@"alternate":Text(w.alternate),@"variants":variants,@"images":NativeStrings(w.images),@"imageMotions":NativeStrings(w.imageMotions),@"hasLivePhoto":@(row.hasLivePhoto),@"landscapeVideo":@(row.landscapeVideo),@"pinned":@(row.pinned),@"music":Text(w.music),@"musicSources":NativeStrings(w.musicSources),@"musicID":Text(w.musicID),@"musicTitle":Text(w.musicTitle),@"musicAuthor":Text(w.musicAuthor),@"musicCover":Text(w.musicCover),@"musicShareURL":Text(row.musicShareURL),@"musicCollected":@(row.musicCollected),@"duration":@(w.duration),@"publishedAt":@(w.publishedAt),@"comments":@(w.comments),@"likes":@(w.likes),@"collects":@(w.collects),@"liked":@(w.liked),@"likedKnown":@(row.likedKnown),@"collected":@(w.collected),@"authorFollowStatus":@(w.followStatus),@"authorFollowStatusKnown":@(w.followStatusKnown),@"isAd":@(w.isAd),@"isLive":@(w.isLive),@"location":Text(w.location),@"locationKind":Text(w.locationKind)};
}
NSDictionary *NativePerson(const douglass::WebPerson &p){
    return @{@"uid":Text(p.uid),@"sec":Text(p.sec),@"nickname":Text(p.nickname),@"avatar":Text(p.avatar),@"signature":Text(p.signature),@"location":Text(p.location),@"handle":Text(p.handle),@"followers":@(p.followers.value),@"followersKnown":@(p.followers.known),@"works":@(p.works.value),@"worksKnown":@(p.works.known),@"following":@(p.following),@"likes":@(p.likes),@"followStatus":@(p.followStatus),@"followStatusKnown":@(p.followStatusKnown),@"blocked":@(p.blocked),@"isMe":@(p.isMe)};
}
NSDictionary *NativePeoplePage(NSDictionary *page){
    CFTimeInterval started=CACurrentMediaTime();FoundationWebReader reader;
    const auto people=douglass::readWebPeople({&reader,(__bridge const void *)page[@"peopleRows"]},String(page[@"viewerUID"]));
    NSMutableArray *items=[NSMutableArray arrayWithCapacity:people.size()];for(const auto &person:people)[items addObject:NativePerson(person)];
    NSMutableDictionary *result=[page mutableCopy];[result removeObjectForKey:@"peopleRows"];[result removeObjectForKey:@"viewerUID"];result[@"items"]=items;
    NSDictionary *paging=[page[@"peopleCursor"]isKindOfClass:NSDictionary.class]?page[@"peopleCursor"]:nil;
    if(paging){auto cursor=douglass::webSearchCursor(String(paging[@"current"]),{&reader,(__bridge const void *)paging[@"proposed"]},Number(paging[@"rawRows"]),items.count,[page[@"more"]boolValue]);result[@"cursor"]=Text(cursor.next);result[@"more"]=@(cursor.more);[result removeObjectForKey:@"peopleCursor"];}
    DGDiagnostic(@"bridge.native_people",[NSString stringWithFormat:@"rows=%lu ms=%.2f",(unsigned long)items.count,(CACurrentMediaTime()-started)*1000]);return result;
}
NSDictionary *NativeDanmakuPage(NSDictionary *page){
    CFTimeInterval started=CACurrentMediaTime();FoundationWebReader reader;auto &catalog=SharedEmojiCatalog();
    catalog.update({&reader,(__bridge const void *)page[@"danmakuEmojis"]});EmojiCatalogKnown.store(catalog.ready(),std::memory_order_relaxed);
    const auto rows=catalog.read({&reader,(__bridge const void *)page[@"danmakuRows"]});
    NSMutableArray *items=[NSMutableArray arrayWithCapacity:rows.size()];
    for(const auto &row:rows){NSMutableArray *emoticons=[NSMutableArray arrayWithCapacity:row.emoticons.size()];for(const auto &[name,url]:row.emoticons)[emoticons addObject:@{@"name":Text(name),@"url":Text(url)}];[items addObject:@{@"id":Text(row.id),@"text":Text(row.text),@"offset":@(row.offset),@"emoticons":emoticons}];}
    NSMutableDictionary *result=[page mutableCopy];[result removeObjectForKey:@"danmakuRows"];[result removeObjectForKey:@"danmakuEmojis"];result[@"items"]=items;
    DGDiagnostic(@"bridge.native_danmaku",[NSString stringWithFormat:@"rows=%lu emoji_ready=%d ms=%.2f",(unsigned long)items.count,catalog.ready(),(CACurrentMediaTime()-started)*1000]);return result;
}
NSDictionary *NativeCommentPage(NSDictionary *page){
    CFTimeInterval started=CACurrentMediaTime();FoundationWebReader reader;auto &catalog=SharedEmojiCatalog();catalog.update({&reader,(__bridge const void *)page[@"commentEmojis"]});EmojiCatalogKnown.store(catalog.ready(),std::memory_order_relaxed);
    std::vector<douglass::WebCommentPage> pages;
    if([page[@"commentPages"]isKindOfClass:NSArray.class])for(id raw in Array(page[@"commentPages"]))pages.push_back(douglass::readWebComments({&reader,(__bridge const void *)raw},catalog,Number(page[@"expectedCount"])));
    else if(!page[@"commentBatches"])pages.push_back(douglass::readWebComments({&reader,(__bridge const void *)page[@"commentPayload"]},catalog,Number(page[@"expectedCount"])));
    auto native=page[@"commentBatches"]?douglass::readWebCommentBatches({&reader,(__bridge const void *)page[@"commentBatches"]},catalog):douglass::mergeWebCommentPages(std::move(pages));const NSUInteger count=native.items.size();
    DGCommentPayload *payload=[DGCommentPayload new];payload->rows=std::make_shared<const std::vector<Comment>>(std::move(native.items));
    NSMutableDictionary *result=[page mutableCopy];for(NSString *key in @[@"commentBatches",@"commentPages",@"commentPayload",@"commentEmojis"])[result removeObjectForKey:key];
    const auto &m=native.media;result[@"items"]=@[];objc_setAssociatedObject(result,&DGNativeCommentKey,payload,OBJC_ASSOCIATION_RETAIN_NONATOMIC);result[@"cursor"]=Text(native.cursor);result[@"more"]=@(native.more);result[@"total"]=@(native.total);result[@"statusCode"]=@(native.status);result[@"schema"]=Text(native.schema);
    result[@"media"]=@{@"rows":@(m.rows),@"images":@(m.images),@"clipRows":@(m.clipRows),@"liveRows":@(m.liveRows),@"declared":@(m.declared),@"matched":@(m.matched),@"unmatched":@(m.unmatched),@"parseErrors":@(m.parseErrors),@"fields":Text(m.fields)};
    if(!native.error.empty()){result[@"error"]=Text(native.error);result[@"commentStage"]=Text(native.stage);result[@"rowsType"]=Text(native.rowsType);}
    DGDiagnostic(@"bridge.native_comments",[NSString stringWithFormat:@"rows=%lu images=%lu motions=%lu ms=%.2f",(unsigned long)count,(unsigned long)m.images,(unsigned long)m.matched,(CACurrentMediaTime()-started)*1000]);return result;
}
NSDictionary *NativeWorkPage(NSDictionary *page){
    CFTimeInterval started=CACurrentMediaTime();FoundationWebReader reader;
    static NSDictionary *regions;static dispatch_once_t once;dispatch_once(&once,^{NSData *data=[NSData dataWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"DouyinPublicationRegions" ofType:@"json"]];id value=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;regions=[value isKindOfClass:NSDictionary.class]?value:@{};});
    const bool preferPublishedCover=[page[@"ownWorkList"]boolValue]||[page[@"preferPublishedCover"]boolValue];
    auto native=douglass::readWebWorkCards({&reader,(__bridge const void *)page[@"workCards"]},{&reader,(__bridge const void *)regions},preferPublishedCover,page[@"searchCursor"]!=nil);
    NSMutableArray *items=[NSMutableArray arrayWithCapacity:native.works.size()];for(const auto &row:native.works)[items addObject:NativeWork(row)];
    NSMutableDictionary *result=[page mutableCopy];[result removeObjectForKey:@"workCards"];[result removeObjectForKey:@"ownWorkList"];[result removeObjectForKey:@"preferPublishedCover"];result[@"items"]=items;
    if([page[@"searchCursor"]isKindOfClass:NSDictionary.class]){
        NSDictionary *paging=page[@"searchCursor"];auto cursor=douglass::webSearchCursor(String(paging[@"current"]),{&reader,(__bridge const void *)paging[@"proposed"]},Number(paging[@"rawRows"]),items.count,[page[@"more"]boolValue]);result[@"cursor"]=Text(cursor.next);result[@"more"]=@(cursor.more);[result removeObjectForKey:@"searchCursor"];
    }
    DGDiagnostic(@"bridge.native_list",[NSString stringWithFormat:@"rows=%lu visited=%lu rejected=%lu truncated=%d ms=%.2f",(unsigned long)items.count,(unsigned long)native.visited,(unsigned long)native.rejected,native.truncated,(CACurrentMediaTime()-started)*1000]);
    return result;
}
}

void DGNormalizeWebPage(NSDictionary *page,void (^completion)(NSDictionary *)){
    if(!page[@"workCards"]&&!page[@"peopleRows"]&&!page[@"danmakuRows"]&&!page[@"commentPayload"]&&!page[@"commentPages"]&&!page[@"commentBatches"]){NSMutableDictionary *result=[page mutableCopy];if([page[@"items"]isKindOfClass:NSArray.class])result[@"items"]=DGNormalizeWebItems(page[@"items"]);completion(result);return;}
    static dispatch_queue_t queue;static dispatch_once_t once;dispatch_once(&once,^{queue=dispatch_queue_create("com.douglass.web-payload",dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_USER_INITIATED,0));});
    dispatch_async(queue,^{@autoreleasepool{NSDictionary *result=(page[@"commentPayload"]||page[@"commentPages"]||page[@"commentBatches"])?NativeCommentPage(page):page[@"danmakuRows"]?NativeDanmakuPage(page):page[@"peopleRows"]?NativePeoplePage(page):NativeWorkPage(page);dispatch_async(dispatch_get_main_queue(),^{completion(result);});}});
}
BOOL DGWebEmojiCatalogKnown(void){return EmojiCatalogKnown.load(std::memory_order_relaxed);}
NSString *DGWebScript(NSString *name){
    if(![@[@"bridge",@"search-page",@"music-page",@"messages"]containsObject:name])return @"";
    static NSMutableDictionary<NSString *,NSString *> *scripts;static dispatch_once_t once;dispatch_once(&once,^{scripts=[NSMutableDictionary dictionary];});
    @synchronized(scripts){
        NSString *script=scripts[name];if(script)return script;
        script=[NSString stringWithContentsOfFile:[NSBundle.mainBundle pathForResource:name ofType:@"js"] encoding:NSUTF8StringEncoding error:nil]?:@"";
        if([name isEqualToString:@"bridge"]){NSString *regions=[NSString stringWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"DouyinPublicationRegions" ofType:@"json"] encoding:NSUTF8StringEncoding error:nil];if(regions.length)script=[[NSString stringWithFormat:@"window.DGPublicationRegions=%@;\n",regions]stringByAppendingString:script];}
        scripts[name]=script;return script;
    }
}

NSDictionary *DGNormalizeWebPerson(NSDictionary *person){
    NSMutableDictionary *result=[person mutableCopy];
    for(NSString *key in @[@"followers",@"works"]){NSString *known=[key stringByAppendingString:@"Known"];BOOL provided=person[known]?[person[known]boolValue]:(person[key]&&person[key]!=NSNull.null);const auto count=douglass::parseCount(String(person[key]),provided);result[key]=@(count.value);result[known]=@(count.known);}
    return result;
}
NSArray *DGNormalizeWebItems(id items) {
    NSArray *rows=Array(items);
    NSMutableArray *results=[NSMutableArray arrayWithCapacity:rows.count];
    for(id raw in rows){
        if(![raw isKindOfClass:NSDictionary.class])continue;
        NSDictionary *row=raw;
        id manifest=row[@"mediaSources"];
        if(![manifest isKindOfClass:NSDictionary.class]){[results addObject:row[@"nickname"]?DGNormalizeWebPerson(row):row];continue;}
        NSDictionary *media=manifest;
        std::vector<douglass::MediaSource> variants;
        for(id value in Array(media[@"candidates"])){
            if(![value isKindOfClass:NSDictionary.class])continue;
            NSDictionary *candidate=value;
            const bool original=[candidate[@"original"]boolValue]||douglass::isOriginalPlaybackGear(String(candidate[@"gear"]));
            variants.push_back({SourceURLs(candidate[@"urls"]),FiniteNumber(candidate[@"shortSide"]),FiniteNumber(candidate[@"bitrate"]),FiniteNumber(candidate[@"fps"]),[candidate[@"avc"]boolValue],original});
        }
        const auto selected=douglass::selectPlaybackSources(SourceURLs(media[@"urls"]),variants,SourceURLs(media[@"originalURLs"]));
        if(selected.standard.primary.empty()&&!Array(row[@"images"]).count)continue;
        NSMutableDictionary *result=[row mutableCopy];
        [result removeObjectForKey:@"mediaSources"];
        result[@"play"]=Text(selected.standard.primary);result[@"alternate"]=Text(selected.standard.alternate);
        NSMutableDictionary *options=[NSMutableDictionary dictionary];
        AddVariant(options,@"quality",selected.quality);AddVariant(options,@"smooth",selected.smooth);AddVariant(options,@"qualityFPS",selected.qualityFPS);
        AddVariant(options,@"original",selected.original);
        result[@"variants"]=options;
        [results addObject:result];
    }
    DGIndexMusicWorks(results);return results;
}
