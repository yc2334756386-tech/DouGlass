#import "DGCommon.h"
#include "ListPolicy.hpp"
#include "SearchIndex.hpp"
#include "ClientPolicy.hpp"
#include "InteractionState.hpp"
#include "ChannelState.hpp"
#import "DGSearchAssist.h"
#import "DGMusicIndex.h"
#import "DGDiagnostics.h"
#import "DGNavigationResume.h"
#import "DGWorkDetails.h"
#import "DGAnimation.h"
#import "DGFeedCache.h"

UIViewController *DGMakeFollowing(DGBridge *, NSString *, NSString *);

static NSString *DGValue(id value) { return Text(String(value)); }
static std::string DGSearchFold(NSString *value){
    static NSLocale *locale;static dispatch_once_t once;dispatch_once(&once,^{locale=[[NSLocale alloc]initWithLocaleIdentifier:@"en_US_POSIX"];});
    return String([[value stringByFoldingWithOptions:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch|NSWidthInsensitiveSearch locale:locale]precomposedStringWithCanonicalMapping]);
}
static NSString *DGPublished(NSDictionary *record) {
    NSString *date=DGPublicationDateText(Number(record[@"publishedAt"]));
    return date.length?[@"发布于 " stringByAppendingString:date]:@"发布日期未提供";
}
static NSString *DGCount(id value) { return Text(douglass::compact(Number(value))); }
static UIColor *DGSearchInk() { return UIColor.labelColor; }
static UIColor *DGSearchAccent() { return [UIColor colorWithRed:1 green:.14 blue:.30 alpha:1]; }

@interface DGExploreWorkCell : UITableViewCell
- (void)record:(NSDictionary *)record recent:(BOOL)recent;
@end
@implementation DGExploreWorkCell {
    DGImage *_poster;
    UILabel *_caption,*_date,*_detail,*_badge,*_recent;
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if((self=[super initWithStyle:style reuseIdentifier:identifier])) {
        self.backgroundColor=UIColor.clearColor; self.selectionStyle=UITableViewCellSelectionStyleNone;
        _poster=[DGImage new];_poster.contentMode=UIViewContentModeScaleAspectFill;_poster.clipsToBounds=YES;_poster.layer.cornerRadius=14;
        _poster.backgroundColor=UIColor.secondarySystemFillColor;
        _caption=Label(15,UIFontWeightMedium);_caption.numberOfLines=3;
        _date=Label(11,UIFontWeightRegular);_date.textColor=UIColor.secondaryLabelColor;
        _detail=Label(11,UIFontWeightRegular);_detail.textColor=UIColor.secondaryLabelColor;
        _badge=Label(10,UIFontWeightSemibold);_badge.textAlignment=NSTextAlignmentCenter;_badge.textColor=UIColor.whiteColor;
        _badge.backgroundColor=[UIColor colorWithWhite:0 alpha:.46];_badge.layer.cornerRadius=6;_badge.clipsToBounds=YES;
        _recent=Label(10,UIFontWeightSemibold);_recent.text=@"刚刚看过";_recent.textColor=UIColor.systemTealColor;
        for(UIView *view in @[_poster,_caption,_date,_detail,_recent]) [self.contentView addSubview:view];
        [_poster addSubview:_badge];
    }return self;
}
- (void)layoutSubviews {
    [super layoutSubviews]; CGFloat width=self.contentView.bounds.size.width;
    _poster.frame=CGRectMake(18,12,94,128);CGFloat x=126,w=MAX(50,width-144);
    _recent.frame=CGRectMake(x,13,w,15);_caption.frame=CGRectMake(x,_recent.hidden?16:33,w,62);
    _date.frame=CGRectMake(x,104,w,16);_detail.frame=CGRectMake(x,123,w,16);_badge.frame=CGRectMake(7,7,42,20);
}
- (void)record:(NSDictionary *)record recent:(BOOL)recent {
    NSString *cover=DGValue(record[@"cover"]);if(!cover.length)cover=DGValue(Array(record[@"images"]).firstObject);
    [_poster remote:cover];NSString *caption=DGValue(record[@"caption"]);_caption.text=caption.length?caption:@"查看这条作品";
    _date.text=DGPublished(record);_detail.text=[NSString stringWithFormat:@"@%@    ♡ %@",DGValue(record[@"author"]),DGCount(record[@"likes"])];
    NSUInteger photos=DGHistoryPhotoCount(record);_badge.hidden=!photos;_badge.text=photos?[NSString stringWithFormat:@"%lu 图",(unsigned long)photos]:@"";
    _recent.hidden=!recent;self.contentView.backgroundColor=recent?[UIColor.systemTealColor colorWithAlphaComponent:.12]:UIColor.clearColor;
    [self setNeedsLayout];
}
@end

@interface DGExplorePersonCell : UITableViewCell
- (void)record:(NSDictionary *)record music:(BOOL)music;
- (void)updateMusicState;
@end
@implementation DGExplorePersonCell {
    DGImage *_image;UILabel *_name,*_subtitle,*_chevron,*_newBadge;
    NSString *_musicID,*_musicSubtitle;
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if((self=[super initWithStyle:style reuseIdentifier:identifier])) {
        self.backgroundColor=UIColor.clearColor;self.selectionStyle=UITableViewCellSelectionStyleNone;
        _image=[DGImage new];_image.contentMode=UIViewContentModeScaleAspectFill;_image.clipsToBounds=YES;_image.backgroundColor=UIColor.secondarySystemFillColor;
        _name=Label(16,UIFontWeightSemibold);_subtitle=Label(12,UIFontWeightRegular);_subtitle.textColor=UIColor.secondaryLabelColor;_subtitle.numberOfLines=2;
        _chevron=Label(20,UIFontWeightRegular);_chevron.text=@"›";_chevron.textColor=UIColor.tertiaryLabelColor;
        _newBadge=Label(10,UIFontWeightBold);_newBadge.text=@"新";_newBadge.textAlignment=NSTextAlignmentCenter;_newBadge.textColor=UIColor.whiteColor;_newBadge.backgroundColor=UIColor.systemPinkColor;_newBadge.layer.cornerRadius=5;_newBadge.clipsToBounds=YES;[self.contentView addSubview:_newBadge];
        for(UIView *view in @[_image,_name,_subtitle,_chevron])[self.contentView addSubview:view];
    }return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];CGFloat width=self.contentView.bounds.size.width;
    _image.frame=CGRectMake(20,15,56,56);_name.frame=CGRectMake(91,17,MAX(0,width-128),23);_subtitle.frame=CGRectMake(91,43,MAX(0,width-128),32);_chevron.frame=CGRectMake(width-32,25,20,30);
        _newBadge.frame=CGRectMake(width-63,19,23,19);if(!_newBadge.hidden)_name.frame=CGRectMake(91,17,MAX(0,width-160),23);
}
- (void)record:(NSDictionary *)record music:(BOOL)music {
    _newBadge.hidden=![record[@"newInBatch"]boolValue];self.accessoryType=music?UITableViewCellAccessoryDetailButton:UITableViewCellAccessoryNone;_chevron.hidden=music;_image.layer.cornerRadius=music?12:28;[_image remote:DGValue(record[music?@"cover":@"avatar"])];
    _musicID=music?DGValue(record[@"id"]):nil;
    _name.text=DGValue(record[music?@"title":@"nickname"]);_name.textColor=UIColor.labelColor;
    if(music){NSInteger seconds=Number(record[@"duration"]);_musicSubtitle=[NSString stringWithFormat:@"%@%@",DGValue(record[@"author"]),seconds>0?[NSString stringWithFormat:@" · %ld:%02ld",(long)seconds/60,(long)seconds%60]:@""];[self updateMusicState];}
    else {NSString *signature=[DGValue(record[@"signature"])stringByReplacingOccurrencesOfString:@"\n" withString:@" "];BOOL known=record[@"followersKnown"]?[record[@"followersKnown"]boolValue]:record[@"followers"]!=nil;NSString *followers=known?[NSString stringWithFormat:@"%@ 粉丝",DGCount(record[@"followers"])]:@"粉丝数暂未提供";_subtitle.text=signature.length?[followers stringByAppendingFormat:@"\n%@",signature]:followers;}
}
- (void)updateMusicState {
    if(!_musicID.length)return;
    const BOOL selected=DGMusicMatches(_musicID);
    _name.textColor=selected?UIColor.systemTealColor:UIColor.labelColor;
    _subtitle.text=selected?[_musicSubtitle stringByAppendingString:DGMusicWantsPlayback()?@" · 播放中":@" · 已暂停"]:_musicSubtitle;
}
@end

static constexpr CGFloat DGGridMetadataHeight=37;
static CGFloat DGWorkTileWidth(CGFloat width, NSUInteger columns) {
    const CGFloat margin = columns == 2 ? 4 : 8;
    return MAX(1, floor((width - 2 * margin - (columns - 1) * 4) / columns));
}
@interface DGGridTile:UIControl
@property(nonatomic) BOOL searchResult, featured;
@property(nonatomic,copy) NSString *identifier;
- (void)record:(NSDictionary *)record recent:(BOOL)recent;
- (void)refreshLiveBadge;
@end
@implementation DGGridTile {
    DGImage *_poster,*_authorAvatar;
    UILabel *_caption,*_author,*_date,*_badge,*_recent,*_newBadge,*_pinnedBadge,*_likes,*_followedBadge;
    UILabel *_liveBadge;
    UIImageView *_playBadge;
    BOOL _recordHasLivePhoto;
}
- (instancetype)initWithFrame:(CGRect)frame{if((self=[super initWithFrame:frame])){_poster=[DGImage new];_poster.maximumPixelSize=480;_poster.lowPriority=YES;_poster.contentMode=UIViewContentModeScaleAspectFill;_poster.clipsToBounds=YES;_poster.layer.cornerRadius=8;_poster.backgroundColor=UIColor.secondarySystemFillColor;[self addSubview:_poster];_caption=Label(11,UIFontWeightMedium);_caption.numberOfLines=2;_caption.textColor=UIColor.whiteColor;_caption.backgroundColor=[UIColor colorWithWhite:0 alpha:.32];_caption.layer.cornerRadius=4;_caption.clipsToBounds=YES;_caption.layer.shadowColor=UIColor.blackColor.CGColor;_caption.layer.shadowOpacity=.75;_caption.layer.shadowRadius=2;_caption.layer.shadowOffset=CGSizeMake(0,1);[_poster addSubview:_caption];_likes=Label(11,UIFontWeightSemibold);_likes.textColor=UIColor.whiteColor;_likes.backgroundColor=UIColor.clearColor;_likes.layer.shadowColor=UIColor.blackColor.CGColor;_likes.layer.shadowOpacity=.8;_likes.layer.shadowRadius=2;_likes.layer.shadowOffset=CGSizeMake(0,1);_likes.layer.cornerRadius=4;_likes.clipsToBounds=NO;[_poster addSubview:_likes];_author=Label(11,UIFontWeightSemibold);_author.lineBreakMode=NSLineBreakByTruncatingTail;[self addSubview:_author];
    _authorAvatar=[DGImage new];
    _authorAvatar.maximumPixelSize=64;
    _authorAvatar.lowPriority=YES;
    _authorAvatar.contentMode=UIViewContentModeScaleAspectFill;
    _authorAvatar.clipsToBounds=YES;
    _authorAvatar.layer.cornerRadius=8;
    _authorAvatar.userInteractionEnabled=NO;
    _authorAvatar.tintColor=UIColor.secondaryLabelColor;
    _authorAvatar.placeholderImage=[UIImage systemImageNamed:@"person.crop.circle.fill"];
    [self addSubview:_authorAvatar];
    _date=Label(10,UIFontWeightRegular);_date.textColor=UIColor.secondaryLabelColor;[self addSubview:_date];_badge=Label(10,UIFontWeightSemibold);_badge.textAlignment=NSTextAlignmentCenter;_badge.textColor=UIColor.whiteColor;_badge.backgroundColor=[UIColor colorWithWhite:0 alpha:.4];_badge.layer.cornerRadius=5;_badge.clipsToBounds=YES;[_poster addSubview:_badge];_recent=Label(10,UIFontWeightSemibold);_recent.text=@"刚刚看过";_recent.backgroundColor=[UIColor colorWithRed:.08 green:.36 blue:.38 alpha:.94];_recent.textColor=UIColor.whiteColor;[_poster addSubview:_recent];_newBadge=Label(11,UIFontWeightBold);_newBadge.text=@"新";_newBadge.textAlignment=NSTextAlignmentCenter;_newBadge.textColor=UIColor.whiteColor;_newBadge.backgroundColor=UIColor.systemPinkColor;_newBadge.layer.cornerRadius=5;_newBadge.clipsToBounds=YES;[_poster addSubview:_newBadge];_pinnedBadge=Label(10,UIFontWeightSemibold);_pinnedBadge.text=@"置顶";_pinnedBadge.textAlignment=NSTextAlignmentCenter;_pinnedBadge.textColor=UIColor.whiteColor;_pinnedBadge.backgroundColor=UIColor.systemPinkColor;_pinnedBadge.layer.cornerRadius=4;_pinnedBadge.clipsToBounds=YES;[_poster addSubview:_pinnedBadge];}return self;}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w=self.bounds.size.width,h=self.bounds.size.height;
    _poster.frame=CGRectMake(0,0,w,MAX(0,h-(self.featured?0:DGGridMetadataHeight)));
    CGFloat posterHeight=_poster.bounds.size.height;
    BOOL caption=[_caption.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length>0;
    _caption.hidden=!caption;
    CGFloat captionHeight=caption?MIN(34,MAX(18,ceil([_caption sizeThatFits:CGSizeMake(MAX(1,w-8),34)].height))):0;
    _caption.frame=CGRectMake(4,posterHeight-captionHeight-5,w-8,captionHeight);
    _likes.frame=CGRectMake(4,MAX(2,caption?CGRectGetMinY(_caption.frame)-24:posterHeight-25),MIN(w-8,100),19);
    _authorAvatar.frame=CGRectMake(1,posterHeight+2,16,16);
    _author.frame=CGRectMake(21,posterHeight+3,MAX(0,w-22),15);
    _date.frame=CGRectMake(1,h-19,MAX(0,w-2),16);
    _badge.frame=CGRectMake(_newBadge.hidden?w-39:w-69,5,34,18);
    _pinnedBadge.frame=CGRectMake(4,5,34,19);
    _newBadge.frame=CGRectMake(w-29,5,24,20);
    CGFloat nextBadgeY=_pinnedBadge.hidden?5:27;
    _recent.frame=CGRectMake(4,nextBadgeY,58,19);
    if(!_recent.hidden)nextBadgeY+=22;
    CGFloat rightBadges=(_newBadge.hidden?0:30)+(_badge.hidden?0:39);
    if(nextBadgeY==5&&w-rightBadges<52)nextBadgeY+=22;
    _followedBadge.frame=CGRectMake(4,nextBadgeY,44,19);
    if(!_followedBadge.hidden&&_followedBadge)nextBadgeY+=22;
    _liveBadge.frame=CGRectMake(4,nextBadgeY,45,19);
    _playBadge.frame=CGRectMake(w-28,8,20,20);
    if(self.featured){
        _caption.frame=CGRectMake(8,posterHeight-captionHeight-35,MAX(0,w-16),captionHeight);
        _likes.frame=CGRectMake(8,posterHeight-28,MAX(0,w-16),20);
    }
}
- (void)refreshLiveBadge {
    const BOOL show=_recordHasLivePhoto||DGKnownGalleryMotion(self.identifier);
    if(show&&!_liveBadge){
        _liveBadge=Label(10,UIFontWeightSemibold);
        _liveBadge.accessibilityLabel=@"实况照片";
        _liveBadge.textAlignment=NSTextAlignmentCenter;
        _liveBadge.textColor=UIColor.whiteColor;
        _liveBadge.backgroundColor=[UIColor colorWithWhite:0 alpha:.58];
        _liveBadge.layer.cornerRadius=5;
        _liveBadge.clipsToBounds=YES;
        UIImage *icon=[UIImage systemImageNamed:@"livephoto"
            withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10 weight:UIImageSymbolWeightSemibold]];
        if(icon){
            NSTextAttachment *attachment=[NSTextAttachment new];
            attachment.image=[icon imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
            NSMutableAttributedString *title=[[NSAttributedString attributedStringWithAttachment:attachment] mutableCopy];
            [title appendAttributedString:[[NSAttributedString alloc]initWithString:@" 实况"]];
            _liveBadge.attributedText=title;
        }else _liveBadge.text=@"实况";
        [_poster addSubview:_liveBadge];
        [self setNeedsLayout];
    }
    _liveBadge.hidden=!show;
}
- (void)record:(NSDictionary *)record recent:(BOOL)recent {
    self.identifier=DGValue(record[@"id"]);
    NSUInteger imageCount=DGHistoryPhotoCount(record);
    if((self.searchResult||self.featured)&&!_playBadge){
        _playBadge=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"play.fill"]];
        _playBadge.tintColor=UIColor.whiteColor;
        _playBadge.contentMode=UIViewContentModeCenter;
        _playBadge.backgroundColor=[UIColor colorWithWhite:0 alpha:.34];
        _playBadge.layer.cornerRadius=10;
        _playBadge.clipsToBounds=YES;
        [_poster addSubview:_playBadge];
    }
    _playBadge.hidden=imageCount>0||[record[@"newInBatch"] boolValue];
    if(self.featured){
        _author.hidden=YES;_authorAvatar.hidden=YES;_date.hidden=YES;
        _caption.font=[UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        _likes.font=[UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        _poster.backgroundColor=UIColor.blackColor;
        _poster.contentMode=[record[@"landscapeVideo"] boolValue]?UIViewContentModeScaleAspectFit:UIViewContentModeScaleAspectFill;
    }
    _pinnedBadge.hidden=![record[@"pinned"]boolValue];
    _newBadge.hidden=![record[@"newInBatch"]boolValue];
    NSString *cover=DGValue(record[@"cover"]);
    [_poster remote:cover.length?cover:DGValue(Array(record[@"images"]).firstObject)];
    _caption.text=DGValue(record[@"caption"]);
    NSString *author=DGValue(record[@"author"]);
    _author.text=author.length?author:@"作者未知";
    if(!self.featured)[_authorAvatar remote:DGValue(record[@"avatar"])];
    const BOOL liked=[record[@"liked"] respondsToSelector:@selector(boolValue)]&&[record[@"liked"] boolValue];
    const BOOL followed=douglass::isFollowing(Number(record[@"authorFollowStatus"]));
    NSString *count=DGCount(record[@"likes"]);
    NSMutableAttributedString *likes=[[NSMutableAttributedString alloc] initWithString:liked?@" ♥︎ ":@" ♡ "];
    [likes addAttribute:NSForegroundColorAttributeName value:liked?UIColor.systemRedColor:UIColor.whiteColor range:NSMakeRange(0,likes.length)];
    [likes appendAttributedString:[[NSAttributedString alloc] initWithString:count attributes:@{NSForegroundColorAttributeName:UIColor.whiteColor}]];
    _likes.attributedText=likes;
    _likes.accessibilityLabel=[NSString stringWithFormat:@"%@，点赞数 %@",liked?@"已点赞":@"未点赞",count];
    NSString *date=DGPublicationDateText(Number(record[@"publishedAt"]));
    _date.text=date.length?date:@"日期未知";
    _badge.hidden=!imageCount;
    _badge.text=[NSString stringWithFormat:@"%lu图",(unsigned long)imageCount];
    _recent.hidden=!recent;
    if(followed&&!_followedBadge){
        _followedBadge=Label(10,UIFontWeightSemibold);
        _followedBadge.text=@"已关注";
        _followedBadge.textAlignment=NSTextAlignmentCenter;
        _followedBadge.textColor=UIColor.whiteColor;
        _followedBadge.backgroundColor=[UIColor colorWithWhite:0 alpha:.56];
        _followedBadge.layer.cornerRadius=5;
        _followedBadge.clipsToBounds=YES;
        [_poster addSubview:_followedBadge];
    }
    _followedBadge.hidden=!followed;
    _recordHasLivePhoto=DGWorkDeclaresGalleryMotion(record)||DGWorkHasGalleryMotion(record);
    [self refreshLiveBadge];
    _poster.layer.borderWidth=recent?2:0;
    _poster.layer.borderColor=[UIColor colorWithRed:.4 green:.9 blue:.85 alpha:1].CGColor;
    [self setNeedsLayout];
}
@end
@interface DGExploreGridRow:UITableViewCell
@property(nonatomic,copy) void (^selectWork)(NSInteger index);
- (void)records:(NSArray *)records base:(NSInteger)base recent:(NSString *)recent;
- (UIView *)sourceForWork:(NSInteger)index;
- (void)refreshLiveBadges;
@end
@implementation DGExploreGridRow{NSArray<DGGridTile *> *_tiles;}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if((self=[super initWithStyle:style reuseIdentifier:identifier])){
        self.backgroundColor=UIColor.clearColor;
        self.selectionStyle=UITableViewCellSelectionStyleNone;
        const BOOL search=[identifier isEqualToString:@"searchWork"];
        NSMutableArray *tiles=[NSMutableArray array];
        for(NSUInteger index=0;index<(search?2:3);++index){
            DGGridTile *tile=[[DGGridTile alloc]initWithFrame:CGRectZero];
            tile.searchResult=search;
            [tile addTarget:self action:@selector(select:) forControlEvents:UIControlEventTouchUpInside];
            [self.contentView addSubview:tile];
            [tiles addObject:tile];
        }
        _tiles=tiles.copy;
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    const CGFloat width=DGWorkTileWidth(self.contentView.bounds.size.width,_tiles.count);
    const CGFloat margin=_tiles.count==2?4:8;
    for(NSUInteger index=0;index<_tiles.count;++index)
        _tiles[index].frame=CGRectMake(margin+index*(width+4),4,width,self.contentView.bounds.size.height-7);
}
- (void)records:(NSArray *)records base:(NSInteger)base recent:(NSString *)recent {
    for(NSUInteger index=0;index<_tiles.count;++index){
        DGGridTile *tile=_tiles[index];
        tile.hidden=index>=records.count;
        if(tile.hidden)continue;
        tile.tag=base+index;
        NSDictionary *record=records[index];
        [tile record:record recent:recent.length&&[DGValue(record[@"id"]) isEqualToString:recent]];
    }
}
- (UIView *)sourceForWork:(NSInteger)index{for(DGGridTile *tile in _tiles)if(!tile.hidden&&tile.tag==index)return tile;return nil;}
- (void)refreshLiveBadges{for(DGGridTile *tile in _tiles)if(!tile.hidden)[tile refreshLiveBadge];}
- (void)select:(DGGridTile *)tile{if(self.selectWork)self.selectWork(tile.tag);}
- (void)prepareForReuse{[super prepareForReuse];self.selectWork=nil;}
@end


typedef NS_ENUM(NSInteger,DGSearchTab){DGSearchAll,DGSearchPeople,DGSearchVideos,DGSearchPhotos};
typedef NS_ENUM(NSInteger,DGSearchSort){DGSearchRelevance,DGSearchLatest,DGSearchMostLiked};
static UIButton *DGSearchButton(NSString *title, CGFloat size, UIFontWeight weight) {
    UIButton *button=[UIButton buttonWithType:UIButtonTypeCustom];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:DGSearchInk() forState:UIControlStateNormal];
    button.titleLabel.font=[UIFont systemFontOfSize:size weight:weight];
    return button;
}
static UIButton *DGSearchIcon(NSString *symbol, NSString *label) {
    UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];
    [button setImage:[UIImage systemImageNamed:symbol withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightMedium]] forState:UIControlStateNormal];
    button.tintColor=DGSearchInk();
    button.accessibilityLabel=label;
    return button;
}
@interface DGRelatedSearchScrollView : UIScrollView
@end
@implementation DGRelatedSearchScrollView
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if(gestureRecognizer==self.panGestureRecognizer){
        const CGPoint velocity=[self.panGestureRecognizer velocityInView:self];
        if(fabs(velocity.y)>fabs(velocity.x))return NO;
    }
    return [super gestureRecognizerShouldBegin:gestureRecognizer];
}
- (BOOL)touchesShouldCancelInContentView:(UIView *)view {
    return [view isKindOfClass:UIButton.class]||[super touchesShouldCancelInContentView:view];
}
@end

