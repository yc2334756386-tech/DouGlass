#pragma once
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import <Photos/Photos.h>
#import "DGBridge.h"
#import "DGSession.h"
#import "DGHistoryStore.h"
#import "DGAppearance.h"
#include "Core.hpp"
#include "ClientPolicy.hpp"
#include "MediaSources.hpp"
#include <algorithm>
#include <cmath>
#include <utility>
#include <memory>
using douglass::Work;
using douglass::Comment;
static inline NSString *Text(const std::string &value) { return [NSString stringWithUTF8String:value.c_str()] ?: @""; }
static inline std::string String(id value) {
    if (!value || value == NSNull.null) return {};
    NSString *text = [value isKindOfClass:NSString.class] ? value : [value description];
    return text.UTF8String ?: "";
}
static inline long long Number(id value) { return [value respondsToSelector:@selector(longLongValue)] ? [value longLongValue] : 0; }
static inline NSArray *Array(id value) { return [value isKindOfClass:NSArray.class] ? value : @[]; }
NSString *DGPublicationDateText(std::int64_t timestamp);
static inline Work DGReadWorkMetadata(NSDictionary *value) {
    Work work;
    work.id=String(value[@"id"]);work.contentKey=String(value[@"contentKey"]);
    work.authorID=String(value[@"authorID"]);work.authorUID=String(value[@"authorUID"]);
    work.musicID=String(value[@"musicID"]);
    work.comments=Number(value[@"comments"]);work.likes=Number(value[@"likes"]);work.collects=Number(value[@"collects"]);
    work.publishedAt=douglass::normalizedPublicationTime(Number(value[@"publishedAt"]));work.followStatus=Number(value[@"authorFollowStatus"]);
    work.followStatusKnown=[value[@"authorFollowStatusKnown"]boolValue];
    work.liked=[value[@"liked"]boolValue];work.collected=[value[@"collected"]boolValue];
    work.isAd=[value[@"isAd"]boolValue];work.isLive=[value[@"isLive"]boolValue];
    work.duration=[value[@"duration"] respondsToSelector:@selector(doubleValue)]?[value[@"duration"]doubleValue]:0;
    return work;
}
static inline Work ReadWorkSummary(NSDictionary *value) {
    Work work=DGReadWorkMetadata(value);
    work.photoSource=DGHistoryPhotoCount(value)>0;
    work.videoSource=!String(value[@"play"]).empty();
    work.materialized=false;
    return work;
}
static NSString *const DGPlaybackQualityKey=@"douglass.playback.quality";
enum class DGPlaybackQuality : NSInteger { smart,high,original };
static inline DGPlaybackQuality DGPlaybackQualityPreference() {
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    if(![prefs objectForKey:DGPlaybackQualityKey])
        return [prefs boolForKey:@"douglass.quality"]?DGPlaybackQuality::high:DGPlaybackQuality::smart;
    const auto quality=[prefs integerForKey:DGPlaybackQualityKey];
    return static_cast<DGPlaybackQuality>(std::clamp<NSInteger>(quality,0,2));
}
static inline NSDictionary *DGWorkPlaybackVariant(NSDictionary *work,NSString *key) {
    id variants=work[@"variants"];
    id value=[variants isKindOfClass:NSDictionary.class]?variants[key]:nil;
    return [value isKindOfClass:NSDictionary.class]?value:nil;
}
static inline std::pair<std::string,std::string> DGReadPlaybackSources(NSDictionary *value) {
    const auto preference=DGPlaybackQualityPreference();
    BOOL smooth=[NSUserDefaults.standardUserDefaults boolForKey:@"douglass.highFPS"];
    NSDictionary *original=DGWorkPlaybackVariant(value,@"original");
    if(preference==DGPlaybackQuality::original){
        std::string play=String(original[@"play"]);
        if(!play.empty()){
            std::string backup=String(original[@"alternate"]);
            if(backup.empty())backup=String(DGWorkPlaybackVariant(value,@"quality")[@"play"]);
            if(backup.empty()||backup==play)backup=String(value[@"play"]);
            if(backup==play)backup=String(value[@"alternate"]);
            return {std::move(play),std::move(backup)};
        }
    }
    const bool quality=preference!=DGPlaybackQuality::smart;
    NSString *variantKey=@"";
    switch(douglass::playbackVariant(quality,smooth)){
        case douglass::PlaybackVariant::standard: break;
        case douglass::PlaybackVariant::quality: variantKey=@"quality"; break;
        case douglass::PlaybackVariant::smooth: variantKey=@"smooth"; break;
        case douglass::PlaybackVariant::qualityFPS: variantKey=@"qualityFPS"; break;
    }
    NSDictionary *selected=DGWorkPlaybackVariant(value,variantKey);
    std::string play=String(selected[@"play"]);
    if(play.empty()){
        selected=value;
        play=String(value[@"play"]);
    }
    std::string alternate=String(selected[@"alternate"]);
    return {std::move(play),std::move(alternate)};
}
static inline Work ReadWork(NSDictionary *value) {
    Work work=DGReadWorkMetadata(value);
    work.caption=String(value[@"caption"]);
    work.author=String(value[@"author"]);work.avatar=String(value[@"avatar"]);
    work.cover=String(value[@"cover"]);work.music=String(value[@"music"]);
    auto [play,alternate]=DGReadPlaybackSources(value);
    work.play=std::move(play);work.alternate=std::move(alternate);
    work.originalQualityRequested=DGPlaybackQualityPreference()==DGPlaybackQuality::original;
    std::vector<std::string> musicSources;
    for(id url in Array(value[@"musicSources"]))musicSources.emplace_back(String(url));
    work.musicSources=douglass::galleryAudioSources(work.music,musicSources);
    if(!work.musicSources.empty())work.music=work.musicSources.front();
work.musicTitle=String(value[@"musicTitle"]);work.musicAuthor=String(value[@"musicAuthor"]);
work.musicCover=String(value[@"musicCover"]);
work.location=String(value[@"location"]);work.locationKind=String(value[@"locationKind"]);
    for (id image in Array(value[@"images"])) work.images.emplace_back(String(image));
    for (id motion in Array(value[@"imageMotions"])) work.imageMotions.emplace_back(String(motion));
    return work;
}
static inline Comment ReadComment(NSDictionary *value) {
    Comment comment;
    comment.id = String(value[@"id"]); comment.text = String(value[@"text"]);
    comment.author = String(value[@"author"]); comment.avatar = String(value[@"avatar"]);
    comment.location = String(value[@"location"]); comment.authorID=String(value[@"authorID"]); comment.sticker=String(value[@"sticker"]); comment.likes = Number(value[@"likes"]);
    comment.authorUID=String(value[@"authorUID"]);
    comment.replyToID=String(value[@"replyToID"]);
    comment.replies = Number(value[@"replies"]); comment.timestamp = Number(value[@"timestamp"]);
    comment.liked=[value[@"liked"]boolValue];
    for (id image in Array(value[@"images"])) comment.images.emplace_back(String(image));
    for (id motion in Array(value[@"imageMotions"])) comment.imageMotions.emplace_back(String(motion));
    for(id dimensions in Array(value[@"imageSizes"])){
        NSArray *size=Array(dimensions);
        comment.imageSizes.emplace_back(size.count>=2?Number(size[0]):0,size.count>=2?Number(size[1]):0);
    }
    NSArray *stickerSize=Array(value[@"stickerSize"]);
    if(stickerSize.count>=2)comment.stickerSize={Number(stickerSize[0]),Number(stickerSize[1])};
    for (NSDictionary *emoji in Array(value[@"emoticons"])) comment.emoticons.emplace_back(String(emoji[@"name"]),String(emoji[@"url"]));
    return comment;
}
static inline UILabel *Label(CGFloat size, UIFontWeight weight) {
    UILabel *label = [UILabel new];
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = UIColor.labelColor;
    return label;
}
static inline UIButton *Symbol(NSString *name, id target, SEL action) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setImage:[UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:21 weight:UIImageSymbolWeightMedium]] forState:UIControlStateNormal];
    button.tintColor = UIColor.labelColor;
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}
static inline UIVisualEffectView *Glass(CGFloat radius) {
    UIVisualEffect *effect;
    if (@available(iOS 26.0, *)) {
        UIGlassEffect *glass = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
        glass.interactive = YES;
        effect = glass;
    } else effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
    UIVisualEffectView *view = [[UIVisualEffectView alloc] initWithEffect:effect];
    view.layer.cornerRadius = radius;
    view.layer.cornerCurve = kCACornerCurveContinuous;
    view.clipsToBounds = YES;
    DGStyleGlass(view,NO);
    return view;
}
static inline UIVisualEffectView *DGGlassCard(CGFloat radius) {
    UIVisualEffectView *view=[[UIVisualEffectView alloc]initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    DGStyleGlass(view,YES);
    view.layer.cornerRadius=radius;
    view.layer.cornerCurve=kCACornerCurveContinuous;
    view.clipsToBounds=YES;
    return view;
}
static inline AVURLAsset *Asset(NSString *url) {
    NSURL *address=[NSURL URLWithString:url];if(address.fileURL)return [AVURLAsset URLAssetWithURL:address options:nil];
    return [AVURLAsset URLAssetWithURL:address options:@{AVURLAssetPreferPreciseDurationAndTimingKey:@NO,@"AVURLAssetHTTPHeaderFieldsKey":@{@"User-Agent":DGUserAgent(),@"Referer":@"https://www.douyin.com/"}}];
}


@interface DGImage : UIImageView
@property(nonatomic,copy) void (^imageReady)(UIImage *image);
@property(nonatomic) NSUInteger maximumPixelSize;
@property(nonatomic) BOOL showsLoadingIndicator;
@property(nonatomic) BOOL previewLoading;
@property(nonatomic,strong) UIImage *placeholderImage;
@property(nonatomic) BOOL lowPriority;
@property(nonatomic) BOOL animatedPlayback;
@property(nonatomic) BOOL animationPaused;
@property(nonatomic,copy) NSString *motionURL;
@property(nonatomic,readonly) BOOL isGIF;
- (void)remote:(NSString *)url;
- (void)setListVisible:(BOOL)visible;
+ (void)purgeCache;
@end
@interface DGNavigationController:UINavigationController
@end
@protocol DGInPageBack <NSObject>
- (BOOL)dgHasPreviousPage;
@optional
- (void)dgDidReturnToPreviousPage;
@end
void DGConfigurePageTransition(UIViewController *controller);
double DGHoldSpeed(void);
NSAttributedString *DGRichText(NSString *plain, NSArray *emoticons, UIFont *font, UIColor *color);
void DGShowFullCaption(UIViewController *host, NSString *text);
void DGMusicPlayQueue(NSArray<NSDictionary *> *music, NSInteger index, DGBridge *bridge, NSString *cursor, BOOL more);
@interface DGLogin : UIViewController <WKNavigationDelegate,WKUIDelegate,DGInPageBack>
@property(nonatomic,readonly) BOOL completedSignIn;
@property(nonatomic,copy) void (^finished)(void);
@end
void DGToast(UIViewController *host, NSString *message);
void DGHaptic(void);
void DGSaveURL(UIViewController *host, NSString *url, BOOL video);
void DGSaveImage(UIViewController *host,UIImage *image);
void DGSaveAudioDirect(UIViewController *host,NSString *url,NSString *name);
void DGSaveAudio(UIViewController *host, NSString *url, NSString *name);
void DGConfirmCopy(UIViewController *host, NSString *text);
void DGConfirmTextCopy(UIViewController *host, NSString *text, NSString *title, NSString *success);
void DGConfirmImageSave(UIViewController *host, NSString *url);
void DGConfirmAvatarSave(UIViewController *host, NSString *url);
UIViewController *DGMakeSearchPage(NSString *keyword, BOOL users, void (^imported)(NSArray<NSDictionary *> *items));
UIViewController *DGMakeMusicWebPage(NSString *identifier, NSString *shareURL, void (^imported)(NSArray<NSDictionary *> *items));
UIViewController *DGMakeCommentWebPage(NSString *identifier, BOOL photo, void (^imported)(NSDictionary *page));
UIViewController *DGMakeOptions(DGBridge *bridge, NSDictionary *work, NSDictionary *account, dispatch_block_t login);
UIViewController *DGMakeActions(DGBridge *bridge, NSDictionary *work,void (^saveFrame)(void));
BOOL DGOptionsKeepsPlayback(UIViewController *controller);
void DGOptimisticAction(DGBridge *bridge, UIViewController *presenter, NSDictionary *snapshot, NSString *kind, BOOL add);
void DGResetInteractions(void);
void DGResetMusicPages(void);
BOOL DGContentAllowed(const Work &work);
void DGSeenScope(NSString *uid);
void DGMusicPlay(NSDictionary *music);
void DGMusicPause(void);
BOOL DGMusicToggleCurrent(NSString *identifier);
BOOL DGMusicWantsPlayback(void);
void DGConfigureVideoAudioSession(void);
void DGMusicStop(void);
void DGMusicSetOwner(UIViewController *owner);
void DGMusicStopOwned(UIViewController *owner);
AVPlayer *DGMusicPlayer(void);
BOOL DGMusicMatches(NSString *identifier);
NSString *DGCurrentMusicID(void);
void DGShowImage(UIViewController *host, NSString *url, UIImageView *source);
BOOL DGShowImageWithCompletion(UIViewController *host,NSString *url,UIImageView *source,dispatch_block_t completion);
BOOL DGFinishClosingImagePreview(UIViewController *host);
BOOL DGHasInlineImagePreview(UIViewController *presenter);
BOOL DGImagePreviewKeepsPlayback(UIViewController *controller);
void DGWorkPreviewChrome(UIViewController *presenter,BOOL previewing);
void DGWorkPreviewDepth(UIViewController *presenter,BOOL previewing);
UIView *DGWorkPreviewScene(UIViewController *presenter);
BOOL DGWorkAllowsReturnGesture(UIViewController *presenter, BOOL fromContent=NO);
void DGLoadCommentStill(DGImage *image,NSString *motion);
void DGConfirmCommentStillSave(UIViewController *host,UIImage *image);
UIViewController *DGMakeFeedController(void);
UIViewController *DGMakeWorkPlayer(NSArray<NSDictionary *> *works, NSInteger selected, DGBridge *bridge);
typedef void (^DGWorkPageCompletion)(NSArray<NSDictionary *> *works, BOOL more);
typedef void (^DGWorkPageLoader)(DGWorkPageCompletion completion);
void DGConfigureWorkContinuation(UIViewController *player, DGWorkPageLoader loader);
NSString *DGCurrentWorkID(UIViewController *player);
UIViewController *DGMakeProfile(DGBridge *bridge, NSString *sec, NSString *name, NSString *locate);
UIViewController *DGMakeSearch(DGBridge *bridge);
UIViewController *DGMakeMusic(DGBridge *bridge, NSDictionary *music);
UIViewController *DGMakeMessages(DGBridge *bridge);
UIViewController *DGMakeNotices(DGBridge *bridge);

UIViewController *DGMakeEmbeddedMessages(DGBridge *bridge,void (^navigate)(UIViewController *));
UIViewController *DGMakeNoticesGroup(DGBridge *bridge,NSInteger group);


void DGRefreshEmbeddedMessages(UIViewController *page);


void DGSetEmbeddedMessagesVisible(UIViewController *page,BOOL visible);
void DGSetEmbeddedMessagesActive(UIViewController *page,UIView *host,BOOL active);

NSArray *DGNormalizeWebItems(id items);
NSDictionary *DGNormalizeWebPerson(NSDictionary *person);
void DGNormalizeWebPage(NSDictionary *page,void (^completion)(NSDictionary *));
NSString *DGWebScript(NSString *name);
BOOL DGWebEmojiCatalogKnown(void);
std::shared_ptr<const std::vector<Comment>> DGNativeComments(NSDictionary *page);
NSUInteger DGCommentRowCount(NSDictionary *page);
void DGCopyNativeComments(NSDictionary *source,NSDictionary *destination);

UIViewController *DGMakeNoticePlayer(NSArray<NSDictionary *> *works,DGBridge *bridge,NSString *commentID,NSString *parentID);