@interface DGSearchHeader : UIView
@property(nonatomic,strong,readonly) UITextField *field;
@property(nonatomic,strong,readonly) UIButton *back, *submit, *sort, *compactSearch;
@property(nonatomic,strong,readonly) UIView *filters;
@property(nonatomic,copy) void (^pickTab)(DGSearchTab);
@property(nonatomic,copy) void (^pickSuggestion)(NSString *);
@property(nonatomic) DGSearchTab tab;
@property(nonatomic) BOOL results;
@property(nonatomic) UIEdgeInsets chromeInsets;
- (void)setSuggestions:(NSArray<NSString *> *)words;
- (void)setCollapse:(CGFloat)progress spring:(BOOL)spring;
- (void)trackCollapse:(CGFloat)progress;
- (void)layoutFilters;
- (void)layoutSearchBar;
@end
@implementation DGSearchHeader {
    UIVisualEffectView *_bar;
    UIView *_divider,*_underline;
    NSArray<UIButton *> *_tabs;
    UIScrollView *_suggestions;
    NSArray<UIButton *> *_chips;
    UIVisualEffectView *_legacyBackdrop;
    CGFloat _suggestionsWidth;
    CGFloat _collapse;
    BOOL _compactEndpoint;
    UIViewPropertyAnimator *_spring;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if((self=[super initWithFrame:frame])){
        if(@available(iOS 26.0,*)){}
        else {
            _legacyBackdrop=[[UIVisualEffectView alloc]initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
            _legacyBackdrop.userInteractionEnabled=NO;
            DGStyleSurface(_legacyBackdrop.contentView,NO,.76);
            [self addSubview:_legacyBackdrop];
        }
        _back=DGSearchIcon(@"chevron.left",@"返回");
        [self addSubview:_back];
        _bar=Glass(22);
        [self addSubview:_bar];
        _field=[UITextField new];
        _field.clearButtonMode=UITextFieldViewModeAlways;
        _field.backgroundColor=UIColor.clearColor;
        _field.borderStyle=UITextBorderStyleNone;
        _field.font=[UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        _field.textColor=DGSearchInk();
        _field.placeholder=@"搜索视频与图文";
        _field.returnKeyType=UIReturnKeySearch;
        _field.accessibilityLabel=@"搜索关键词";
        [_bar.contentView addSubview:_field];
        _submit=DGSearchButton(@"搜索",16,UIFontWeightBold);
        [_bar.contentView addSubview:_submit];
        _divider=[UIView new];
        _divider.backgroundColor=[DGSearchInk() colorWithAlphaComponent:.14];
        [_bar.contentView addSubview:_divider];
        _compactSearch=DGSearchIcon(@"magnifyingglass",@"展开搜索");
        _compactSearch.alpha=0;
        _compactSearch.userInteractionEnabled=NO;
        _compactSearch.isAccessibilityElement=NO;
        _compactSearch.accessibilityHint=@"编辑当前搜索词";
        [_bar.contentView addSubview:_compactSearch];
        _filters=[UIView new];
        NSMutableArray *tabs=[NSMutableArray array];
        for(NSString *title in @[@"综合",@"用户",@"视频",@"图文"]){
            UIButton *button=DGSearchButton(title,16,UIFontWeightSemibold);
            button.tag=tabs.count;
            [button addTarget:self action:@selector(tabPressed:) forControlEvents:UIControlEventTouchUpInside];
            [_filters addSubview:button];
            [tabs addObject:button];
        }
        _tabs=tabs.copy;
        _underline=[UIView new];
        _underline.backgroundColor=DGSearchInk();
        _underline.layer.cornerRadius=1.5;
        [_filters addSubview:_underline];
        _sort=DGSearchIcon(@"line.3.horizontal.decrease",@"作品排序");
        _sort.showsMenuAsPrimaryAction=YES;
        [_filters addSubview:_sort];
        _suggestions=[DGRelatedSearchScrollView new];
        _suggestions.showsHorizontalScrollIndicator=NO;
        _suggestions.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentNever;
        _suggestions.directionalLockEnabled=YES;
        _suggestions.canCancelContentTouches=YES;
        _suggestions.delaysContentTouches=YES;
        _suggestions.scrollsToTop=NO;
        [_filters addSubview:_suggestions];
        [self setSuggestions:@[]];
        self.tab=DGSearchAll;
        self.results=NO;
    }
    return self;
}
- (void)setResults:(BOOL)results {
    _results=results;
    for(UIView *view in _tabs)view.hidden=!results;
    _underline.hidden=!results;
    _suggestions.hidden=!results;
    _sort.hidden=!results;
    _back.accessibilityLabel=results?@"返回搜索":@"关闭搜索";
}
- (void)setTab:(DGSearchTab)tab {
    _tab=tab;
    for(UIButton *button in _tabs){
        button.selected=button.tag==tab;
        button.titleLabel.font=[UIFont systemFontOfSize:16 weight:button.selected?UIFontWeightBold:UIFontWeightSemibold];
        [button setTitleColor:[DGSearchInk() colorWithAlphaComponent:.77] forState:UIControlStateNormal];
        [button setTitleColor:DGSearchInk() forState:UIControlStateSelected];
        button.accessibilityTraits=UIAccessibilityTraitButton|(button.selected?UIAccessibilityTraitSelected:0);
    }
    [self layoutFilters];
}
- (void)setSuggestions:(NSArray<NSString *> *)words {
    const CGFloat height=44;
    for(UIView *view in _chips)[view removeFromSuperview];
    NSMutableArray *chips=[NSMutableArray array];
    CGFloat x=16;
    for(NSString *word in [@[@"全部"] arrayByAddingObjectsFromArray:words]){
        UIButton *chip=DGSearchButton(word,14,UIFontWeightSemibold);
        chip.tag=chips.count;
        const CGFloat width=MIN(220,ceil([chip.titleLabel sizeThatFits:CGSizeMake(220,height)].width)+20);
        chip.frame=CGRectMake(x,0,width,height);
        x+=width+8;
        UIView *background=[[UIView alloc]initWithFrame:CGRectMake(0,6,width,32)];
        background.backgroundColor=[DGSearchInk() colorWithAlphaComponent:.07];
        background.layer.cornerRadius=7;
        background.userInteractionEnabled=NO;
        [chip insertSubview:background atIndex:0];
        if(chip.tag) [chip setTitleColor:[DGSearchInk() colorWithAlphaComponent:.60] forState:UIControlStateNormal];
        chip.titleLabel.lineBreakMode=NSLineBreakByTruncatingTail;
        [chip addTarget:self action:@selector(suggestionPressed:) forControlEvents:UIControlEventTouchUpInside];
        [_suggestions addSubview:chip];
        [chips addObject:chip];
    }
    _chips=chips.copy;
    _suggestionsWidth=x+8;
    _suggestions.contentSize=CGSizeMake(_suggestionsWidth,height);
    _suggestions.contentOffset=CGPointZero;
    [self layoutFilters];
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit=[super hitTest:point withEvent:event];
    return hit==self?nil:hit;
}
- (void)setCollapse:(CGFloat)progress spring:(BOOL)spring {
    const BOOL reduceMotion=UIAccessibilityIsReduceMotionEnabled();
    if(reduceMotion)progress=progress>=.5?1:0;
    if(progress==0||progress==1)_compactEndpoint=progress==1;
    if(_collapse==progress){
        if(!spring&&_spring.state==UIViewAnimatingStateActive){
            [_spring stopAnimation:YES];
            _spring=nil;
            [UIView performWithoutAnimation:^{[self layoutSearchBar];}];
        }
        return;
    }
    if(_spring.state==UIViewAnimatingStateActive)[_spring stopAnimation:YES];
    _spring=nil;
    _collapse=progress;
    const BOOL compact=progress>=.68;
    if(_compactSearch.userInteractionEnabled!=compact){
        _field.userInteractionEnabled=_submit.userInteractionEnabled=!compact;
        _field.isAccessibilityElement=_submit.isAccessibilityElement=!compact;
        _compactSearch.userInteractionEnabled=_compactSearch.isAccessibilityElement=compact;
    }
    if(spring&&self.window&&!reduceMotion){
        __weak DGSearchHeader *weak=self;
        _spring=[[UIViewPropertyAnimator alloc]initWithDuration:.76 dampingRatio:.73 animations:^{[weak layoutSearchBar];}];
        _spring.userInteractionEnabled=YES;
        [_spring startAnimation];
    }else [UIView performWithoutAnimation:^{[self layoutSearchBar];}];
}
- (void)trackCollapse:(CGFloat)progress {
    if(progress<=0||progress>=1){[self setCollapse:progress spring:YES];return;}
    // Reserve only the last part of the current movement for the spring.
    constexpr CGFloat springTravel=.11;
    const CGFloat position=_compactEndpoint
        ? progress+springTravel*(1-progress)*(1-progress)
        : progress-springTravel*progress*progress;
    [self setCollapse:position spring:NO];
}
- (void)layoutSearchBar {
    const UIEdgeInsets safe=self.chromeInsets;
    const CGFloat top=safe.top, left=safe.left;
    const CGFloat width=MAX(1,CGRectGetWidth(self.bounds)-left-safe.right);
    _legacyBackdrop.frame=self.bounds;
    _back.frame=CGRectMake(left,top,44,44);
    const CGFloat fieldWidth=MAX(44,width-64);
    const CGFloat barWidth=fieldWidth+(44-fieldWidth)*_collapse;
    _bar.frame=CGRectMake(left+width-16-barWidth,top,barWidth,44);
    _field.frame=CGRectMake(12,0,MAX(1,barWidth-74),44);
    _submit.frame=CGRectMake(barWidth-56,0,56,44);
    _divider.frame=CGRectMake(barWidth-57,14,1,16);
    _compactSearch.frame=CGRectMake(barWidth-44,0,44,44);
    _field.alpha=_submit.alpha=_divider.alpha=1-std::clamp(_collapse/.68,0.,1.);
    _compactSearch.alpha=std::clamp((_collapse-.37)/.63,0.,1.);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    [self layoutSearchBar];
}
- (void)layoutFilters {
    const CGFloat width=CGRectGetWidth(_filters.bounds);
    const CGFloat tabWidth=MAX(1,width-47)/_tabs.count;
    for(UIButton *button in _tabs)button.frame=CGRectMake(5+button.tag*tabWidth,1,tabWidth,38);
    _underline.frame=CGRectMake(CGRectGetMidX(_tabs[self.tab].frame)-5,37,10,3);
    _sort.frame=CGRectMake(width-44,0,44,44);
    _suggestions.frame=CGRectMake(0,43,width,44);
    _suggestions.scrollEnabled=_suggestionsWidth>width;
}
- (void)tabPressed:(UIButton *)sender { if(self.pickTab)self.pickTab((DGSearchTab)sender.tag); }
- (void)suggestionPressed:(UIButton *)sender { if(self.pickSuggestion)self.pickSuggestion(sender.tag?sender.currentTitle:nil); }
@end

@interface DGSearchCreatorCard : UIView
@property(nonatomic,strong,readonly) UIButton *profile,*follow;
@property(nonatomic,copy) void (^pickWork)(NSUInteger);
@property(nonatomic) BOOL followBusy;
- (void)showPerson:(NSDictionary *)person;
- (void)showWorks:(NSArray<NSDictionary *> *)works;
- (CGFloat)heightForWidth:(CGFloat)width;
@end
@implementation DGSearchCreatorCard {
    UIView *_card;
    UILabel *_heading,*_name,*_followers,*_handle;
    DGImage *_avatar;
    UIScrollView *_carousel;
    NSMutableArray<DGGridTile *> *_previews;
    NSString *_avatarURL;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if((self=[super initWithFrame:frame])){
        _card=[UIView new];
        DGStyleSurface(_card,YES,1);
        _card.layer.cornerRadius=5;
        _card.clipsToBounds=YES;
        [self addSubview:_card];
        _heading=Label(16,UIFontWeightBold);
        _heading.text=@"用户";
        _name=Label(16,UIFontWeightBold);
        _followers=Label(12,UIFontWeightMedium);
        _handle=Label(12,UIFontWeightMedium);
        _heading.textColor=_name.textColor=DGSearchInk();
        _followers.textColor=_handle.textColor=[DGSearchInk() colorWithAlphaComponent:.58];
        _avatar=[DGImage new];
        _avatar.maximumPixelSize=256;
        _avatar.contentMode=UIViewContentModeScaleAspectFill;
        _avatar.backgroundColor=UIColor.secondarySystemFillColor;
        _avatar.layer.cornerRadius=32;
        _avatar.clipsToBounds=YES;
        for(UIView *view in @[_heading,_avatar,_name,_followers,_handle])[_card addSubview:view];
        _profile=[UIButton buttonWithType:UIButtonTypeCustom];
        [_card addSubview:_profile];
        _follow=DGSearchButton(@"关注",13,UIFontWeightBold);
        _follow.layer.cornerRadius=7;
        [_card addSubview:_follow];
        _carousel=[UIScrollView new];
        _carousel.scrollsToTop=NO;
        _carousel.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentNever;
        _carousel.showsHorizontalScrollIndicator=NO;
        [_card addSubview:_carousel];
        _previews=[NSMutableArray array];
    }
    return self;
}
- (void)setFollowBusy:(BOOL)followBusy {
    _followBusy=followBusy;
    _follow.enabled=!followBusy;
}
- (void)showPerson:(NSDictionary *)person {
    _name.text=DGValue(person[@"nickname"]);
    _profile.accessibilityLabel=[NSString stringWithFormat:@"查看%@的主页",_name.text];
    NSString *avatar=DGValue(person[@"avatar"]);
    if(![avatar isEqualToString:_avatarURL]){
        _avatarURL=avatar;
        [_avatar remote:avatar];
    }
    _followers.text=[person[@"followersKnown"] boolValue]?[NSString stringWithFormat:@"粉丝  %@",DGCount(person[@"followers"])]:@"";
    NSString *handle=DGValue(person[@"handle"]);
    _handle.text=handle.length?[NSString stringWithFormat:@"抖音号  %@",handle]:@"";
    const BOOL following=douglass::isFollowing(Number(person[@"followStatus"]));
    const BOOL canFollow=[person[@"followStatusKnown"] boolValue]&&DGValue(person[@"uid"]).length&&
        ![person[@"isMe"] boolValue]&&![person[@"blocked"] boolValue];
    [_follow setTitle:canFollow?(following?@"已关注":@"关注"):@"主页" forState:UIControlStateNormal];
    [_follow setTitleColor:canFollow&&!following?UIColor.whiteColor:DGSearchInk() forState:UIControlStateNormal];
    _follow.backgroundColor=canFollow&&!following?DGSearchAccent():[DGSearchInk() colorWithAlphaComponent:.07];
    [self setNeedsLayout];
}
- (void)showWorks:(NSArray<NSDictionary *> *)works {
    if(!works.count)_carousel.contentOffset=CGPointZero;
    while(_previews.count>works.count){
        [_previews.lastObject removeFromSuperview];
        [_previews removeLastObject];
    }
    for(NSUInteger index=0;index<works.count;++index){
        DGGridTile *tile=index<_previews.count?_previews[index]:nil;
        if(!tile){
            tile=[[DGGridTile alloc]initWithFrame:CGRectZero];
            tile.featured=YES;
            tile.tag=index;
            [tile addTarget:self action:@selector(workPressed:) forControlEvents:UIControlEventTouchUpInside];
            [_carousel addSubview:tile];
            [_previews addObject:tile];
        }
        [tile record:works[index] recent:NO];
    }
    _carousel.hidden=!works.count;
    [self setNeedsLayout];
}
- (void)workPressed:(UIControl *)sender { if(self.pickWork)self.pickWork(sender.tag); }
- (CGFloat)tileWidth:(CGFloat)width { return MIN(280,floor(width*.523)); }
- (CGFloat)heightForWidth:(CGFloat)width { return _previews.count?157+[self tileWidth:width]*1.6:136; }
- (void)layoutSubviews {
    [super layoutSubviews];
    const CGFloat width=self.bounds.size.width;
    _card.frame=CGRectMake(4,2,MAX(1,width-8),MAX(0,self.bounds.size.height-8));
    const CGFloat cardWidth=_card.bounds.size.width;
    _heading.frame=CGRectMake(16,14,200,25);
    _avatar.frame=CGRectMake(16,53,64,64);
    _follow.frame=CGRectMake(cardWidth-96,71,80,28);
    _profile.frame=CGRectMake(16,47,MAX(0,CGRectGetMinX(_follow.frame)-22),76);
    const CGFloat labelWidth=MAX(0,CGRectGetMinX(_follow.frame)-100);
    _name.frame=CGRectMake(92,54,labelWidth,23);
    _followers.frame=CGRectMake(92,81,labelWidth,18);
    _handle.frame=CGRectMake(92,_followers.text.length?99:81,labelWidth,18);
    const CGFloat tileWidth=[self tileWidth:width], tileHeight=tileWidth*1.6;
    _carousel.frame=CGRectMake(0,133,cardWidth,tileHeight);
    for(NSUInteger index=0;index<_previews.count;++index)
        _previews[index].frame=CGRectMake(16+index*(tileWidth+8),0,tileWidth,tileHeight);
    _carousel.contentSize=CGSizeMake(24+_previews.count*(tileWidth+8),tileHeight);
}
@end

typedef NS_ENUM(NSInteger,DGExploreMode){DGExploreProfile,DGExploreSearch,DGExploreMusic,DGExploreFollowing};
@interface DGExplore : UIViewController <UITableViewDataSource,UITableViewDelegate,UISearchBarDelegate,UITextFieldDelegate,DGPageResume>
- (instancetype)initWithBridge:(DGBridge *)bridge mode:(DGExploreMode)mode;
- (NSUInteger)workColumns;
@property(nonatomic,copy) NSString *sec;
@property(nonatomic,copy) NSString *uid;
@property(nonatomic,copy) NSString *displayName;
@property(nonatomic,copy) NSString *locate;
@property(nonatomic,strong) NSDictionary *music;
@property(nonatomic,strong) NSDictionary *resumeData;
@end
@implementation DGExplore {
    BOOL _galleryScanScheduled;
    NSMutableSet<NSString *> *_scannedGalleryIDs;
    DGBridge *_bridge;DGExploreMode _mode;
    UITableView *_table;UIView *_header;UIButton *_footer;UILabel *_empty;
    UIActivityIndicatorView *_pageSpinner;
    DGImage *_avatar;UILabel *_name,*_signature,*_stats,*_context;UISegmentedControl *_tabs;UIButton *_followingButton,*_play,*_collectMusic;BOOL _musicCollectBusy,_refreshingMusicID;
    UIVisualEffectView *_musicControls;UITextField *_search;UIRefreshControl *_refresh;
    UIButton *_webSearch,*_followUser,*_blockUser;UIViewController *_searchPage;
    DGSearchHeader *_searchHeader;
    BOOL _layingOutSearchHeader,_searchHeaderReady,_searchScrollingToTop;
    UIView *_searchResultsHeader;
    UIButton *_dismissSearchAssist;
    BOOL _editingSearch,_expandedSearchButton;
    UIView *_discoveryHeader;
    DGSearchAssist *_searchHistory;
    UILabel *_discoveryTitle;
    douglass::FeedPagination _discoveryPage;
    douglass::WorkAdmission _discoveryAdmission;
    BOOL _moreDiscovery,_refreshingDiscovery;
    NSString *_discoveryScope;
    DGSearchCreatorCard *_creatorCard;
    DGSearchTab _searchTab;
    NSString *_searchRequestID,*_extrasQuery;
    NSDictionary *_searchCreator;
    NSArray<NSDictionary *> *_creatorWorks,*_visibleCreatorWorks;
    NSUInteger _extrasGeneration;
    BOOL _creatorRequested,_creatorFollowBusy,_relationshipBusy,_webImportMode;
    DGSearchSort _searchSort;
    DGSearchAssist *_assist;CGFloat _keyboardTop;douglass::SearchFlow _searchFlow;
    UIVisualEffectView *_locateGlass;UIButton *_locateButton;BOOL _locating;
    UISearchBar *_librarySearch;
    NSString *_libraryQuery;
    UIProgressView *_libraryProgress;
    UILabel *_libraryProgressLabel;
    UISegmentedControl *_profileSort;
    UIBarButtonItem *_profileFind;
    dispatch_block_t _workPageFinished;
    NSUInteger _workPageCount;
    BOOL _profileSearchOpen,_locateKeywordResult,_aligningReturnSource,_workCountsChanged;NSArray<NSDictionary *> *_filteredWorks;__weak UIViewController *_zoomPlayer;__weak UIView *_returnSource;NSString *_returnSourceID;
    NSArray<NSDictionary *> *_displayRecords;BOOL _displayPeople,_displayMusic,_pageQueued;NSMutableArray<NSDictionary *> *_records;NSMutableSet<NSString *> *_ids,*_detailRequested;
    NSDictionary *_person;NSString *_query;douglass::CursorPage _page;BOOL _own,_loading,_failed,_locateFound,_profileLoading;
    NSString *_lastQueueID;BOOL _lastQueuePlaying,_restoreListPosition;NSUInteger _generation,_seekPages;NSInteger _selectedTab;AVPlayer *_audio;id _audioEnd;
    douglass::SearchIndex _listIndex;douglass::SearchIndexChanges _indexChanges;DGHistoryStore *_history;BOOL _historyQueued;
    douglass::ListPresentation _displayList;NSUInteger _libraryRequest;BOOL _listReloadDeferred;
}
- (instancetype)initWithBridge:(DGBridge *)bridge mode:(DGExploreMode)mode {
    if((self=[super init])){_bridge=bridge;_mode=mode;_records=[NSMutableArray array];_ids=[NSMutableSet set];_query=@"";_history=[[DGHistoryStore alloc]initWithRecords:_records];__weak DGExplore *weak=self;_history.changed=^(NSIndexSet *rows){DGExplore *view=weak;if(!view)return;view->_filteredWorks=nil;if(view.viewIfLoaded.window&&view.navigationController.topViewController==view)[view reloadList];else view->_workCountsChanged=YES;};}return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];DGStyleSurface(self.view,NO,1);
    _own=_mode==DGExploreProfile&&(self.resumeData?[self.resumeData[@"own"]boolValue]:!self.sec.length);
    self.title=_mode==DGExploreSearch?@"搜索":_mode==DGExploreMusic?@"原声":_mode==DGExploreFollowing?@"关注列表":_own?@"我的":self.displayName;
    self.navigationItem.largeTitleDisplayMode=UINavigationItemLargeTitleDisplayModeNever;
    if(_mode==DGExploreProfile){
        _profileFind=[[UIBarButtonItem alloc]initWithImage:[UIImage systemImageNamed:@"magnifyingglass"] style:UIBarButtonItemStylePlain target:self action:@selector(toggleProfileSearch)];
        _profileFind.accessibilityLabel=@"搜索主页作品";
        [self updateProfileSearchButton];
    }
    _table=[[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];_table.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    _table.backgroundColor=UIColor.clearColor;_table.dataSource=self;_table.delegate=self;_table.separatorStyle=UITableViewCellSeparatorStyleNone;
    _table.keyboardDismissMode=UIScrollViewKeyboardDismissModeOnDrag;_table.showsVerticalScrollIndicator=NO;_table.sectionHeaderTopPadding=0;
    if(@available(iOS 26.0,*))_table.topEdgeEffect.style=UIScrollEdgeEffectStyle.softStyle;
    [_table registerClass:DGExploreGridRow.class forCellReuseIdentifier:@"work"];[_table registerClass:DGExplorePersonCell.class forCellReuseIdentifier:@"person"];
    if(_mode==DGExploreSearch){
        [_table registerClass:DGExploreGridRow.class forCellReuseIdentifier:@"searchWork"];
        _table.autoresizingMask=UIViewAutoresizingNone;
        if(@available(iOS 26.0,*))_table.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentAlways;
        else _table.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentNever;
    }
    [self.view addSubview:_table];
    [self setContentScrollView:_table forEdge:NSDirectionalRectEdgeTop];
    _empty=Label(14,UIFontWeightRegular);_empty.textColor=UIColor.secondaryLabelColor;_empty.textAlignment=NSTextAlignmentCenter;_empty.numberOfLines=0;_table.backgroundView=_empty;
    _footer=[UIButton buttonWithType:UIButtonTypeSystem];_footer.frame=CGRectMake(0,0,320,64);_footer.titleLabel.font=[UIFont systemFontOfSize:12];_footer.tintColor=UIColor.secondaryLabelColor;
    [_footer addTarget:self action:@selector(loadPage) forControlEvents:UIControlEventTouchUpInside];_table.tableFooterView=_footer;
    _pageSpinner=[[UIActivityIndicatorView alloc]initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _pageSpinner.hidesWhenStopped=YES;_pageSpinner.userInteractionEnabled=NO;
    _pageSpinner.center=CGPointMake(_footer.bounds.size.width/2,_footer.bounds.size.height/2);
    _pageSpinner.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin|UIViewAutoresizingFlexibleRightMargin|UIViewAutoresizingFlexibleTopMargin|UIViewAutoresizingFlexibleBottomMargin;
    [_footer addSubview:_pageSpinner];
    _refresh=[UIRefreshControl new];_refresh.tintColor=UIColor.secondaryLabelColor;[_refresh addTarget:self action:@selector(refresh) forControlEvents:UIControlEventValueChanged];_table.refreshControl=_refresh;
    [self buildHeader];
    if(_mode==DGExploreProfile&&self.locate.length){_locateGlass=Glass(23);[self.view addSubview:_locateGlass];_locateButton=[UIButton buttonWithType:UIButtonTypeSystem];[_locateButton setTitle:@"定位刚刚看过" forState:UIControlStateNormal];[_locateButton setImage:[UIImage systemImageNamed:@"scope"] forState:UIControlStateNormal];_locateButton.tintColor=UIColor.labelColor;_locateButton.titleLabel.font=[UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];[_locateButton addTarget:self action:@selector(beginLocate) forControlEvents:UIControlEventTouchUpInside];[_locateGlass.contentView addSubview:_locateButton];_table.contentInset=UIEdgeInsetsMake(0,0,76,0);}
    if(_mode==DGExploreSearch){
        _dismissSearchAssist=[UIButton buttonWithType:UIButtonTypeCustom];
        _dismissSearchAssist.isAccessibilityElement=NO;
        _dismissSearchAssist.backgroundColor=[UIColor.blackColor colorWithAlphaComponent:.17];
        _dismissSearchAssist.alpha=0;
        _dismissSearchAssist.hidden=YES;
        [_dismissSearchAssist addTarget:self action:@selector(dismissSearchSuggestions) forControlEvents:UIControlEventTouchUpInside];
        [self.view insertSubview:_dismissSearchAssist belowSubview:_searchHeader];
        _assist=[[DGSearchAssist alloc]initWithBridge:_bridge];
        [self.view insertSubview:_assist belowSubview:_searchHeader];
        __weak DGExplore *weak=self;
        _assist.selected=^(NSString *word){[weak submitSearch:word];};
        _assist.fill=^(NSString *word){
            DGExplore *self=weak;
            if(!self)return;
            self->_search.text=word;
            [self->_search becomeFirstResponder];
            [self->_assist keyword:word];
        };
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillChangeFrameNotification object:nil];
        _discoveryHeader=[UIView new];
        _searchHistory=[[DGSearchAssist alloc]initWithBridge:_bridge];
        _searchHistory.twoColumnHistory=YES;
        _searchHistory.historyLimit=6;
        [_searchHistory keyword:@""];
        [_searchHistory setPresented:YES];
        _searchHistory.selected=_assist.selected;
        _searchHistory.onHistoryChanged=^{[weak layoutSearchResultsHeader];};
        [_discoveryHeader addSubview:_searchHistory];
        _discoveryTitle=Label(17,UIFontWeightSemibold);
        _discoveryTitle.text=@"猜您想看";
        [_discoveryHeader addSubview:_discoveryTitle];
    }
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(updateMusicPlayback) name:@"DGMusicStateChanged" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(musicIndexLoaded) name:@"DGMusicIndexLoaded" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(workCountsChanged:) name:@"DouGlassWorkStateChanged" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(workRelationshipChanged:) name:@"DGRelationshipChanged" object:nil];
    if(self.resumeData){[self applyResumeData];}
    else if(_mode==DGExploreProfile)[self loadProfile];
    else if(_mode==DGExploreSearch){[self updateSearchPresentation];}
    else if(_mode==DGExploreFollowing&&!self.sec.length)[self loadFollowingIdentity];
    else if(_mode==DGExploreMusic){[self seedKnownMusicWorks];[self updateMusicHeader];if([self.music[@"contextWork"]isKindOfClass:NSDictionary.class])[self resolveMusicIdentifier];else{[self loadMusicDetail];[self loadPage];}}
    else [self loadPage];
}
- (void)viewDidAppear:(BOOL)animated{[super viewDidAppear:animated];if(_mode==DGExploreSearch&&!_searchFlow.showingResults())[self resumeDiscovery];DGSaveNavigationResume(self.view.window);[self locateIfNeeded];if(_libraryQuery.length&&_page.hasMore()&&(_selectedTab!=0||![self listed].count))[self loadPage];__weak DGExplore *weak=self;dispatch_async(dispatch_get_main_queue(),^{DGAfterAnimations(^{DGExplore *view=weak;if(view&&view->_workCountsChanged&&view.navigationController.topViewController==view){view->_workCountsChanged=NO;[view reloadList];}});});}
- (NSDictionary *)dgResumeState {
 if(!_table)return self.resumeData;
 const NSUInteger scale=[self peopleRows]||[self musicRows]?1:[self workColumns];
 NSIndexPath *first=[[_table.indexPathsForVisibleRows sortedArrayUsingSelector:@selector(compare:)]firstObject];
 NSArray *listed=_displayRecords?:[self listed];NSUInteger anchor=first?MIN((NSUInteger)first.row*scale,listed.count):0;
 NSDictionary *anchorRecord=anchor<listed.count?listed[anchor]:nil;
 NSString *anchorID=DGValue(anchorRecord[[self peopleRows]?@"sec":@"id"]);
 NSUInteger location=anchorRecord?[_records indexOfObject:anchorRecord]:0;if(location==NSNotFound)location=0;
 NSUInteger start=location>90?((location-90)/scale)*scale:0,count=MIN((NSUInteger)180,_records.count-start);
 const BOOL discovering=_mode==DGExploreSearch&&!_searchFlow.showingResults();
 NSArray *records=discovering?@[]:[_records subarrayWithRange:NSMakeRange(start,count)];
 CGFloat inset=first?CGRectGetMinY([_table rectForRowAtIndexPath:first])-_table.contentOffset.y:0;
 return @{@"kind":@"explore",@"mode":@(_mode),@"sec":self.sec?:@"",@"uid":self.uid?:@"",@"name":self.displayName?:@"",@"locate":self.locate?:@"",@"music":self.music?:@{},@"person":_person?:@{},@"own":@(_own),@"tab":@(_selectedTab),@"searchTab":@(_searchTab),@"searchSort":@(_searchSort),@"searchRequestID":_searchRequestID?:@"",@"searchInput":@(!_searchFlow.showingResults()),@"query":_query?:@"",@"draft":_search.text?:@"",@"libraryQuery":_libraryQuery?:@"",@"profileSearch":@(_profileSearchOpen),@"profileSort":@(_profileSort.selectedSegmentIndex),@"webImport":@(_webImportMode),@"records":records,@"cursor":Text(_page.cursor()),@"more":@(_page.hasMore()&&start+count==_records.count),@"offset":@(_table.contentOffset.y),@"anchorID":anchorID,@"anchorInset":@(inset)};
}
- (void)applyResumeData {
 NSDictionary *state=self.resumeData;
 _selectedTab=MAX(0,MIN(_own?3:1,Number(state[@"tab"])));_tabs.selectedSegmentIndex=_selectedTab;
 NSInteger storedTab=Number(state[@"searchTab"]?:state[@"searchKind"]);
 _searchTab=(DGSearchTab)MAX(DGSearchAll,MIN(DGSearchPhotos,storedTab));
 _searchSort=(DGSearchSort)std::clamp(Number(state[@"searchSort"]?:@([state[@"searchNewest"] boolValue])),0LL,2LL);
 _searchRequestID=DGValue(state[@"searchRequestID"]);
 _searchHeader.tab=_searchTab;
 [self updateSearchSort];
 _query=DGValue(state[@"query"]);_search.text=DGValue(state[@"draft"]);_libraryQuery=DGValue(state[@"libraryQuery"]);_librarySearch.text=_libraryQuery;
 _profileSearchOpen=[state[@"profileSearch"]boolValue];_webImportMode=_mode==DGExploreMusic&&[state[@"webImport"]boolValue];_page.reset(String(state[@"cursor"]),[state[@"more"] boolValue]);
 _profileSort.selectedSegmentIndex=[state[@"profileSort"] integerValue]==1?1:0;
 [self updateProfileSearchButton];
 const BOOL restoreSearchResults=_mode!=DGExploreSearch||![state[@"searchInput"] boolValue];
 if(_mode==DGExploreSearch&&restoreSearchResults)_searchFlow.results();
 for(id value in (restoreSearchResults?Array(state[@"records"]):@[])){
  if(![value isKindOfClass:NSDictionary.class])continue;NSDictionary *record=value;NSString *identifier=DGValue(record[[self peopleRows]?@"sec":@"id"]);
  if(!identifier.length||[_ids containsObject:identifier])continue;
  if(![self peopleRows]&&![self musicRows]&&!ReadWorkSummary(record).playable())continue;
  [_records addObject:record];[_ids addObject:identifier];if(_records.count==180)break;
 }
 if(_mode==DGExploreProfile&&[state[@"person"]isKindOfClass:NSDictionary.class]&&[state[@"person"]count]){_person=state[@"person"];[self showProfile:_person];}
 if(_mode==DGExploreMusic)[self updateMusicHeader];
 if(_mode==DGExploreSearch){
    if([state[@"searchInput"]boolValue])_searchFlow.input();else _searchFlow.results();
    [self updateSearchPresentation];
    if(_searchFlow.showingResults()){[self loadSearchSuggestions];[self loadSearchCreator];}
    else {_search.text=@"";}
 }
 _empty.text=_records.count?@"":@"已恢复上次页面，可下拉刷新";[_footer setTitle:_page.hasMore()?@"继续加载":@"已恢复上次列表，可下拉刷新" forState:UIControlStateNormal];_footer.enabled=_page.hasMore();
 _restoreListPosition=restoreSearchResults;[self changedListRecords];[self reloadList];[self.view setNeedsLayout];
 if(_mode==DGExploreProfile&&!_person)[self loadProfile];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if(_libraryQuery.length)[self updateLibraryProgress];
    [self.navigationController setNavigationBarHidden:_mode==DGExploreSearch animated:animated];
    if(_workCountsChanged&&!self.transitionCoordinator){_workCountsChanged=NO;[self reloadList];}
    id<UIViewControllerTransitionCoordinator> transition=self.transitionCoordinator;
    if(animated&&_zoomPlayer&&[transition viewControllerForKey:UITransitionContextFromViewControllerKey]==_zoomPlayer){
        [self sourceForReturningWork:DGCurrentWorkID(_zoomPlayer)];
        __weak UIViewController *returning=_zoomPlayer;
        [transition animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context){self->_table.transform=CGAffineTransformIdentity;}
                                  completion:^(id<UIViewControllerTransitionCoordinatorContext> context){if(!context.isCancelled&&self->_zoomPlayer==returning)self->_zoomPlayer=nil;}];
    }else _table.transform=CGAffineTransformIdentity;
    for(UITableViewCell *cell in _table.visibleCells){
        if([cell isKindOfClass:DGExploreGridRow.class])[(DGExploreGridRow *)cell refreshLiveBadges];
    }
    if(_mode==DGExploreMusic)[self updateMusicPlayback];
    if(_mode!=DGExploreSearch&&self.navigationController.viewControllers.firstObject==self)self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
}
- (void)workCountsChanged:(NSNotification *)notification{
 NSDictionary *state=notification.userInfo;NSString *identifier=DGValue(state[@"id"]);if(!identifier.length)return;
 if(_creatorWorks.count){
  NSMutableArray *previews=nil;
  for(NSUInteger index=0;index<_creatorWorks.count;++index){
   if(![DGValue(_creatorWorks[index][@"id"]) isEqualToString:identifier])continue;
   NSMutableDictionary *record=[_creatorWorks[index] mutableCopy];
   for(NSString *key in @[@"likes",@"liked"])if(state[key])record[key]=state[key];
   previews=[_creatorWorks mutableCopy];previews[index]=record;break;
  }
  if(previews){_creatorWorks=previews.copy;[self updateSearchCreator];}
 }
  for(NSUInteger i=0;i<_records.count;i++)if([identifier isEqualToString:DGValue(_records[i][@"id"])]){NSMutableDictionary *record=[_records[i]mutableCopy];for(NSString *key in @[@"likes",@"collects",@"liked",@"collected"])if(state[key])record[key]=state[key];if(state[@"liked"])record[@"likedKnown"]=@YES;_records[i]=record;_filteredWorks=nil;_workCountsChanged=YES;}
 if(_workCountsChanged&&self.viewIfLoaded.window&&self.navigationController.topViewController==self){_workCountsChanged=NO;[self reloadList];}
}
- (void)workRelationshipChanged:(NSNotification *)notification {
    NSDictionary *state=notification.userInfo;
    const std::string sec=String(state[@"sec"]),uid=String(state[@"uid"]);
    if(sec.empty()&&uid.empty())return;
    NSNumber *status=@(Number(state[@"followStatus"]));
    if(_searchCreator&&douglass::matchesAuthor(String(_searchCreator[@"sec"]),String(_searchCreator[@"uid"]),sec,uid)){
        NSMutableDictionary *person=[_searchCreator mutableCopy];
        person[@"followStatus"]=status;
        person[@"followStatusKnown"]=@YES;
        _searchCreator=person;
        [self updateSearchCreator];
    }
    if([self peopleRows]||[self musicRows])return;
    BOOL changed=NO;
    for(NSUInteger index=0;index<_records.count;index++){
        NSDictionary *record=_records[index];
        if(!douglass::matchesAuthor(String(record[@"authorID"]),String(record[@"authorUID"]),sec,uid))continue;
        if([record[@"authorFollowStatusKnown"] boolValue]&&Number(record[@"authorFollowStatus"])==status.longLongValue)continue;
        NSMutableDictionary *updated=[record mutableCopy];
        updated[@"authorFollowStatus"]=status;
        updated[@"authorFollowStatusKnown"]=@YES;
        _records[index]=updated;
        changed=YES;
    }
    if(!changed)return;
    _filteredWorks=nil;
    _workCountsChanged=YES;
    if(self.viewIfLoaded.window&&self.navigationController.topViewController==self){
        _workCountsChanged=NO;
        [self reloadList];
    }
}
- (void)viewWillDisappear:(BOOL)animated {
 [super viewWillDisappear:animated];
 [_libraryProgress.layer removeAnimationForKey:@"libraryScan"];
 id<UIViewControllerTransitionCoordinator> transition=self.transitionCoordinator;
 if(!animated||!_zoomPlayer||[transition viewControllerForKey:UITransitionContextToViewControllerKey]!=_zoomPlayer)return;
 __weak UIViewController *entering=_zoomPlayer;
 [transition animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context){
  self->_table.transform=CGAffineTransformMakeScale(.975,.975);
 } completion:^(id<UIViewControllerTransitionCoordinatorContext> context){if(context.isCancelled&&self->_zoomPlayer==entering)self->_table.transform=CGAffineTransformIdentity;}];
}
- (void)viewDidDisappear:(BOOL)animated{[super viewDidDisappear:animated];if(UIApplication.sharedApplication.applicationState==UIApplicationStateActive)DGMusicStopOwned(self);}
- (void)dealloc{[NSNotificationCenter.defaultCenter removeObserver:self];if(_audioEnd)[NSNotificationCenter.defaultCenter removeObserver:_audioEnd];}
- (void)didReceiveMemoryWarning{
 [super didReceiveMemoryWarning];[_history purge];_listIndex.clear();_indexChanges.reset();_filteredWorks=nil;
 DGDiagnostic(@"search.index_purged",[NSString stringWithFormat:@"rows=%lu",(unsigned long)_records.count]);
}
- (UIStatusBarStyle)preferredStatusBarStyle{return UIStatusBarStyleDefault;}
- (void)close{[self dismissViewControllerAnimated:YES completion:^{[NSNotificationCenter.defaultCenter postNotificationName:@"DGResumePlayback" object:nil];}];}
- (void)buildSearchHeader {
    _searchHeader=[[DGSearchHeader alloc]initWithFrame:CGRectZero];
    _search=_searchHeader.field;
    _search.delegate=self;
    [_search addTarget:self action:@selector(searchTextChanged) forControlEvents:UIControlEventEditingChanged];
    [_searchHeader.back addTarget:self action:@selector(searchBack) forControlEvents:UIControlEventTouchUpInside];
    [_searchHeader.submit addTarget:self action:@selector(submitSearchField) forControlEvents:UIControlEventTouchUpInside];
    [_searchHeader.compactSearch addTarget:self action:@selector(reopenSearchField) forControlEvents:UIControlEventTouchUpInside];
    __weak DGExplore *weak=self;
    _searchHeader.pickTab=^(DGSearchTab tab){[weak selectSearchTab:tab];};
    _searchHeader.pickSuggestion=^(NSString *word){
        if(word.length)[weak submitSearch:word];
        else [weak selectSearchTab:DGSearchAll];
    };
    _searchResultsHeader=[UIView new];
    [_searchResultsHeader addSubview:_searchHeader.filters];
    [self.view addSubview:_searchHeader];
    if(@available(iOS 26.0,*)){
        UIScrollEdgeElementContainerInteraction *edge=[UIScrollEdgeElementContainerInteraction new];
        edge.edge=UIRectEdgeTop;
        edge.scrollView=_table;
        [_searchHeader addInteraction:edge];
    }
    [self updateSearchSort];
}
- (void)layoutSearchHeader {
    _layingOutSearchHeader=YES;
    const CGRect bounds=self.view.bounds;
    UIEdgeInsets safe=self.view.safeAreaInsets;
    const CGFloat headerHeight=54;
    CGFloat listTop;
    const CGFloat keyboardBottom=_keyboardTop>0?_keyboardTop:CGRectGetHeight(bounds);
    if(@available(iOS 26.0,*)){
        safe.top=MAX(0,safe.top-self.additionalSafeAreaInsets.top);
        const UIEdgeInsets contentSafeArea=UIEdgeInsetsMake(headerHeight+14,0,0,0);
        if(!UIEdgeInsetsEqualToEdgeInsets(self.additionalSafeAreaInsets,contentSafeArea))
            self.additionalSafeAreaInsets=contentSafeArea;
        listTop=0;
    }else{
        listTop=safe.top+headerHeight;
        _table.contentInset=UIEdgeInsetsMake(0,0,safe.bottom,0);
    }
    if(!UIEdgeInsetsEqualToEdgeInsets(_searchHeader.chromeInsets,safe)){
        _searchHeader.chromeInsets=safe;
        [_searchHeader setNeedsLayout];
    }
    _searchHeader.frame=CGRectMake(0,0,CGRectGetWidth(bounds),safe.top+headerHeight);
    const CGFloat listWidth=MAX(0,CGRectGetWidth(bounds)-safe.left-safe.right);
    _table.frame=CGRectMake(safe.left,listTop,listWidth,MAX(0,CGRectGetHeight(bounds)-listTop));
    const CGFloat panelTop=safe.top+headerHeight+5;
    const CGFloat panelHeight=MAX(0,MIN(CGRectGetHeight(bounds)*.48,keyboardBottom-panelTop-64));
    _assist.frame=CGRectMake(safe.left+12,panelTop,MAX(0,listWidth-24),panelHeight);
    _dismissSearchAssist.frame=bounds;
    [self layoutSearchResultsHeader];
    _searchHeaderReady=listWidth>0;
    _layingOutSearchHeader=NO;
}
- (void)layoutSearchResultsHeader {
    if(!_searchFlow.showingResults()){
        const CGFloat width=CGRectGetWidth(_table.bounds);
        if(width<=0||!_discoveryHeader)return;
        const CGFloat historyHeight=_searchHistory.preferredHeight;
        _searchHistory.frame=CGRectMake(12,2,MAX(0,width-24),historyHeight);
        _discoveryTitle.frame=CGRectMake(16,historyHeight+15,MAX(0,width-32),25);
        const CGSize size=CGSizeMake(width,historyHeight+49);
        if(_table.tableHeaderView!=_discoveryHeader||!CGSizeEqualToSize(_discoveryHeader.bounds.size,size)){
            _discoveryHeader.frame=(CGRect){CGPointZero,size};
            _table.tableHeaderView=_discoveryHeader;
        }
        return;
    }
    const CGFloat width=CGRectGetWidth(_table.bounds);
    if(width<=0)return;
    const CGFloat filtersHeight=90;
    const BOOL showsCreator=_searchCreator&&_searchTab==DGSearchAll&&_creatorCard;
    const CGFloat creatorHeight=showsCreator?[_creatorCard heightForWidth:width]:0;
    const CGFloat height=filtersHeight+creatorHeight;
    const CGFloat oldHeight=CGRectGetHeight(_searchResultsHeader.bounds);
    const BOOL attached=_table.tableHeaderView==_searchResultsHeader;
    if(!CGRectEqualToRect(_searchHeader.filters.frame,CGRectMake(0,0,width,filtersHeight))){
        _searchHeader.filters.frame=CGRectMake(0,0,width,filtersHeight);
        [_searchHeader layoutFilters];
    }
    _creatorCard.hidden=!showsCreator;
    if(showsCreator)_creatorCard.frame=CGRectMake(0,filtersHeight,width,creatorHeight);
    if(attached&&CGSizeEqualToSize(_searchResultsHeader.bounds.size,CGSizeMake(width,height)))return;
    const CGPoint offset=_table.contentOffset;
    const CGFloat distance=offset.y+_table.adjustedContentInset.top;
    _searchResultsHeader.frame=CGRectMake(0,0,width,height);
    _table.tableHeaderView=_searchResultsHeader;
    if(attached&&distance>=oldHeight&&height!=oldHeight)
        [_table setContentOffset:CGPointMake(offset.x,offset.y+height-oldHeight) animated:NO];
}
- (void)updateSearchSort {
    if(!_searchHeader)return;
    __weak DGExplore *weak=self;
    UIAction *relevance=[UIAction actionWithTitle:@"按相关度" image:nil identifier:nil handler:^(__kindof UIAction *action){[weak setSearchSort:DGSearchRelevance];}];
    UIAction *latest=[UIAction actionWithTitle:@"按最新排序" image:nil identifier:nil handler:^(__kindof UIAction *action){[weak setSearchSort:DGSearchLatest];}];
    UIAction *mostLiked=[UIAction actionWithTitle:@"最多点赞" image:nil identifier:nil handler:^(__kindof UIAction *action){[weak setSearchSort:DGSearchMostLiked];}];
    NSArray *choices=@[relevance,latest,mostLiked];
    ((UIAction *)choices[_searchSort]).state=UIMenuElementStateOn;
    _searchHeader.sort.menu=[UIMenu menuWithChildren:choices];
    _searchHeader.sort.enabled=_searchTab!=DGSearchPeople;
}
- (void)setSearchSort:(DGSearchSort)sort {
    if(sort==_searchSort)return;
    _searchSort=sort;
    _filteredWorks=nil;
    [self updateSearchSort];
    [self reloadList];
    [_table setContentOffset:CGPointMake(0,-_table.adjustedContentInset.top) animated:NO];
    [self updateSearchCollapse];
    DGSaveNavigationResume(self.view.window);
}
- (void)loadSearchSuggestions {
    if([_extrasQuery isEqualToString:_query])return;
    _extrasQuery=_query.copy;
    const NSUInteger generation=++_extrasGeneration;
    _creatorRequested=NO;
    _searchCreator=nil;
    _creatorWorks=nil;
    _visibleCreatorWorks=nil;
    [_creatorCard showWorks:@[]];
    [self updateSearchCreator];
    [_searchHeader setSuggestions:@[]];
    if(!_query.length)return;
    __weak DGExplore *weak=self;
    [_bridge request:@"suggest" parameters:@{@"kw":_query} completion:^(NSDictionary *result,NSString *error){
        DGExplore *self=weak;
        if(!self||generation!=self->_extrasGeneration||error)return;
        NSMutableOrderedSet<NSString *> *words=[NSMutableOrderedSet orderedSet];
        const auto query=DGSearchFold(self->_query);
        for(NSDictionary *item in Array(result[@"items"])){
            NSString *word=DGValue(item[@"word"]);
            if(word.length&&DGSearchFold(word)!=query)[words addObject:word];
            if(words.count==8)break;
        }
        [self->_searchHeader setSuggestions:words.array];
    }];
}
- (void)loadSearchCreator {
    if(_searchTab!=DGSearchAll||!_searchFlow.showingResults()||!_query.length||_creatorRequested)return;
    _creatorRequested=YES;
    const NSUInteger generation=_extrasGeneration;
    const auto query=DGSearchFold(_query);
    __weak DGExplore *weak=self;
    [_bridge request:@"searchUsers" parameters:@{@"kw":_query,@"cursor":@"0",@"_backgroundSearch":@YES} completion:^(NSDictionary *result,NSString *error){
        DGExplore *self=weak;
        if(!self||generation!=self->_extrasGeneration||error)return;
        for(NSDictionary *person in Array(result[@"items"])){
            NSString *handle=DGValue(person[@"handle"]);
            if(DGSearchFold(DGValue(person[@"nickname"]))!=query&&DGSearchFold(handle)!=query)continue;
            if(!DGValue(person[@"sec"]).length)continue;
            self->_searchCreator=person;
            break;
        }
        if(!self->_searchCreator)return;
        [self updateSearchCreator];
        NSString *sec=DGValue(self->_searchCreator[@"sec"]);
        [self->_bridge request:@"works" parameters:@{@"sec":sec,@"cursor":@"0",@"_backgroundSearch":@YES} completion:^(NSDictionary *works,NSString *failure){
            DGExplore *self=weak;
            if(!self||generation!=self->_extrasGeneration||failure)return;
            self->_creatorWorks=[self searchCreatorPreviews:Array(works[@"items"]) matchAuthor:NO];
            [self updateSearchCreator];
        }];
    }];
}
- (NSArray<NSDictionary *> *)searchCreatorPreviews:(NSArray *)source matchAuthor:(BOOL)matchAuthor {
    const auto sec=String(_searchCreator[@"sec"]),uid=String(_searchCreator[@"uid"]);
    NSMutableArray *works=[NSMutableArray array];
    NSMutableSet *identifiers=[NSMutableSet set];
    for(NSDictionary *work in source){
        NSString *identifier=DGValue(work[@"id"]);
        if(matchAuthor&&!douglass::matchesAuthor(String(work[@"authorID"]),String(work[@"authorUID"]),sec,uid))continue;
        if(!identifier.length||[identifiers containsObject:identifier]||!ReadWorkSummary(work).playable())continue;
        [works addObject:work];
        [identifiers addObject:identifier];
        if(works.count==4)break;
    }
    return works.copy;
}
- (void)updateSearchCreator {
    if(_mode!=DGExploreSearch)return;
    if(!_searchCreator||_searchTab!=DGSearchAll||!_searchFlow.showingResults()){
        [self layoutSearchResultsHeader];
        return;
    }
    if(!_creatorCard){
        _creatorCard=[[DGSearchCreatorCard alloc]initWithFrame:CGRectZero];
        [_searchResultsHeader addSubview:_creatorCard];
        [_creatorCard.profile addTarget:self action:@selector(openSearchCreator) forControlEvents:UIControlEventTouchUpInside];
        [_creatorCard.follow addTarget:self action:@selector(followSearchCreator) forControlEvents:UIControlEventTouchUpInside];
        __weak DGExplore *weak=self;
        _creatorCard.pickWork=^(NSUInteger index){[weak openSearchCreatorWork:index];};
    }
    [_creatorCard showPerson:_searchCreator];
    _creatorCard.followBusy=_creatorFollowBusy;
    NSArray *works=_creatorWorks.count?_creatorWorks:[self searchCreatorPreviews:_records matchAuthor:YES];
    if(![_visibleCreatorWorks isEqualToArray:works]){
        _visibleCreatorWorks=works;
        [_creatorCard showWorks:works];
    }
    _empty.text=@"";
    [self layoutSearchResultsHeader];
}
- (void)openSearchCreator {
    if(!DGValue(_searchCreator[@"sec"]).length||self.navigationController.transitionCoordinator)return;
    [self.navigationController pushViewController:DGMakeProfile(_bridge,DGValue(_searchCreator[@"sec"]),DGValue(_searchCreator[@"nickname"]),@"") animated:YES];
}
- (void)openSearchCreatorWork:(NSUInteger)index {
    if(index>=_visibleCreatorWorks.count||self.navigationController.transitionCoordinator)return;
    DGMusicStop();
    UIViewController *player=DGMakeWorkPlayer(_visibleCreatorWorks,index,_bridge);
    [self continuePlayerFromWorks:_visibleCreatorWorks player:player];
    [self.navigationController pushViewController:player animated:YES];
}
- (void)followSearchCreator {
    if(_creatorFollowBusy||!_searchCreator)return;
    NSString *uid=DGValue(_searchCreator[@"uid"]),*sec=DGValue(_searchCreator[@"sec"]);
    if(!uid.length||![_searchCreator[@"followStatusKnown"] boolValue]||[_searchCreator[@"isMe"] boolValue]||[_searchCreator[@"blocked"] boolValue]){
        [self openSearchCreator];
        return;
    }
    const BOOL add=!douglass::isFollowing(Number(_searchCreator[@"followStatus"]));
    _creatorFollowBusy=YES;
    _creatorCard.followBusy=YES;
    __weak DGExplore *weak=self;
    [_bridge request:@"follow" parameters:@{@"uid":uid,@"sec":sec,@"add":@(add)} completion:^(NSDictionary *result,NSString *error){
        DGExplore *self=weak;
        if(!self)return;
        self->_creatorFollowBusy=NO;
        self->_creatorCard.followBusy=NO;
        if(error||![result[@"ok"] boolValue]){
            DGToast(self,error?:@"平台未确认关注状态");
            return;
        }
        [NSNotificationCenter.defaultCenter postNotificationName:@"DGRelationshipChanged" object:nil
            userInfo:@{@"uid":uid,@"sec":sec,@"followStatus":result[@"followStatus"]?:@(add?1:0)}];
    }];
}
- (void)buildHeader {
    if(_mode==DGExploreSearch){
        [self buildSearchHeader];
        return;
    }
    _header=[UIView new];_header.backgroundColor=UIColor.clearColor;
    {
        _avatar=[DGImage new];_avatar.contentMode=UIViewContentModeScaleAspectFill;_avatar.clipsToBounds=YES;_avatar.backgroundColor=UIColor.secondarySystemFillColor;_avatar.userInteractionEnabled=YES;
        UITapGestureRecognizer *avatarTap=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openAvatar)];[_avatar addGestureRecognizer:avatarTap];
        if(_mode==DGExploreProfile){UILongPressGestureRecognizer *save=[[UILongPressGestureRecognizer alloc]initWithTarget:self action:@selector(saveAvatar:)];[_avatar addGestureRecognizer:save];[avatarTap requireGestureRecognizerToFail:save];_avatar.accessibilityLabel=@"用户头像，轻点查看，长按保存";}
        [_header addSubview:_avatar];_name=Label(24,UIFontWeightBold);_name.numberOfLines=2;[_header addSubview:_name];
        _signature=Label(13,UIFontWeightRegular);_signature.textColor=UIColor.secondaryLabelColor;_signature.numberOfLines=_mode==DGExploreProfile?0:2;[_header addSubview:_signature];
        _stats=Label(13,UIFontWeightMedium);_stats.textColor=UIColor.secondaryLabelColor;[_header addSubview:_stats];
        _context=Label(11,UIFontWeightRegular);_context.textColor=UIColor.secondaryLabelColor;_context.numberOfLines=2;[_header addSubview:_context];
        if(_mode==DGExploreProfile){
            _tabs=[[UISegmentedControl alloc] initWithItems:_own?@[@"作品",@"喜欢",@"收藏",@"收藏音乐"]:@[@"作品",@"喜欢"]];_tabs.apportionsSegmentWidthsByContent=YES;_tabs.selectedSegmentIndex=0;
            [_tabs addTarget:self action:@selector(tabChanged) forControlEvents:UIControlEventValueChanged];[_header addSubview:_tabs];
            {_librarySearch=[UISearchBar new];_librarySearch.searchBarStyle=UISearchBarStyleMinimal;_librarySearch.placeholder=@"搜索作品文案或话题";_librarySearch.returnKeyType=UIReturnKeySearch;_librarySearch.delegate=self;_librarySearch.hidden=YES;[_header addSubview:_librarySearch];}
            if(_own){
                _libraryProgress=[[UIProgressView alloc]initWithProgressViewStyle:UIProgressViewStyleDefault];
                [_header addSubview:_libraryProgress];
                _libraryProgressLabel=Label(11,UIFontWeightMedium);
                _libraryProgressLabel.textColor=UIColor.secondaryLabelColor;
                [_header addSubview:_libraryProgressLabel];
            }else{
                _profileSort=[[UISegmentedControl alloc]initWithItems:@[@"最新",@"最热"]];
                _profileSort.selectedSegmentIndex=0;
                [_profileSort addTarget:self action:@selector(profileSortChanged) forControlEvents:UIControlEventValueChanged];
                [_header addSubview:_profileSort];
            }
            _followingButton=[UIButton buttonWithType:UIButtonTypeSystem];[_followingButton setTitle:@"关注列表 ›" forState:UIControlStateNormal];_followingButton.titleLabel.font=[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
            [_followingButton addTarget:self action:@selector(showFollowing) forControlEvents:UIControlEventTouchUpInside];[_header addSubview:_followingButton];
            if(!_own){_followUser=[UIButton buttonWithType:UIButtonTypeSystem];_blockUser=[UIButton buttonWithType:UIButtonTypeSystem];[_followUser setTitle:@"关注" forState:UIControlStateNormal];[_blockUser setTitle:@"拉黑" forState:UIControlStateNormal];for(UIButton *button in @[_followUser,_blockUser]){button.titleLabel.font=[UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];button.layer.cornerRadius=15;button.backgroundColor=UIColor.tertiarySystemFillColor;button.enabled=NO;[_header addSubview:button];}[_followUser addTarget:self action:@selector(toggleFollow) forControlEvents:UIControlEventTouchUpInside];[_blockUser addTarget:self action:@selector(confirmBlock) forControlEvents:UIControlEventTouchUpInside];}
            _name.text=self.displayName.length?self.displayName:(_own?@"我的":@"用户主页");_signature.text=@"";
            _context.text=self.locate.length?@"可点击下方按钮定位刚刚看过的作品":@"作品按平台返回顺序展示";
        }else if(_mode==DGExploreMusic){
            _musicControls=Glass(20);[_header addSubview:_musicControls];_play=Symbol(@"play.fill",self,@selector(toggleAudio));_play.accessibilityLabel=@"播放或暂停原声";[_musicControls.contentView addSubview:_play];
            _collectMusic=Symbol(@"star",self,@selector(collectMusic));_collectMusic.accessibilityLabel=@"收藏原声";[_musicControls.contentView addSubview:_collectMusic];

            _context.text=@"使用这首原声的作品";
        }else{_avatar.hidden=YES;_name.text=@"关注的人";_signature.text=@"点开头像查看主页与作品";}
    }
    [self layoutHeader];_table.tableHeaderView=_header;
}
- (void)viewDidLayoutSubviews{[super viewDidLayoutSubviews];[self layoutHeader];if(_locateGlass){CGFloat width=self.view.bounds.size.width;_locateGlass.frame=CGRectMake(MAX(16,width-188),self.view.bounds.size.height-self.view.safeAreaInsets.bottom-60,172,44);_locateButton.frame=_locateGlass.bounds;}
 if(_restoreListPosition&&_table.bounds.size.width>0){
  _restoreListPosition=NO;[_table layoutIfNeeded];CGFloat offset=[self.resumeData[@"offset"]doubleValue];NSString *anchor=DGValue(self.resumeData[@"anchorID"]);NSArray *records=[self listed];
  BOOL people=[self peopleRows];NSUInteger found=[records indexOfObjectPassingTest:^BOOL(NSDictionary *record,NSUInteger i,BOOL *stop){return anchor.length&&[DGValue(record[people?@"sec":@"id"])isEqualToString:anchor];}];
  if(found!=NSNotFound){NSUInteger row=([self peopleRows]||[self musicRows])?found:found/[self workColumns];offset=CGRectGetMinY([_table rectForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]])-[self.resumeData[@"anchorInset"]doubleValue];}
  CGFloat minimum=-_table.adjustedContentInset.top,maximum=MAX(minimum,_table.contentSize.height-_table.bounds.size.height+_table.adjustedContentInset.bottom);
  if(std::isfinite(offset))[_table setContentOffset:CGPointMake(0,MAX(minimum,MIN(maximum,offset))) animated:NO];
    [self updateSearchCollapse];
 }
}
- (void)keyboardChanged:(NSNotification *)note{CGRect frame=[self.view convertRect:[note.userInfo[UIKeyboardFrameEndUserInfoKey]CGRectValue] fromView:nil];_keyboardTop=CGRectGetMinY(frame)>=self.view.bounds.size.height?0:MAX(0,CGRectGetMinY(frame));[self.view setNeedsLayout];[UIView animateWithDuration:.25 animations:^{[self.view layoutIfNeeded];}];}
- (void)layoutHeader {
    if(_mode==DGExploreSearch){[self layoutSearchHeader];return;}
    BOOL library=[self showsLibrarySearch];_librarySearch.hidden=!library;
    CGFloat width=self.view.bounds.size.width;
    const double signatureHeight=[_signature sizeThatFits:CGSizeMake(MAX(1,width-40),CGFLOAT_MAX)].height;
    const auto profile=douglass::profileHeaderLayout(signatureHeight,library);
    const BOOL showsSort=_profileSort&&_selectedTab==0;
    const BOOL showsProgress=[self searchesSavedWorks]&&_libraryQuery.length>0;
    const CGFloat sortHeight=showsSort?38:0;
    CGFloat height=_mode==DGExploreProfile?profile.height+sortHeight+(showsProgress?28:0):_mode==DGExploreMusic?202:108;
    if(_header.bounds.size.width!=width||_header.bounds.size.height!=height){_header.frame=CGRectMake(0,0,width,height);if(_table.tableHeaderView)_table.tableHeaderView=_header;}
    if(_mode==DGExploreFollowing){_name.frame=CGRectMake(20,10,width-40,36);_signature.frame=CGRectMake(20,52,width-40,32);return;}
    _avatar.frame=CGRectMake(20,16,78,78);_avatar.layer.cornerRadius=_mode==DGExploreMusic?18:39;
    _name.frame=CGRectMake(115,15,MAX(30,width-135),60);_signature.frame=CGRectMake(20,111,width-40,38);
    _stats.frame=CGRectMake(115,80,MAX(30,width-135),20);_context.frame=CGRectMake(20,_mode==DGExploreProfile?190:160,width-40,33);
    if(_mode==DGExploreProfile){
        _signature.frame=CGRectMake(20,111,width-40,profile.signatureHeight);
        _followingButton.frame=CGRectMake(20,profile.buttonsTop,104,30);
        CGFloat available=MAX(72,(width-152)/2);
        _followUser.frame=CGRectMake(132,profile.buttonsTop,available,30);
        _blockUser.frame=CGRectMake(140+available,profile.buttonsTop,available,30);
        _context.frame=CGRectMake(20,profile.contextTop,width-40,33);
        _tabs.frame=CGRectMake(18,profile.tabsTop,width-36,32);
    }
    if(_mode==DGExploreMusic){_musicControls.frame=CGRectMake(width-114,112,94,40);_play.frame=CGRectMake(3,0,44,40);_collectMusic.frame=CGRectMake(47,0,44,40);_signature.frame=CGRectMake(20,112,MAX(40,width-150),36);}
    if(_mode==DGExploreMusic)_webSearch.frame=CGRectMake(18,202,width-36,36);
    _profileSort.hidden=!showsSort;
    _profileSort.frame=CGRectMake(18,profile.searchTop,MIN(156,MAX(0,width-36)),30);
    _librarySearch.frame=CGRectMake(10,profile.searchTop+sortHeight,width-20,50);
    _libraryProgress.hidden=_libraryProgressLabel.hidden=!showsProgress;
    _libraryProgress.frame=CGRectMake(20,CGRectGetMaxY(_librarySearch.frame)+3,MAX(0,width-40),2);
    _libraryProgressLabel.frame=CGRectMake(20,CGRectGetMaxY(_libraryProgress.frame)+3,MAX(0,width-40),17);
}
- (void)showProfile:(NSDictionary *)result {
 self.sec=DGValue(result[@"sec"]);self.uid=DGValue(result[@"uid"]);self.displayName=DGValue(result[@"nickname"]);
 self.title=_own?@"我的":self.displayName;_name.text=self.displayName;[_avatar remote:DGValue(result[@"avatar"])];
 NSString *signature=DGValue(result[@"signature"]);_signature.text=signature.length?signature:@"这个人还没有填写简介";
 _stats.text=[NSString stringWithFormat:@"%@ 获赞 · %@ 粉丝",DGCount(result[@"likes"]),DGCount(result[@"followers"])];
 BOOL worksKnown=result[@"worksKnown"]?[result[@"worksKnown"]boolValue]:result[@"works"]!=nil;[_tabs setTitle:worksKnown?[NSString stringWithFormat:@"作品 %lld",Number(result[@"works"])]:@"作品" forSegmentAtIndex:0];
 [_followingButton setTitle:[NSString stringWithFormat:@"%@ 关注 ›",DGCount(result[@"following"])] forState:UIControlStateNormal];[self updateRelationship];[self publishRelationship];
 NSString *location=DGValue(result[@"location"]);_context.text=location;
 [self layoutHeader];
}
- (void)loadProfile {
    if(_profileLoading)return;_profileLoading=YES;__weak DGExplore *weakSelf=self;
    [_bridge request:_own?@"profile":@"userProfile" parameters:@{@"sec":self.sec?:@""} completion:^(NSDictionary *result,NSString *error){
        DGExplore *self=weakSelf;if(!self)return;self->_profileLoading=NO;
        if(error||![result[@"loggedIn"] boolValue]){
            NSString *reason=error?:@"登录已失效，请返回首页重新登录";self->_signature.text=reason;self->_empty.text=reason;self->_failed=YES;
            [self->_footer setTitle:@"重新读取个人资料" forState:UIControlStateNormal];self->_footer.enabled=YES;return;
        }
        self->_person=result;[self showProfile:result];
        if(!self.resumeData||!self->_records.count)[self resetList];
    }];
}
- (void)loadFollowingIdentity {
    __weak DGExplore *weakSelf=self;
    [_bridge request:@"profile" parameters:@{} completion:^(NSDictionary *result,NSString *error){DGExplore *self=weakSelf;if(!self)return;
        if(error||![result[@"loggedIn"] boolValue]){self->_empty.text=error?:@"请先登录以查看关注列表";self->_page.stop();[self->_footer setTitle:@"返回首页登录后重试" forState:UIControlStateNormal];return;}
        self.sec=DGValue(result[@"sec"]);self.uid=DGValue(result[@"uid"]);[self loadPage];
    }];
}
- (void)musicIndexLoaded{if(_mode==DGExploreMusic)[self seedKnownMusicWorks];}
- (void)seedKnownMusicWorks {
 NSUInteger firstAdded=_records.count;
 NSString *identifier=DGValue(self.music[@"id"]);if(!identifier.length)return;
 NSDictionary *origin=self.music[@"contextWork"];
 if([origin isKindOfClass:NSDictionary.class]&&[identifier isEqualToString:DGValue(origin[@"musicID"])]){
  NSString *work=DGValue(origin[@"id"]);
  if(work.length&&![_ids containsObject:work]&&ReadWorkSummary(origin).playable()){[_ids addObject:work];[_records addObject:origin];}
  DGIndexMusicWorks(@[origin]);
 }
 for(NSDictionary *record in DGIndexedMusicWorks(identifier)){
  NSString *key=DGValue(record[@"id"]);if(!key.length||[_ids containsObject:key]||!ReadWorkSummary(record).playable())continue;
  [_ids addObject:key];[_records addObject:record];
 }
 [self appendedListRecordsFrom:firstAdded];
 if(_records.count){_empty.text=@"";_context.text=[NSString stringWithFormat:_failed?@"平台列表暂不可用 · 已识别 %lu 条":@"本机已识别 %lu 条",(unsigned long)_records.count];[self reloadList];}
}
- (void)resolveMusicIdentifier {
 NSDictionary *origin=self.music[@"contextWork"];NSString *work=[origin isKindOfClass:NSDictionary.class]?DGValue(origin[@"id"]):@"";
 if(!work.length){if(DGValue(self.music[@"id"]).length){[self loadMusicDetail];[self loadPage];return;}_page.stop();_empty.text=@"平台没有提供这首原声的标识";[_footer setTitle:@"" forState:UIControlStateNormal];return;}
 if(_refreshingMusicID)return;_refreshingMusicID=YES;_webSearch.enabled=NO;if(!_records.count)_empty.text=@"正在核对作品原声…";NSUInteger generation=_generation;__weak DGExplore *weak=self;
 [_bridge request:@"detail" parameters:@{@"id":work} completion:^(NSDictionary *result,NSString *error){
  DGExplore *self=weak;if(!self||generation!=self->_generation)return;self->_refreshingMusicID=NO;self->_webSearch.enabled=YES;
  NSDictionary *item=Array(result[@"items"]).firstObject;NSString *musicID=DGValue(item[@"musicID"]);
  if(!musicID.length){if(DGValue(self.music[@"id"]).length){[self loadMusicDetail];[self loadPage];return;}self->_page.stop();self->_empty.text=error?:@"这条作品未提供可识别的原声标识";[self->_footer setTitle:@"" forState:UIControlStateNormal];return;}
  NSMutableDictionary *music=[self.music mutableCopy];BOOL changed=![musicID isEqualToString:DGValue(music[@"id"])];
  music[@"id"]=musicID;music[@"contextWork"]=item;music[@"cover"]=DGMusicArtworkForRecord(item);music[@"title"]=item[@"musicTitle"]?:@"作品原声";music[@"author"]=item[@"musicAuthor"]?:@"";music[@"url"]=item[@"music"]?:@"";music[@"shareURL"]=item[@"musicShareURL"]?:@"";music[@"collected"]=item[@"musicCollected"]?:@NO;
  self.music=music;self->_searchPage=nil;if(changed){[self->_records removeAllObjects];self->_listIndex.clear();self->_indexChanges.reset();[self changedListRecords];[self->_ids removeAllObjects];self->_page.reset();[self reloadList];}
  DGDiagnostic(@"music.context_checked",[NSString stringWithFormat:@"work_id=%@ music_id=%@ id_changed=%d",work,musicID,changed]);
  [self seedKnownMusicWorks];[self updateMusicHeader];[self loadMusicDetail];[self loadPage];
 }];
}
- (void)loadMusicDetail {
    NSString *identifier=DGValue(self.music[@"id"]);if(!identifier.length)return;NSUInteger generation=_generation;__weak DGExplore *weakSelf=self;
    [_bridge request:@"musicDetail" parameters:@{@"id":identifier} completion:^(NSDictionary *result,NSString *error){DGExplore *self=weakSelf;if(!self)return;
        if(generation!=self->_generation||![identifier isEqualToString:DGValue(self.music[@"id"])])return;
        if(!error){NSMutableDictionary *music=[self.music mutableCopy]?:[NSMutableDictionary dictionary];for(NSString *key in result)if(![key isEqualToString:@"id"]&&DGValue(result[key]).length)music[key]=result[key];self.music=music;[self updateMusicHeader];NSString *cover=DGValue(result[@"cover"]);if(cover.length){DGRememberMusicArtwork(identifier,cover);[NSNotificationCenter.defaultCenter postNotificationName:@"DGMusicArtworkChanged" object:nil userInfo:@{@"id":identifier,@"cover":cover}];}
            NSString *source=DGValue(result[@"sourceWorkID"]);if(!source.length)return;
            [self->_bridge request:@"detail" parameters:@{@"id":source} completion:^(NSDictionary *origin,NSString *failure){
                DGExplore *self=weakSelf;if(!self||failure||generation!=self->_generation||![identifier isEqualToString:DGValue(self.music[@"id"])])return;
                for(NSDictionary *record in Array(origin[@"items"]))if([identifier isEqualToString:DGValue(record[@"musicID"])]){DGIndexMusicWorks(@[record]);[self seedKnownMusicWorks];break;}
            }];
        }
    }];
}
- (void)updateMusicHeader {
    _name.text=DGValue(self.music[@"title"]).length?DGValue(self.music[@"title"]):@"作品原声";_signature.text=DGValue(self.music[@"author"]);
    [_avatar remote:DGValue(self.music[@"cover"])];NSInteger duration=Number(self.music[@"duration"]);_stats.text=duration>0?[NSString stringWithFormat:@"%ld:%02ld",(long)duration/60,(long)duration%60]:@"";
    _play.enabled=DGValue(self.music[@"url"]).length>0;_collectMusic.enabled=DGValue(self.music[@"id"]).length>0;[_collectMusic setImage:[UIImage systemImageNamed:[self.music[@"collected"]boolValue]?@"star.fill":@"star"] forState:UIControlStateNormal];[self updateMusicPlayback];
}
- (BOOL)musicRows{return _mode==DGExploreProfile&&_own&&_selectedTab==3;}
- (BOOL)peopleRows{return _mode==DGExploreFollowing||(_mode==DGExploreSearch&&_searchFlow.showingResults()&&_searchTab==DGSearchPeople);}
- (NSUInteger)workColumns{return _mode==DGExploreSearch?2:3;}
- (BOOL)showsLibrarySearch {
 if(_mode!=DGExploreProfile||[self musicRows])return NO;
 return _selectedTab==0?_profileSearchOpen:[self searchesSavedWorks];
}
- (BOOL)searchesSavedWorks {
 return _mode==DGExploreProfile&&(_selectedTab==1||(_own&&_selectedTab==2));
}
- (void)updateProfileSearchButton {
 if(_mode==DGExploreProfile)self.navigationItem.rightBarButtonItem=_selectedTab==0?_profileFind:nil;
}
- (void)profileSortChanged {
 _filteredWorks=nil;
 [self reloadList];
 [_table setContentOffset:CGPointMake(0,-_table.adjustedContentInset.top) animated:NO];
 DGSaveNavigationResume(self.view.window);
}
- (void)updateLibraryProgress {
 if(![self searchesSavedWorks])return;
 const BOOL more=_page.hasMore();
 const BOOL scanning=more&&!_failed&&_libraryQuery.length&&self.view.window;
 [_libraryProgress setProgress:more?.28:1 animated:NO];
 [_libraryProgress.layer removeAnimationForKey:@"libraryScan"];
 if(scanning&&!UIAccessibilityIsReduceMotionEnabled()){
  // The platform supplies a cursor without a total. The bar signals activity.
  CABasicAnimation *pulse=[CABasicAnimation animationWithKeyPath:@"opacity"];
  pulse.fromValue=@.4;
  pulse.toValue=@1;
  pulse.duration=.7;
  pulse.autoreverses=YES;
  pulse.repeatCount=HUGE_VALF;
  [_libraryProgress.layer addAnimation:pulse forKey:@"libraryScan"];
 }
 _libraryProgressLabel.text=[NSString stringWithFormat:@"%@ · 已查找 %lu 条 · 匹配 %lu 条",
     _failed?@"查找中断":more?@"正在查找":@"查找完成",(unsigned long)_records.count,(unsigned long)[self listed].count];
 [self.view setNeedsLayout];
}
- (void)changedListRecords{_indexChanges.from(0);_filteredWorks=nil;}
- (void)appendedListRecordsFrom:(NSUInteger)first{_indexChanges.from(first);_filteredWorks=nil;}
- (void)updateListIndex{
 if(_listIndex.size()>_records.count){_listIndex.clear();_indexChanges.reset();}
 const auto rows=_indexChanges.take(_listIndex.size(),_records.count);if(rows.empty())return;
 CFTimeInterval started=CACurrentMediaTime();NSString *key=[self peopleRows]?@"sec":@"id";
 for(auto row:rows){
  NSDictionary *record=_records[row];
  _listIndex.set(row,String(record[key]),DGSearchFold([NSString stringWithFormat:@"%@ %@",DGValue(record[@"caption"]),DGValue(record[@"author"])]));
 }
 DGDiagnostic(@"search.index",[NSString stringWithFormat:@"rows=%lu changed=%lu ms=%.2f",(unsigned long)_records.count,(unsigned long)rows.size(),(CACurrentMediaTime()-started)*1000]);
}
- (NSArray<NSDictionary *> *)listed {
 if(_mode==DGExploreSearch&&![self peopleRows]){
  if(!_searchFlow.showingResults())return _records;
  const BOOL filter=_searchTab==DGSearchVideos||_searchTab==DGSearchPhotos;
  if(!filter&&_searchSort==DGSearchRelevance)return _records;
  if(!_filteredWorks){
   NSArray *works=_records;
   if(filter){
    const BOOL photos=_searchTab==DGSearchPhotos;
    NSMutableArray *matches=[NSMutableArray array];
    for(NSDictionary *record in _records)
     if((DGHistoryPhotoCount(record)>0)==photos)[matches addObject:record];
    works=matches;
   }
   const auto latest=NSDate.date.timeIntervalSince1970+86400;
   const BOOL byLikes=_searchSort==DGSearchMostLiked;
   _filteredWorks=_searchSort!=DGSearchRelevance?[works sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSDictionary *first,NSDictionary *second){
    if(byLikes){
     const long long a=Number(first[@"likes"]),b=Number(second[@"likes"]);
     return a>b?NSOrderedAscending:a<b?NSOrderedDescending:NSOrderedSame;
    }
    auto a=douglass::normalizedPublicationTime(Number(first[@"publishedAt"]));
    auto b=douglass::normalizedPublicationTime(Number(second[@"publishedAt"]));
    if(a>latest)a=0;
    if(b>latest)b=0;
    return a>b?NSOrderedAscending:a<b?NSOrderedDescending:NSOrderedSame;
   }]:[works copy];
  }
  return _filteredWorks;
 }
 const BOOL sortingProfile=_profileSort&&_selectedTab==0;
 const BOOL filtering=_libraryQuery.length&&[self showsLibrarySearch];
 if(!sortingProfile&&!filtering)return _records;
 if(_filteredWorks)return _filteredWorks;
 NSArray<NSDictionary *> *works=_records;
 if(filtering){
  [self updateListIndex];
  std::vector<std::string> tokens;
  for(NSString *token in [_libraryQuery componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]){
   auto folded=DGSearchFold(token);
   if(!folded.empty())tokens.push_back(std::move(folded));
  }
  const auto rows=_listIndex.search(tokens);
  NSMutableArray *matches=[NSMutableArray arrayWithCapacity:rows.size()];
  for(auto row:rows)if(row<_records.count)[matches addObject:_records[row]];
  works=matches;
 }
 if(sortingProfile){
  const BOOL byLikes=_profileSort.selectedSegmentIndex==1;
  works=[works sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){
   if(!byLikes&&[a[@"pinned"] boolValue]!=[b[@"pinned"] boolValue])
    return [a[@"pinned"] boolValue]?NSOrderedAscending:NSOrderedDescending;
   const long long likesA=Number(a[@"likes"]),likesB=Number(b[@"likes"]);
   if(byLikes&&likesA!=likesB)return likesA>likesB?NSOrderedAscending:NSOrderedDescending;
   const auto dateA=douglass::normalizedPublicationTime(Number(a[@"publishedAt"]));
   const auto dateB=douglass::normalizedPublicationTime(Number(b[@"publishedAt"]));
   return dateA>dateB?NSOrderedAscending:dateA<dateB?NSOrderedDescending:NSOrderedSame;
  }];
 }
 _filteredWorks=works.copy;
 return _filteredWorks;
}
- (void)toggleProfileSearch {
 if(_mode!=DGExploreProfile||_selectedTab!=0)return;
 _profileSearchOpen=!_profileSearchOpen;
 if(!_profileSearchOpen&&_selectedTab==0){[_librarySearch resignFirstResponder];_librarySearch.text=@"";[self libraryChanged:@"" submit:NO];}
 [self.view setNeedsLayout];[self.view layoutIfNeeded];
 if([self showsLibrarySearch]){[_table setContentOffset:CGPointMake(0,-_table.adjustedContentInset.top) animated:NO];[_librarySearch becomeFirstResponder];}
}
- (void)showKeywordResult {
 if(!_locateKeywordResult||![self listed].count)return;
 _locateKeywordResult=NO;
 if([_table numberOfRowsInSection:0]>0)[_table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:YES];
}
- (void)libraryChanged:(NSString *)query submit:(BOOL)submit {
 _libraryQuery=[query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
 _filteredWorks=nil;_locateKeywordResult=submit&&_libraryQuery.length>0;
 [self endLocate];[self reloadList];
 [self updateLibraryProgress];
 const BOOL willSearchMore=_libraryQuery.length&&_page.hasMore()&&(submit||_selectedTab!=0);
 _empty.text=_libraryQuery.length&&![self listed].count&&!willSearchMore?
     (_page.hasMore()?@"当前已加载的作品没有匹配":@"没有匹配的作品"):@"";
 [self showKeywordResult];
 NSUInteger request=++_libraryRequest,generation=_generation;NSString *keyword=_libraryQuery.copy;
 if(willSearchMore){
  if(submit)[self loadPage];
  else{__weak DGExplore *weak=self;dispatch_after(dispatch_time(DISPATCH_TIME_NOW,160*NSEC_PER_MSEC),dispatch_get_main_queue(),^{DGExplore *view=weak;if(view&&request==view->_libraryRequest&&generation==view->_generation&&[keyword isEqualToString:view->_libraryQuery])[view loadPage];});}
 }
}
- (void)tabChanged {
 [_librarySearch resignFirstResponder];_libraryQuery=@"";_librarySearch.text=@"";_filteredWorks=nil;_locateKeywordResult=NO;
 [self endLocate];DGMusicStopOwned(self);_selectedTab=_tabs.selectedSegmentIndex;
 [self updateProfileSearchButton];
 [self.view setNeedsLayout];[self pauseAudio];[self resetList];
}
- (void)refresh {
    if(_mode==DGExploreProfile&&!_person){[self loadProfile];[_refresh endRefreshing];return;}
    if(_mode==DGExploreSearch&&!_searchFlow.showingResults()){[self refreshDiscoveryForced:YES];return;}
    if(_mode==DGExploreSearch)_extrasQuery=nil;
    [self resetList];
}
- (void)resumeDiscovery {
    if(![_discoveryScope isEqualToString:DGCurrentFeedScope()]){
        [self refreshDiscoveryForced:NO];
        return;
    }
    if(_records.count<8&&_moreDiscovery&&!_failed)[self loadDiscoveryPage];
}
- (void)refreshDiscoveryForced:(BOOL)forced {
    [self cancelWorkPageRequest];
    _searchScrollingToTop=NO;
    _loading=NO;
    _failed=NO;
    _moreDiscovery=YES;
    _refreshingDiscovery=YES;
    _discoveryScope=DGCurrentFeedScope().copy;
    _discoveryPage.reopen();
    _discoveryAdmission=douglass::WorkAdmission{};
    [_records removeAllObjects];
    [_history reindex];
    _listIndex.clear();
    _indexChanges.reset();
    if(!forced){
        NSArray<NSDictionary *> *cached=DGDiscoveryRecommendations();
        for(auto index:DGRecommendationOrder(cached)){
            NSDictionary *record=cached[index];
            if(_discoveryAdmission.accept(ReadWorkSummary(record)))[_records addObject:record];
        }
    }
    [self changedListRecords];
    [_searchHistory keyword:@""];
    [self reloadList];
    [_table setContentOffset:CGPointMake(0,-_table.adjustedContentInset.top) animated:NO];
    [self updateSearchCollapse];
    [self updateDiscoveryFooter];
    if(_records.count<8)[self loadDiscoveryPage];
}
- (void)updateDiscoveryFooter {
    [_pageSpinner stopAnimating];
    [_refresh endRefreshing];
    _empty.text=@"";
    _footer.enabled=_moreDiscovery;
    NSString *title=_failed?@"加载失败，轻点重试":_moreDiscovery?@"继续加载":@"暂时没有更多未看作品";
    [_footer setTitle:title forState:UIControlStateNormal];
}
- (void)loadDiscoveryPage {
    if(_loading||!_moreDiscovery)return;
    _loading=YES;
    _failed=NO;
    _footer.enabled=NO;
    [_footer setTitle:@"" forState:UIControlStateNormal];
    [_pageSpinner startAnimating];
    _empty.text=@"";
    const NSUInteger generation=_generation;
    const BOOL fresh=_refreshingDiscovery;
    _refreshingDiscovery=NO;
    __weak DGExplore *weak=self;
    [_bridge request:@"feed" parameters:@{@"refresh":@(_discoveryPage.nextRefresh()),
        @"count":@(_workPageCount?:10),
        @"cursor":Text(_discoveryPage.cursor()),@"manual":@(fresh),@"_backgroundSearch":@YES}
        completion:^(NSDictionary *result,NSString *error){
        DGExplore *self=weak;
        if(!self||generation!=self->_generation||self->_searchFlow.showingResults())return;
        self->_loading=NO;
        if(![self->_discoveryScope isEqualToString:DGCurrentFeedScope()]){
            [self finishWorkPageRequest];
            if(self.navigationController.topViewController==self)[self refreshDiscoveryForced:NO];
            return;
        }
        NSMutableArray<NSDictionary *> *candidates=[NSMutableArray array];
        if(!error)for(id value in Array(result[@"items"])){
            if(![value isKindOfClass:NSDictionary.class])continue;
            Work work=ReadWorkSummary(value);
            if(!work.isLive&&DGContentAllowed(work)&&self->_discoveryAdmission.accept(work))
                [candidates addObject:value];
        }
        const NSUInteger before=self->_records.count;
        for(auto index:DGRecommendationOrder(candidates))[self->_records addObject:candidates[index]];
        if(!error)self->_moreDiscovery=self->_discoveryPage.accept(String(result[@"cursor"]),candidates.count,[result[@"more"] boolValue]);
        self->_failed=error!=nil;
        if(candidates.count){
            DGSeedDiscoveryRecommendations(candidates);
            [self appendedListRecordsFrom:before];
            [self reloadList];
        }
        [self finishWorkPageRequest];
        if(!error&&self->_moreDiscovery&&(!candidates.count||self->_records.count<8)&&
            self.navigationController.topViewController==self){
            [self loadDiscoveryPage];
            return;
        }
        [self updateDiscoveryFooter];
    }];
}
- (void)resetList {
    [self cancelWorkPageRequest];
    self.resumeData=nil;_restoreListPosition=NO;_searchRequestID=nil;[_detailRequested removeAllObjects];
    _refreshingMusicID=NO;_loading=NO;[_pageSpinner stopAnimating];_page.reset();_failed=NO;_webImportMode=NO;_seekPages=0;_locateFound=NO;[_records removeAllObjects];_listIndex.clear();_indexChanges.reset();[self changedListRecords];[_ids removeAllObjects];[self reloadList];if(_mode==DGExploreMusic)[self seedKnownMusicWorks];[self loadPage];
    if(_mode==DGExploreSearch)[self loadSearchSuggestions];
}
- (NSString *)operation {
    if(_mode==DGExploreSearch)return [self peopleRows]?@"searchUsers":@"search";if(_mode==DGExploreFollowing)return @"following";if(_mode==DGExploreMusic)return @"musicWorks";
    return @[@"works",@"likes",@"collections",@"musicList"][_selectedTab];
}
- (void)loadPage {
    if(_mode==DGExploreSearch&&!_searchFlow.showingResults()){[self loadDiscoveryPage];return;}
    if(_mode==DGExploreProfile&&!_person){[self loadProfile];return;}
    if(_loading||!_page.hasMore()||_refreshingMusicID)return;if(_mode==DGExploreSearch&&!_query.length)return;
    if(_mode==DGExploreMusic&&!DGValue(self.music[@"id"]).length){[self resolveMusicIdentifier];return;}
    _loading=YES;_failed=NO;_footer.enabled=NO;[_footer setTitle:@"" forState:UIControlStateNormal];[_pageSpinner startAnimating];if(!_records.count||_libraryQuery.length)_empty.text=@"";
    NSString *operation=[self operation];NSUInteger generation=_generation;
    if(_mode==DGExploreSearch)DGDiagnostic(@"search.request",[NSString stringWithFormat:@"tab=%ld generation=%lu existing=%lu",(long)_searchTab,(unsigned long)_generation,(unsigned long)_records.count]);
    NSMutableDictionary *parameters=[@{@"sec":self.sec?:@"",@"uid":self.uid?:@"",@"id":DGValue(self.music[@"id"]),@"title":DGValue(self.music[@"title"]),@"author":DGValue(self.music[@"author"]),@"kw":_query?:@"",@"cursor":Text(_page.cursor())} mutableCopy];
    if(_workPageCount)parameters[@"count"]=@(_workPageCount);
    if([operation isEqualToString:@"search"]&&_searchRequestID.length)parameters[@"searchId"]=_searchRequestID;
    __weak DGExplore *weakSelf=self;
    [_bridge request:operation parameters:parameters completion:^(NSDictionary *result,NSString *error){
        DGExplore *self=weakSelf;if(!self||generation!=self->_generation)return;self->_loading=NO;[self->_pageSpinner stopAnimating];[self->_refresh endRefreshing];if(self->_mode==DGExploreSearch)DGDiagnostic(@"search.response",[NSString stringWithFormat:@"success=%d returned=%lu generation=%lu",!error,(unsigned long)Array(result[@"items"]).count,(unsigned long)generation]);
        if(error){[self endLocate];self->_failed=YES;if(self->_mode==DGExploreMusic&&self->_records.count)self->_context.text=[NSString stringWithFormat:@"平台列表暂不可用 · 已识别 %lu 条",(unsigned long)self->_records.count];if(!self->_records.count)self->_empty.text=error;[self->_footer setTitle:@"加载失败，轻点重试" forState:UIControlStateNormal];self->_footer.enabled=YES;[self updateLibraryProgress];[self finishWorkPageRequest];return;}
        BOOL people=[self peopleRows],music=[self musicRows];NSUInteger firstAdded=self->_records.count;BOOL reordered=NO;
        NSArray *incoming=Array(result[@"items"]);
        if(self->_mode==DGExploreSearch){
         NSString *requestID=DGValue(result[@"searchId"]);
         if(requestID.length&&requestID.length<=256)self->_searchRequestID=requestID;
        }
        if(self->_mode==DGExploreMusic)DGDiagnostic(@"music.lookup",[NSString stringWithFormat:@"source=%@ returned=%lu more=%d",[result[@"lookup"]isEqual:@"mobile"]?@"mobile":@"official",(unsigned long)Array(result[@"items"]).count,[result[@"more"]boolValue]]);
        for(id raw in incoming){
            if(![raw isKindOfClass:NSDictionary.class])continue;NSDictionary *record=raw;NSString *identifier=DGValue(record[people?@"sec":@"id"]);
             if(self->_mode==DGExploreProfile&&self->_selectedTab==1&&self->_own&&![record[@"likedKnown"] boolValue]){
                 NSMutableDictionary *updated=[record mutableCopy];updated[@"liked"]=@YES;record=updated;
             }
            if(self->_mode==DGExploreProfile&&self->_selectedTab==0&&![record[@"authorFollowStatusKnown"]boolValue]&&[self->_person[@"followStatusKnown"]boolValue]&&douglass::matchesAuthor(String(record[@"authorID"]),String(record[@"authorUID"]),String(self.sec),String(self.uid))){NSMutableDictionary *updated=[record mutableCopy];updated[@"authorFollowStatus"]=self->_person[@"followStatus"]?:@0;updated[@"authorFollowStatusKnown"]=@YES;record=updated;}
            if(!identifier.length||[self->_ids containsObject:identifier])continue;
            if(!people&&!music&&!ReadWorkSummary(record).playable())continue;
            if(self->_mode==DGExploreMusic&&![DGValue(record[@"musicID"])isEqualToString:DGValue(self.music[@"id"])])continue;
            [self->_ids addObject:identifier];[self->_records addObject:record];
        }
        if(self->_mode==DGExploreProfile&&self->_selectedTab==0&&[Array(result[@"items"]) indexOfObjectPassingTest:^BOOL(NSDictionary *row,NSUInteger index,BOOL *stop){return [row[@"pinned"]boolValue];}]!=NSNotFound){reordered=YES;[self->_records sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){BOOL first=[a[@"pinned"]boolValue],second=[b[@"pinned"]boolValue];return first==second?NSOrderedSame:first?NSOrderedAscending:NSOrderedDescending;}];}
        ++self->_seekPages;self->_page.accept(String(result[@"cursor"]),[result[@"more"] boolValue]);
        if(self->_mode==DGExploreMusic)self->_context.text=[NSString stringWithFormat:[result[@"limited"]boolValue]?@"已读取 %lu 条 · 平台分页暂未返回更多作品":@"使用这首原声的作品 · 已识别 %lu 条",(unsigned long)self->_records.count];
        self->_empty.text=self->_records.count?@"":people?@"暂无可查看的用户":music?@"还没有收藏音乐":@"暂无可查看的作品，内容也可能被账号隐私设置限制";
        [self->_footer setTitle:self->_page.hasMore()?@"继续加载":@"已显示全部可查看内容" forState:UIControlStateNormal];self->_footer.enabled=self->_page.hasMore();
        if(self->_mode==DGExploreMusic&&[result[@"limited"]boolValue])[self->_footer setTitle:@"平台本次未返回更多，可下拉重新读取" forState:UIControlStateNormal];
        if(reordered){[self->_history reindex];[self changedListRecords];}else [self appendedListRecordsFrom:firstAdded];
        if(self->_mode==DGExploreSearch){
            [self updateSearchEmptyState];
            [self loadSearchCreator];
            DGDiagnosticMemory(@"search.published");
        }
        [self reloadList];[self locateIfNeeded];
        [self updateLibraryProgress];
        [self finishWorkPageRequest];
        if(self->_libraryQuery.length){
            BOOL found=[self listed].count>0;[self showKeywordResult];
            BOOL scanning=self->_page.hasMore()&&(!found||self->_selectedTab!=0);
            self->_empty.text=(found||scanning)?@"":@"暂无匹配作品";
            if(scanning&&self.navigationController.topViewController==self){
                NSString *query=self->_libraryQuery.copy;
                [self->_footer setTitle:@"" forState:UIControlStateNormal];
                self->_footer.enabled=NO;
                [self->_pageSpinner startAnimating];
                dispatch_async(dispatch_get_main_queue(),^{
                    if(generation!=self->_generation||self->_loading)return;
                    if([query isEqualToString:self->_libraryQuery]&&self.navigationController.topViewController==self){
                        [self loadPage];
                    }else{
                        [self->_pageSpinner stopAnimating];
                        self->_footer.enabled=self->_page.hasMore();
                        [self->_footer setTitle:self->_page.hasMore()?@"继续加载":@"已显示全部可查看内容" forState:UIControlStateNormal];
                    }
                });
            }else{
                [self->_footer setTitle:self->_page.hasMore()?@"继续查找更多作品":@"已搜索全部可读取作品" forState:UIControlStateNormal];
            }
        }
    }];
}
- (BOOL)hasMorePlayerWorks {
 return _mode==DGExploreSearch&&!_searchFlow.showingResults()?_moreDiscovery:_page.hasMore();
}
- (void)finishWorkPageRequest {
 dispatch_block_t finished=_workPageFinished;
 _workPageFinished=nil;
 _workPageCount=0;
 if(finished)finished();
}
- (void)cancelWorkPageRequest {
 ++_generation;
 [self finishWorkPageRequest];
}
- (void)continuePlayerFromWorks:(NSArray<NSDictionary *> *)works player:(UIViewController *)player {
 if((_mode!=DGExploreSearch&&_mode!=DGExploreProfile)||![self hasMorePlayerWorks])return;
 NSMutableSet<NSString *> *published=[NSMutableSet setWithCapacity:works.count];
 for(NSDictionary *record in works)[published addObject:DGValue(record[@"id"])];
 const NSUInteger generation=_generation;
 NSString *scope=DGCurrentFeedScope().copy;
 __weak DGExplore *weakSelf=self;
 __weak UIViewController *weakPlayer=player;
 DGConfigureWorkContinuation(player,^(DGWorkPageCompletion completion){
  DGExplore *source=weakSelf;
  UIViewController *activePlayer=weakPlayer;
  if(!source||!activePlayer||generation!=source->_generation||![scope isEqualToString:DGCurrentFeedScope()]){
   completion(@[],NO);
   return;
  }
  [source fillPlayerBatchFrom:published pending:[NSMutableArray array] pages:0 generation:generation scope:scope player:activePlayer completion:completion];
 });
}
- (void)fillPlayerBatchFrom:(NSMutableSet<NSString *> *)published
                   pending:(NSMutableArray<NSDictionary *> *)batch
                     pages:(NSUInteger)pages
                generation:(NSUInteger)generation
                     scope:(NSString *)scope
                    player:(UIViewController *)player
                completion:(DGWorkPageCompletion)completion {
 if(!player||generation!=_generation||![scope isEqualToString:DGCurrentFeedScope()]||
    (self.navigationController&&self.navigationController.topViewController!=player)){
  completion(@[],NO);
  return;
 }
 constexpr NSUInteger batchSize=20;
 for(NSDictionary *record in [self listed]){
  NSString *identifier=DGValue(record[@"id"]);
  if(!identifier.length||[published containsObject:identifier]||!ReadWorkSummary(record).playable())continue;
  [published addObject:identifier];
  [batch addObject:record];
  if(batch.count==batchSize)break;
 }
 const BOOL more=[self hasMorePlayerWorks];
 if(batch.count>=batchSize||!more||pages>=4||(_failed&&pages>0)){
  const BOOL buffered=batch.count==batchSize&&[self listed].count>published.count;
  completion(batch.copy,more||buffered);
  return;
 }
 __weak DGExplore *weak=self;
 __weak UIViewController *weakPlayer=player;
 _workPageFinished=[^{
  DGExplore *source=weak;
  if(!source){completion(@[],NO);return;}
  dispatch_async(dispatch_get_main_queue(),^{
   [source fillPlayerBatchFrom:published pending:batch pages:pages+1 generation:generation scope:scope player:weakPlayer completion:completion];
  });
 } copy];
 _workPageCount=batchSize;
 if(!_loading)[self loadPage];
}
- (void)locateIfNeeded {
    if(!_locating||_mode!=DGExploreProfile||_selectedTab!=0||!self.locate.length||_locateFound)return;
    NSUInteger found=[[self listed] indexOfObjectPassingTest:^BOOL(NSDictionary *record, NSUInteger index, BOOL *stop){
        return [DGValue(record[@"id"]) isEqualToString:self.locate];
    }];
    if(found!=NSNotFound){_locateFound=YES;[self endLocate];_context.text=@"已定位到刚刚看过的作品";[_table reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:found/3 inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
        dispatch_async(dispatch_get_main_queue(),^{if(found/3<[self->_table numberOfRowsInSection:0])[self->_table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:found/3 inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:YES];});return;}
    if(_page.hasMore()){
     _context.text=[NSString stringWithFormat:@"正在定位刚刚看过的作品 · 已读取 %lu 页",(unsigned long)_seekPages];NSUInteger generation=_generation;__weak DGExplore *weak=self;
     dispatch_async(dispatch_get_main_queue(),^{DGExplore *view=weak;if(view&&generation==view->_generation&&view->_locating&&view.navigationController.topViewController==view)[view loadPage];});
    }else{_context.text=@"该作品未出现在此主页可查看的作品列表中";[self endLocate];}
}
- (void)beginLocate{DGHaptic();if(_locating){[self endLocate];_context.text=@"已停止定位，可继续下滑或再次定位";return;}if(_libraryQuery.length){[_librarySearch resignFirstResponder];_librarySearch.text=@"";[self libraryChanged:@"" submit:NO];}if(_selectedTab!=0){_selectedTab=0;_tabs.selectedSegmentIndex=0;[self resetList];}_locateFound=NO;_locating=YES;_locateButton.enabled=YES;[_locateButton setTitle:@"停止定位" forState:UIControlStateNormal];[self locateIfNeeded];}
- (void)endLocate{_locating=NO;_locateButton.enabled=YES;[_locateButton setTitle:@"定位刚刚看过" forState:UIControlStateNormal];}
- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    if(searchBar==_librarySearch){[searchBar resignFirstResponder];[self libraryChanged:searchBar.text submit:YES];return;}
    [self submitSearch:searchBar.text];
}
- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self submitSearchField];
    return NO;
}
- (BOOL)textFieldShouldClear:(UITextField *)textField {
    [textField becomeFirstResponder];
    return YES;
}
- (void)textFieldDidBeginEditing:(UITextField *)textField {
    _editingSearch=YES;
    [_table stopScrollingAndZooming];
    [_searchHeader setCollapse:0 spring:NO];
    [_assist keyword:textField.text];
    [self updateSearchPresentation];
}
- (void)searchTextChanged { [_assist keyword:_search.text]; }
- (void)reopenSearchField {
    if(_editingSearch||_expandedSearchButton)return;
    [_table stopScrollingAndZooming];
    _searchFlow.expandSearch(_table.contentOffset.y+_table.adjustedContentInset.top);
    _expandedSearchButton=YES;
    [_searchHeader setCollapse:0 spring:YES];
    [self updateSearchPresentation];
}
- (void)updateSearchCollapse {
    if(!_searchHeaderReady||_layingOutSearchHeader||_editingSearch||_expandedSearchButton||_searchScrollingToTop)return;
    const CGFloat distance=_table.contentOffset.y+_table.adjustedContentInset.top;
    [_searchHeader trackCollapse:_searchFlow.collapseProgress(distance)];
}
- (void)dismissSearchSuggestions {
    if(!_editingSearch&&!_expandedSearchButton)return;
    _editingSearch=NO;
    _expandedSearchButton=NO;
    [_search resignFirstResponder];
    _search.text=_searchFlow.showingResults()?_query:@"";
    _searchFlow.endExpansion();
    [self updateSearchPresentation];
    [self updateSearchCollapse];
}
- (void)updateSearchPresentation {
    const BOOL results=_searchFlow.showingResults();
    _searchHeader.results=results;
    [_assist setPresented:_editingSearch];
    const BOOL dimmed=_editingSearch||_expandedSearchButton;
    _dismissSearchAssist.hidden=NO;
    _dismissSearchAssist.userInteractionEnabled=dimmed;
    _table.accessibilityElementsHidden=dimmed;
    void (^shade)(void)=^{self->_dismissSearchAssist.alpha=dimmed?1:0;};
    if(self.view.window&&!UIAccessibilityIsReduceMotionEnabled())
        [UIView animateWithDuration:.25 delay:0 options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction animations:shade completion:nil];
    else [UIView performWithoutAnimation:shade];
    [self.view setNeedsLayout];
}
- (void)searchBack {
    if(_editingSearch||_expandedSearchButton){[self dismissSearchSuggestions];return;}
    DGDiagnostic(@"search.back",_searchFlow.showingResults()?@"from=results":@"from=input");
    if(_searchFlow.back()==douglass::SearchBack::close){[self close];return;}
    ++_extrasGeneration;
    _extrasQuery=nil;
    _query=@"";
    _search.text=@"";
    [_refresh endRefreshing];
    [self updateSearchPresentation];
    [self refreshDiscoveryForced:NO];
    DGSaveNavigationResume(self.view.window);
}
- (void)submitSearchField { [self submitSearch:_search.text]; }
- (void)submitSearch:(NSString *)word {
    NSString *query=[word stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if(!query.length)return;
    DGDiagnosticMemory(@"search.submit");
    _editingSearch=NO;
    _expandedSearchButton=NO;
    _searchScrollingToTop=NO;
    _search.text=query;
    [_assist remember:query];
    [_search resignFirstResponder];
    if(!_searchFlow.showingResults()){
        _searchTab=DGSearchAll;
        _searchHeader.tab=_searchTab;
        [self updateSearchSort];
    }
    _searchFlow.results();
    _query=query;
    _searchPage=nil;
    [_searchHeader setCollapse:0 spring:NO];
    [_table setContentOffset:CGPointMake(0,-_table.adjustedContentInset.top) animated:NO];
    [self updateSearchPresentation];
    [self resetList];
}
- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    if(searchBar==_librarySearch)[self libraryChanged:searchText submit:NO];
}
- (void)selectSearchTab:(DGSearchTab)tab {
    if(tab==_searchTab)return;
    const BOOL wasPeople=[self peopleRows];
    _searchTab=tab;
    _searchHeader.tab=tab;
    [self updateSearchSort];
    [_table setContentOffset:CGPointMake(0,-_table.adjustedContentInset.top) animated:NO];
    [self updateSearchCollapse];
    if(wasPeople!=[self peopleRows]){
        _searchPage=nil;
        [self resetList];
    }else{
        _filteredWorks=nil;
        [self updateSearchEmptyState];
        [self reloadList];
        [self loadSearchCreator];
    }
    [self updateSearchCreator];
    DGSaveNavigationResume(self.view.window);
}
- (void)updateSearchEmptyState {
    if([self listed].count||(_searchTab==DGSearchAll&&_searchCreator)){
        _empty.text=@"";
        return;
    }
    if(_failed||_loading)return;
    if([self peopleRows])_empty.text=@"暂无可查看的用户";
    else if(_page.hasMore())_empty.text=@"已加载的结果中暂无匹配作品，可继续加载";
    else _empty.text=_searchTab==DGSearchVideos?@"暂无可查看的视频":_searchTab==DGSearchPhotos?@"暂无可查看的图文":@"暂无可查看的作品";
}
- (void)importSearchItems:(NSArray<NSDictionary *> *)items {
    NSUInteger firstAdded=_records.count;
    ++_generation;
    _loading=NO;
    [_pageSpinner stopAnimating];
    _failed=NO;
    _page.stop();
    _webImportMode=YES;
    [_refresh endRefreshing];
    const BOOL people=[self peopleRows];
    for(NSUInteger index=0;index<_records.count;index++){
        NSMutableDictionary *old=[_records[index] mutableCopy];
        [old removeObjectForKey:@"newInBatch"];
        _records[index]=old;
    }
    for(NSDictionary *record in items){
        if(![record isKindOfClass:NSDictionary.class])continue;
        NSString *identifier=DGValue(record[people?@"sec":@"id"]);
        if(!identifier.length||[_ids containsObject:identifier]||(!people&&!ReadWorkSummary(record).playable()))continue;
        if(_mode==DGExploreMusic&&![DGValue(record[@"musicID"])isEqualToString:DGValue(self.music[@"id"])])continue;
        [_ids addObject:identifier];
        NSMutableDictionary *fresh=[record mutableCopy];
        fresh[@"newInBatch"]=@YES;
        [_records addObject:fresh];
    }
    [self appendedListRecordsFrom:firstAdded];
    if(_mode==DGExploreSearch){
        [self updateSearchEmptyState];
        [self updateSearchCreator];
        [self loadSearchCreator];
    }else if(_mode==DGExploreMusic){
        _empty.text=_records.count?@"":@"网页还没有可导入的结果";
        _context.text=[NSString stringWithFormat:@"本次新增 %lu 条，共 %lu 条。可再次进入网页，继续翻页并导回。",
            (unsigned long)(_records.count-firstAdded),(unsigned long)_records.count];
    }
    [_footer setTitle:@"使用上方官网按钮继续翻页" forState:UIControlStateNormal];
    _footer.enabled=NO;
    [self reloadList];
}

- (void)openMusicPage{
    if(_refreshingMusicID){DGToast(self,@"正在核对作品原声，请稍候");return;}
    NSString *identifier=DGValue(self.music[@"id"]);if(!identifier.length){DGToast(self,@"平台未提供原声标识");return;}
    if(!_searchPage){__weak DGExplore *weak=self;_searchPage=DGMakeMusicWebPage(identifier,DGValue(self.music[@"shareURL"]),^(NSArray<NSDictionary *> *items){[weak importSearchItems:items];});}
    [self.navigationController pushViewController:_searchPage animated:YES];
}
- (void)showFollowing {
    UIViewController *following=DGMakeFollowing(_bridge,self.sec?:@"",self.uid?:@"");[self.navigationController pushViewController:following animated:YES];
}
- (void)openAvatar {
    NSString *url=DGValue(_mode==DGExploreMusic?self.music[@"cover"]:_person[@"avatar"]);if(url.length)DGShowImage(self,url,_avatar);
}
- (void)saveAvatar:(UILongPressGestureRecognizer *)gesture{
    if(gesture.state!=UIGestureRecognizerStateBegan)return;NSString *url=DGValue(_person[@"avatar"]);if(!url.length){DGToast(self,@"头像尚未加载完成");return;}[[[UIImpactFeedbackGenerator alloc]initWithStyle:UIImpactFeedbackStyleLight]impactOccurred];DGConfirmAvatarSave(self,url);
}
- (void)updateRelationship{
    BOOL me=_own||[_person[@"isMe"]boolValue],blocked=[_person[@"blocked"]boolValue];NSInteger status=Number(_person[@"followStatus"]);
    _followUser.hidden=me;_blockUser.hidden=me;_followUser.enabled=!me&&!_relationshipBusy&&!blocked&&self.uid.length>0;_blockUser.enabled=!me&&!_relationshipBusy&&self.uid.length>0;
    [_followUser setTitle:status==2?@"互相关注":status==4?@"已申请":status==1?@"已关注":@"关注" forState:UIControlStateNormal];_followUser.tintColor=status?UIColor.secondaryLabelColor:UIColor.systemPinkColor;
    [_blockUser setTitle:blocked?@"解除拉黑":@"拉黑" forState:UIControlStateNormal];_blockUser.tintColor=blocked?UIColor.systemOrangeColor:UIColor.secondaryLabelColor;
}
- (void)publishRelationship{if(![_person[@"followStatusKnown"]boolValue])return;[NSNotificationCenter.defaultCenter postNotificationName:@"DGRelationshipChanged" object:nil userInfo:@{@"sec":self.sec?:@"",@"uid":self.uid?:@"",@"followStatus":_person[@"followStatus"]?:@0}];}
- (void)toggleFollow{
    if(_relationshipBusy||!_followUser.enabled)return;BOOL add=Number(_person[@"followStatus"])==0;[self writeRelationship:@"follow" add:add];
}
- (void)confirmBlock{
    if(_relationshipBusy||!_blockUser.enabled||self.presentedViewController)return;BOOL add=![_person[@"blocked"]boolValue];
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:add?@"拉黑这个用户？":@"解除拉黑？" message:self.displayName preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];[alert addAction:[UIAlertAction actionWithTitle:add?@"确认拉黑":@"解除拉黑" style:add?UIAlertActionStyleDestructive:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[self writeRelationship:@"block" add:add];}]];[self presentViewController:alert animated:YES completion:nil];
}
- (void)writeRelationship:(NSString *)operation add:(BOOL)add{
    if(_relationshipBusy)return;_relationshipBusy=YES;[self updateRelationship];__weak DGExplore *weak=self;
    [_bridge request:operation parameters:@{@"uid":self.uid?:@"",@"sec":self.sec?:@"",@"add":@(add)} completion:^(NSDictionary *result,NSString *error){DGExplore *self=weak;if(!self)return;self->_relationshipBusy=NO;if(error||![result[@"ok"]boolValue]){[self updateRelationship];DGToast(self,error?:@"平台未确认操作结果，请稍后重试");return;}
        NSMutableDictionary *person=[self->_person mutableCopy];if([operation isEqualToString:@"follow"]){person[@"followStatus"]=result[@"followStatus"]?:@(add?1:0);person[@"followStatusKnown"]=@YES;}else person[@"blocked"]=@(add);self->_person=person;[self updateRelationship];if([operation isEqualToString:@"follow"])[self publishRelationship];[[[UIImpactFeedbackGenerator alloc]initWithStyle:UIImpactFeedbackStyleLight]impactOccurred];DGToast(self,[operation isEqualToString:@"follow"]?(add?@"已提交关注":@"已取消关注"):(add?@"已拉黑":@"已解除拉黑"));
    }];
}
- (void)toggleAudio{if(!DGMusicToggleCurrent(DGValue(self.music[@"id"]))){DGMusicSetOwner(self);DGMusicPlay(self.music);}[self updateMusicPlayback];}
- (void)updateMusicPlayback {
 if([self musicRows]){
  NSString *identifier=DGCurrentMusicID();
  const BOOL playing=DGMusicWantsPlayback();
  if(![_lastQueueID isEqualToString:identifier]||_lastQueuePlaying!=playing){
   _lastQueueID=identifier;_lastQueuePlaying=playing;
   for(UITableViewCell *cell in _table.visibleCells)
    if([cell isKindOfClass:DGExplorePersonCell.class])[(DGExplorePersonCell *)cell updateMusicState];
  }
 }
 [_play setImage:[UIImage systemImageNamed:DGMusicMatches(DGValue(self.music[@"id"]))&&DGMusicWantsPlayback()?@"pause.fill":@"play.fill"] forState:UIControlStateNormal];
}
- (void)pauseAudio{if(DGMusicMatches(DGValue(self.music[@"id"])))DGMusicPause();}
- (void)collectMusic{
 if(_musicCollectBusy)return;NSString *identifier=DGValue(self.music[@"id"]);if(!identifier.length)return;_musicCollectBusy=YES;BOOL add=![self.music[@"collected"]boolValue];__weak DGExplore *weak=self;
 [_bridge request:@"musicCollect" parameters:@{@"id":identifier,@"add":@(add)} completion:^(NSDictionary *result,NSString *error){DGExplore *self=weak;if(!self)return;self->_musicCollectBusy=NO;if(error||![result[@"ok"]boolValue]){DGToast(self,error?:@"平台未确认原声收藏结果");return;}NSMutableDictionary *music=[self.music mutableCopy];music[@"collected"]=@(add);self.music=music;[self updateMusicHeader];[[[UIImpactFeedbackGenerator alloc]initWithStyle:UIImpactFeedbackStyleLight]impactOccurred];DGToast(self,add?@"原声已收藏":@"已取消原声收藏");}];
}
- (void)reloadList{
 if(self.navigationController.transitionCoordinator||DGAnimationPriorityActive()){
  _workCountsChanged=YES;
  if(_listReloadDeferred)return;
  _listReloadDeferred=YES;
  __weak DGExplore *weak=self;
  DGAfterAnimations(^{
   DGExplore *view=weak;if(!view)return;
   view->_listReloadDeferred=NO;
   if(view->_workCountsChanged&&view.viewIfLoaded.window&&view.navigationController.topViewController==view&&!view.navigationController.transitionCoordinator)[view reloadList];
  });
  return;
 }
 _workCountsChanged=NO;
 NSArray *old=_displayRecords?:@[],*next=[[self listed]copy];
 BOOL people=[self peopleRows],music=[self musicRows];const NSUInteger columns=people||music?1:[self workColumns];
 const BOOL rebuild=_displayPeople!=people||_displayMusic!=music||
     [_table numberOfRowsInSection:0]!=(NSInteger)((old.count+columns-1)/columns);
 NSString *identityKey=people?@"sec":@"id";
 auto plan=_displayList.listUpdatePlan(next.count,columns,rebuild,[&](std::size_t index,bool required)->std::optional<std::string>{
     NSDictionary *record=next[index];
     if(!required&&old[index]==record)return std::nullopt;
     return String(record[identityKey]);
 });
 _returnSource=nil;_returnSourceID=nil;_displayPeople=people;_displayMusic=music;_displayRecords=next;
 if(plan.rebuild)[_table reloadData];else{
  NSMutableArray *reload=[NSMutableArray array],*insert=[NSMutableArray array];for(auto row:plan.reloadRows)[reload addObject:[NSIndexPath indexPathForRow:row inSection:0]];for(auto row=plan.oldRows;row<plan.newRows;++row)[insert addObject:[NSIndexPath indexPathForRow:row inSection:0]];
  if(reload.count||insert.count)[UIView performWithoutAnimation:^{[self->_table beginUpdates];if(reload.count)[self->_table reloadRowsAtIndexPaths:reload withRowAnimation:UITableViewRowAnimationNone];if(insert.count)[self->_table insertRowsAtIndexPaths:insert withRowAnimation:UITableViewRowAnimationNone];[self->_table endUpdates];}];
 }
 if(_mode==DGExploreSearch)[self updateSearchCreator];
 DGDiagnostic(@"list.incremental",[NSString stringWithFormat:@"rows=%lu reload=%lu inserted=%lu rebuild=%d",(unsigned long)plan.newRows,(unsigned long)plan.reloadRows.size(),(unsigned long)(plan.newRows>plan.oldRows?plan.newRows-plan.oldRows:0),plan.rebuild]);[self scheduleGalleryBadgeScan];[self scheduleHistoryWindow];
}
- (void)scheduleGalleryBadgeScan {
 if(_galleryScanScheduled||_displayPeople||_displayMusic||!_displayRecords.count)return;
 _galleryScanScheduled=YES;
 __weak DGExplore *weak=self;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,260*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
  DGExplore *view=weak;if(!view)return;
  view->_galleryScanScheduled=NO;
  if(!view.viewIfLoaded.window||view.navigationController.topViewController!=view||
     view->_table.dragging||view->_table.decelerating||view.navigationController.transitionCoordinator||
     DGAnimationPriorityActive()||view->_displayPeople||view->_displayMusic)return;
  if(!view->_scannedGalleryIDs)view->_scannedGalleryIDs=[NSMutableSet set];
  const NSUInteger columns=[view workColumns];
  for(NSIndexPath *path in view->_table.indexPathsForVisibleRows){
   if(path.row<0)continue;
   const NSUInteger base=path.row*columns;
   for(NSUInteger index=base;index<MIN(base+columns,view->_displayRecords.count);++index){
    NSDictionary *record=view->_displayRecords[index];
    NSString *identifier=DGValue(record[@"id"]);
    if(!identifier.length||!DGHistoryPhotoCount(record)||DGWorkHasGalleryMotion(record)||
       [view->_scannedGalleryIDs containsObject:identifier])continue;
    if(view->_scannedGalleryIDs.count>=160)[view->_scannedGalleryIDs removeAllObjects];
    [view->_scannedGalleryIDs addObject:identifier];
    const NSUInteger generation=view->_generation;
    DGResolveGalleryMotion(view->_bridge,record,NO,^(NSDictionary *sources,NSString *error){
     DGExplore *current=weak;if(!current||generation!=current->_generation)return;
     if(DGWorkHasGalleryMotion(sources)||DGWorkDeclaresGalleryMotion(sources)){
       for(UITableViewCell *cell in current->_table.visibleCells)
        if([cell isKindOfClass:DGExploreGridRow.class])[(DGExploreGridRow *)cell refreshLiveBadges];
       DGDiagnostic(@"gallery.live.badge",@"source=lookup visible_grid=1");
     }
     [current scheduleGalleryBadgeScan];
    });
    return;
   }
  }
 });
}
- (void)scheduleHistoryWindow{
 if(_historyQueued||[self peopleRows]||[self musicRows]||!_records.count)return;_historyQueued=YES;__weak DGExplore *weak=self;
 dispatch_async(dispatch_get_main_queue(),^{DGExplore *view=weak;if(!view)return;view->_historyQueued=NO;if(view.navigationController.topViewController!=view||!view.viewIfLoaded.window||DGAnimationPriorityActive())return;
  if([view peopleRows]||[view musicRows]||!view->_records.count)return;
  const NSUInteger columns=[view workColumns];
  NSIndexPath *first=view->_table.indexPathsForVisibleRows.firstObject;NSUInteger row=first?(NSUInteger)first.row*columns:0,center=MIN(row,view->_records.count-1);
    const BOOL reordered=view->_libraryQuery.length>0||(view->_profileSort&&view->_selectedTab==0)||
        (view->_searchFlow.showingResults()&&(view->_searchSort!=DGSearchRelevance||view->_searchTab==DGSearchVideos||view->_searchTab==DGSearchPhotos));
  if(reordered&&row<view->_displayRecords.count){[view updateListIndex];auto found=view->_listIndex.find(String(view->_displayRecords[row][@"id"]));if(found)center=*found;}
  NSMutableIndexSet *pins=[NSMutableIndexSet indexSet];
  for(NSIndexPath *path in view->_table.indexPathsForVisibleRows)for(NSUInteger offset=0;offset<columns;++offset){NSUInteger index=path.row*columns+offset;if(index>=view->_displayRecords.count)continue;if(reordered){auto found=view->_listIndex.find(String(view->_displayRecords[index][@"id"]));if(found)[pins addIndex:*found];}else [pins addIndex:index];}
  view->_history.pinnedIndices=pins;[view->_history focusRecords:view->_records at:center revision:view->_generation];
 });
}
- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if(scrollView==_table&&(_table.dragging||_table.decelerating))[self updateSearchCollapse];
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    if(scrollView!=_table)return;
    [self updateSearchCollapse];
    [self scheduleGalleryBadgeScan];
    [self scheduleHistoryWindow];
}
- (BOOL)scrollViewShouldScrollToTop:(UIScrollView *)scrollView {
    if(scrollView!=_table||_mode!=DGExploreSearch)return YES;
    if(_editingSearch||_expandedSearchButton)[self dismissSearchSuggestions];
    _searchFlow.endExpansion();
    _searchScrollingToTop=_table.contentOffset.y+_table.adjustedContentInset.top>1;
    [_searchHeader setCollapse:0 spring:NO];
    return YES;
}
- (void)scrollViewDidScrollToTop:(UIScrollView *)scrollView {
    if(scrollView!=_table)return;
    _searchScrollingToTop=NO;
    [self updateSearchCollapse];
}
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    if(scrollView==_table)_searchScrollingToTop=NO;
}
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate{
 if(scrollView==_table&&!decelerate){[self updateSearchCollapse];[self scheduleGalleryBadgeScan];[self scheduleHistoryWindow];}
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
 const NSUInteger columns=_displayPeople||_displayMusic?1:[self workColumns];
 return (_displayRecords.count+columns-1)/columns;
}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
 if(_displayPeople||_displayMusic)return 86;
 return DGWorkTileWidth(CGRectGetWidth(tableView.bounds),[self workColumns])*1.42+DGGridMetadataHeight+7;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath{
 NSArray *snapshot=_displayRecords?:@[];BOOL single=_displayPeople||_displayMusic;const NSUInteger columns=single?1:[self workColumns];
 NSUInteger row=indexPath.row,base=row*columns;
 if(base>=snapshot.count){DGDiagnostic(@"explore.stale_row",[NSString stringWithFormat:@"row=%lu count=%lu single=%d",(unsigned long)row,(unsigned long)snapshot.count,single]);return [[UITableViewCell alloc]initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];}
 if(single){DGExplorePersonCell *cell=[tableView dequeueReusableCellWithIdentifier:@"person" forIndexPath:indexPath];[cell record:snapshot[base] music:_displayMusic];return cell;}
 DGExploreGridRow *cell=[tableView dequeueReusableCellWithIdentifier:_mode==DGExploreSearch?@"searchWork":@"work" forIndexPath:indexPath];
 NSArray *records=[snapshot subarrayWithRange:NSMakeRange(base,MIN(columns,snapshot.count-base))];
 [cell records:records base:base recent:_selectedTab==0?self.locate:@""];
 __weak DGExplore *weak=self;cell.selectWork=^(NSInteger index){[weak openWork:index];};return cell;
}
- (void)openWork:(NSInteger)index {
 NSArray *works=_displayRecords?:@[];if(index<0||index>=(NSInteger)works.count)return;
 UINavigationController *navigation=self.navigationController;
 if(navigation&&navigation.topViewController!=self){
  id<UIViewControllerTransitionCoordinator> transition=navigation.transitionCoordinator;
  if(!_zoomPlayer||[transition viewControllerForKey:UITransitionContextFromViewControllerKey]!=_zoomPlayer||
     [transition viewControllerForKey:UITransitionContextToViewControllerKey]!=self||transition.isInteractive)return;
 }
 DGDiagnosticMemory(@"explore.open_work");[_librarySearch resignFirstResponder];DGMusicStop();
 NSDictionary *selected=works[index];
 NSDictionary *cached=DGHistoryPhotoCount(selected)?DGCachedGallerySources(DGValue(selected[@"id"])):nil;
 NSDictionary *ready=cached?DGMergeGalleryMotion(selected,cached):selected;
 if(ready!=selected){NSMutableArray *updated=[works mutableCopy];updated[index]=ready;works=updated;}
 CFTimeInterval preparing=CACurrentMediaTime();UIViewController *player=DGMakeWorkPlayer(works,index,_bridge);DGDiagnostic(@"explore.work_prepared",[NSString stringWithFormat:@"records=%lu selected=%ld ms=%.1f lazy=1",(unsigned long)works.count,(long)index,(CACurrentMediaTime()-preparing)*1000]);
 [self continuePlayerFromWorks:works player:player];
 if(!navigation){player.modalPresentationStyle=UIModalPresentationFullScreen;[self presentViewController:player animated:YES completion:nil];return;}
 NSString *identifier=DGValue(works[index][@"id"]);__weak DGExplore *weak=self;
 if(!UIAccessibilityIsReduceMotionEnabled()){
  UIZoomTransitionOptions *options=[UIZoomTransitionOptions new];
  options.dimmingVisualEffect=[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
  __weak UIViewController *weakPlayer=player;
  options.interactiveDismissShouldBegin=^BOOL(UIZoomTransitionInteractionContext *context){
   UIViewController *workPlayer=weakPlayer;
   if(!workPlayer||!DGWorkAllowsReturnGesture(workPlayer))return NO;
   const BOOL rightToLeft=workPlayer.view.effectiveUserInterfaceLayoutDirection==UIUserInterfaceLayoutDirectionRightToLeft;
   const CGFloat edgeDistance=rightToLeft?CGRectGetWidth(workPlayer.view.bounds)-context.location.x:context.location.x;
   const CGFloat inwardSpeed=rightToLeft?-context.velocity.dx:context.velocity.dx;
   return edgeDistance<=36&&inwardSpeed>MAX(25,fabs(context.velocity.dy)*1.4);
  };
  player.preferredTransition=[UIViewControllerTransition zoomWithOptions:options sourceViewProvider:^UIView *(UIZoomTransitionSourceViewProviderContext *context){
   DGExplore *self=weak;if(!self)return nil;
   NSString *current=DGCurrentWorkID(context.zoomedViewController);return [self sourceForReturningWork:current.length?current:identifier];
  }];
  _zoomPlayer=player;
 }
 [navigation pushViewController:player animated:YES];
}
- (void)resolveWorkAtIndex:(NSUInteger)index{
 NSArray *listed=[self listed];if(index>=listed.count)return;NSDictionary *record=listed[index];if(!DGWorkNeedsDetails(record))return;
 if(!_detailRequested)_detailRequested=[NSMutableSet set];NSString *identifier=DGValue(record[@"id"]);if([_detailRequested containsObject:identifier])return;[_detailRequested addObject:identifier];
 NSUInteger generation=_generation;__weak DGExplore *weak=self;
 DGResolveWorkDetails(_bridge,record,NO,^(NSDictionary *result,NSString *error){DGExplore *self=weak;if(!self||generation!=self->_generation)return;
  NSDictionary *detail=Array(result[@"items"]).firstObject;if(error||!detail)return;
  for(NSUInteger i=0;i<self->_records.count;i++)if([identifier isEqualToString:DGValue(self->_records[i][@"id"])]){
    NSDictionary *current=self->_records[i];
    NSMutableDictionary *updated=[detail mutableCopy];
    if(!DGValue(updated[@"musicID"]).length)updated[@"musicID"]=current[@"musicID"]?:@"";
    if(current[@"newInBatch"])updated[@"newInBatch"]=current[@"newInBatch"];
    if([current[@"authorFollowStatusKnown"] boolValue]&&
       (![updated[@"authorFollowStatusKnown"] boolValue]||![current[@"authorFollowStatus"] isEqual:record[@"authorFollowStatus"]])){
     updated[@"authorFollowStatus"]=current[@"authorFollowStatus"];
     updated[@"authorFollowStatusKnown"]=@YES;
    }
    if(current[@"liked"]&&(![updated[@"likedKnown"] boolValue]||![current[@"liked"] isEqual:record[@"liked"]])){
     updated[@"liked"]=current[@"liked"];
     updated[@"likedKnown"]=current[@"likedKnown"];
    }
    self->_records[i]=updated;[self->_history noteRecordAt:i];self->_indexChanges.row(i);break;
  }
  self->_filteredWorks=nil;self->_workCountsChanged=YES;
  if(self.navigationController.topViewController==self&&!self->_table.dragging&&!self->_table.decelerating){self->_workCountsChanged=NO;[self reloadList];}
 });
}
- (UIView *)sourceForReturningWork:(NSString *)identifier{
 if(!identifier.length)return nil;
 UIView *cached=_returnSource;if([_returnSourceID isEqualToString:identifier]&&[cached isKindOfClass:DGGridTile.class]&&[((DGGridTile *)cached).identifier isEqualToString:identifier]&&cached.superview&&!cached.hidden){[(DGGridTile *)cached refreshLiveBadge];return cached;}
 const auto position=_displayList.find(String(identifier));if(!position)return nil;NSUInteger current=*position;
 NSIndexPath *path=[NSIndexPath indexPathForRow:current/[self workColumns] inSection:0];_aligningReturnSource=YES;
 if(path.row>=[_table numberOfRowsInSection:0]){_aligningReturnSource=NO;return nil;}if(![_table.indexPathsForVisibleRows containsObject:path]){[_table scrollToRowAtIndexPath:path atScrollPosition:UITableViewScrollPositionMiddle animated:NO];[_table layoutIfNeeded];}
 DGExploreGridRow *row=(DGExploreGridRow *)[_table cellForRowAtIndexPath:path];_aligningReturnSource=NO;
 DGGridTile *source=[row isKindOfClass:DGExploreGridRow.class]?(DGGridTile *)[row sourceForWork:current]:nil;
 [source refreshLiveBadge];
 _returnSource=source;_returnSourceID=source?identifier.copy:nil;return source;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath{
 [tableView deselectRowAtIndexPath:indexPath animated:NO];
 if(!_displayPeople&&!_displayMusic)return;NSArray *snapshot=_displayRecords?:@[];if(indexPath.row<0||indexPath.row>=(NSInteger)snapshot.count||self.navigationController.transitionCoordinator)return;NSDictionary *record=snapshot[indexPath.row];
 if(_displayPeople)[self.navigationController pushViewController:DGMakeProfile(_bridge,DGValue(record[@"sec"]),DGValue(record[@"nickname"]),@"") animated:YES];
 else{if(!DGValue(record[@"url"]).length){DGToast(self,@"平台未提供该曲目的播放地址");return;}if(!DGMusicToggleCurrent(DGValue(record[@"id"]))){DGMusicSetOwner(self);DGMusicPlayQueue(snapshot,indexPath.row,_bridge,Text(_page.cursor()),_page.hasMore());}[self reloadList];}
}
- (void)tableView:(UITableView *)tableView accessoryButtonTappedForRowWithIndexPath:(NSIndexPath *)path{NSArray *snapshot=_displayRecords?:@[];if(_displayMusic&&path.row>=0&&path.row<(NSInteger)snapshot.count&&!self.navigationController.transitionCoordinator)[self.navigationController pushViewController:DGMakeMusic(_bridge,snapshot[path.row]) animated:YES];}
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath{
 [self scheduleHistoryWindow];
 if(_restoreListPosition||_aligningReturnSource||_pageQueued||self.navigationController.topViewController!=self)return;NSInteger scale=_displayPeople||_displayMusic?1:[self workColumns];
 if(_mode==DGExploreMusic){NSUInteger first=indexPath.row*3;for(NSUInteger i=first;i<MIN(first+3,(_displayRecords?:@[]).count);i++)[self resolveWorkAtIndex:i];}
 const BOOL discovery=_mode==DGExploreSearch&&!_searchFlow.showingResults();
 const BOOL more=discovery?_moreDiscovery:_page.hasMore();
 if(_failed||!more||_loading||(indexPath.row+4)*scale<(NSInteger)_displayRecords.count)return;
 _pageQueued=YES;NSUInteger generation=_generation;__weak DGExplore *weak=self;dispatch_async(dispatch_get_main_queue(),^{DGExplore *self=weak;if(!self)return;self->_pageQueued=NO;if(generation!=self->_generation||self.navigationController.topViewController!=self||self.navigationController.transitionCoordinator)return;[self loadPage];});
}

@end

UIViewController *DGMakeProfile(DGBridge *bridge,NSString *sec,NSString *name,NSString *locate){DGExplore *view=[[DGExplore alloc] initWithBridge:bridge mode:DGExploreProfile];view.sec=sec?:@"";view.displayName=name?:@"";view.locate=locate?:@"";return view;}
UIViewController *DGMakeSearch(DGBridge *bridge){return [[DGExplore alloc] initWithBridge:bridge mode:DGExploreSearch];}
UIViewController *DGMakeMusic(DGBridge *bridge,NSDictionary *music){DGExplore *view=[[DGExplore alloc] initWithBridge:bridge mode:DGExploreMusic];view.music=music?:@{};return view;}
UIViewController *DGMakeFollowing(DGBridge *bridge,NSString *sec,NSString *uid){DGExplore *view=[[DGExplore alloc] initWithBridge:bridge mode:DGExploreFollowing];view.sec=sec?:@"";view.uid=uid?:@"";return view;}
UIViewController *DGMakeResumedExplore(DGBridge *bridge,NSDictionary *state){
 NSInteger mode=Number(state[@"mode"]);if(mode<DGExploreProfile||mode>DGExploreFollowing)return nil;
 DGExplore *view=[[DGExplore alloc]initWithBridge:bridge mode:(DGExploreMode)mode];view.sec=DGValue(state[@"sec"]);view.uid=DGValue(state[@"uid"]);view.displayName=DGValue(state[@"name"]);view.locate=DGValue(state[@"locate"]);view.music=[state[@"music"]isKindOfClass:NSDictionary.class]?state[@"music"]:@{};view.resumeData=state;return view;
}
