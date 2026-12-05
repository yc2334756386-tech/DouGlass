#import "DGComments.h"
#include "ListPolicy.hpp"
#import "DGDiagnostics.h"
#import "DGImageMotion.h"
#import "DGAnimation.h"
#import "DGFeedCache.h"
#import "DGAccountPage.h"
#import "DGCommentUpload.h"
#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>
#include <unordered_map>
#include "InteractionState.hpp"
static char DGCommentStillRequest;
static NSString *const DGReplyDropKey=@"comment.reply.dropdown";
static void DGClearReplyDrop(UITableViewCell *cell) {
    [cell.layer removeAnimationForKey:DGReplyDropKey];
}
static std::size_t DGAppendCommentPage(douglass::CommentList &list, NSDictionary *result,
                                      std::optional<bool> latest=std::nullopt) {
    if(auto native=DGNativeComments(result))return list.appendCommentPage(std::span<const Comment>(*native),latest);
    std::vector<Comment> rows;
    for(id value in Array(result[@"items"])){
        if([value isKindOfClass:NSDictionary.class])rows.push_back(ReadComment(value));
    }
    return list.appendCommentPage(std::move(rows),latest);
}
static void DGCommentImagesVisible(UIView *view,BOOL visible){if([view isKindOfClass:DGImage.class])[(DGImage *)view setListVisible:visible];for(UIView *child in view.subviews)DGCommentImagesVisible(child,visible);}
void DGLoadCommentStill(DGImage *view,NSString *motion){
    if(!view||!motion.length||view.image||objc_getAssociatedObject(view,&DGCommentStillRequest))return;
    static NSCache<NSString *,UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once,^{cache=[NSCache new];cache.countLimit=24;cache.totalCostLimit=12*1024*1024;});
    UIImage *cached=[cache objectForKey:motion];
    if(cached){view.image=cached;return;}
    AVAssetImageGenerator *generator=[[AVAssetImageGenerator alloc]initWithAsset:Asset(motion)];
    generator.appliesPreferredTrackTransform=YES;
    generator.maximumSize=CGSizeMake(960,960);
    view.previewLoading=YES;
    objc_setAssociatedObject(view,&DGCommentStillRequest,generator,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak DGImage *weakView=view;
    __weak AVAssetImageGenerator *weakGenerator=generator;
    void (^publish)(UIImage *)=^(UIImage *still){
        DGImage *target=weakView;
        AVAssetImageGenerator *request=weakGenerator;
        if(!target||!request||objc_getAssociatedObject(target,&DGCommentStillRequest)!=request)return;
        objc_setAssociatedObject(target,&DGCommentStillRequest,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        target.previewLoading=NO;
        if(still){
            target.image=still;
            const auto bitmap=still.CGImage;
            [cache setObject:still forKey:motion cost:CGImageGetBytesPerRow(bitmap)*CGImageGetHeight(bitmap)];
        }else{
            target.accessibilityValue=@"封面暂不可用";
        }
        DGDiagnostic(@"comments.motion.still",still?@"source=frame result=ready":@"source=frame result=unavailable");
    };
    [generator generateCGImagesAsynchronouslyForTimes:@[[NSValue valueWithCMTime:kCMTimeZero]]
        completionHandler:^(CMTime requested,CGImageRef result,CMTime actual,AVAssetImageGeneratorResult status,NSError *error){
        UIImage *still=result?[UIImage imageWithCGImage:result]:nil;
        dispatch_async(dispatch_get_main_queue(),^{publish(still);});
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,8*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        [weakGenerator cancelAllCGImageGeneration];
        publish(nil);
    });
}
void DGConfirmCommentStillSave(UIViewController *host,UIImage *image){
    if(!host||host.presentedViewController)return;
    if(!image){DGToast(host,@"封面还未加载");return;}
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"保存静态图片？" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"确认保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        DGSaveImage(host,image);
    }]];
    [host presentViewController:alert animated:YES completion:nil];
}
static UIImage *DGCommentEmojiPlaceholder(){static UIImage *image;static dispatch_once_t once;dispatch_once(&once,^{image=[[[UIGraphicsImageRenderer alloc]initWithSize:CGSizeMake(21,21)]imageWithActions:^(UIGraphicsImageRendererContext *context){}];});return image;}
static void DGLogCommentMotion(NSDictionary *result, BOOL replies) {
    if(!DGDiagnosticEnabled())return;
    if(result[@"commentStage"]||![result[@"media"] isKindOfClass:NSDictionary.class]){
        NSString *stage=Text(String(result[@"commentStage"]));
        DGDiagnostic(@"comments.motion.request_failed",[NSString stringWithFormat:@"replies=%d stage=%@ attempt=%lld network_ms=%lld status=%lld schema=%@ first_schema=%@ first_stage=%@ retry_stage=%@ rows_type=%@ total=%lld expected=%lld",
            replies,stage.length?stage:@"native",Number(result[@"attempt"]),Number(result[@"networkMs"]),
            Number(result[@"statusCode"]),Text(String(result[@"schema"])),Text(String(result[@"firstSchema"])),
            Text(String(result[@"firstStage"])),Text(String(result[@"retryStage"])),Text(String(result[@"rowsType"])),
            Number(result[@"total"]),Number(result[@"expectedCount"])]);
        return;
    }
    NSDictionary *media=result[@"media"];
    DGDiagnostic(@"comments.motion.sources",[NSString stringWithFormat:@"replies=%d rows=%lld visible=%lu images=%lld video=%lld live=%lld declared=%lld playable=%lld unmatched=%lld parse_errors=%lld network_ms=%lld fields=%@",
        replies,Number(media[@"rows"]),(unsigned long)DGCommentRowCount(result),Number(media[@"images"]),Number(media[@"clipRows"]),
        Number(media[@"liveRows"]),Number(media[@"declared"]),Number(media[@"matched"]),Number(media[@"unmatched"]),
        Number(media[@"parseErrors"]),Number(result[@"networkMs"]),Text(String(media[@"fields"]))]);
}

@interface DGCommentImage : DGImage
@property(nonatomic, copy) NSString *sourceURL;
@property(nonatomic, copy) NSString *stillMotionURL;
@property(nonatomic, copy) dispatch_block_t layoutChanged;
- (void)configureSize:(CGSize)size maximum:(CGSize)maximum;
- (void)availableWidth:(CGFloat)width;
@end
@implementation DGCommentImage {
    NSLayoutConstraint *_mediaWidth,*_mediaHeight;
    CGSize _mediaSize,_mediaMaximum;
    CGFloat _availableWidth;
}
- (void)configureSize:(CGSize)size maximum:(CGSize)maximum {
    _mediaSize=size;_mediaMaximum=maximum;
    _mediaWidth=[self.widthAnchor constraintEqualToConstant:maximum.width];
    _mediaWidth.priority=999;
    _mediaHeight=[self.heightAnchor constraintEqualToConstant:maximum.height];
    _mediaHeight.priority=999;
    [NSLayoutConstraint activateConstraints:@[_mediaWidth,_mediaHeight]];
    [self updateMediaSize:NO];
}
- (void)setImage:(UIImage *)image {
    [super setImage:image];
    if(image)_mediaSize=image.size;
    [self updateMediaSize:YES];
}
- (void)availableWidth:(CGFloat)width {
    if(width<=0||fabs(width-_availableWidth)<.5)return;
    _availableWidth=width;
    [self updateMediaSize:YES];
}
- (void)updateMediaSize:(BOOL)notify {
    if(!_mediaWidth)return;
    const auto fitted=douglass::commentMediaSize(_mediaSize.width,_mediaSize.height,
        _availableWidth>0?MIN(_availableWidth,_mediaMaximum.width):_mediaMaximum.width,_mediaMaximum.height);
    if(fabs(_mediaWidth.constant-fitted.width)<.5&&fabs(_mediaHeight.constant-fitted.height)<.5)return;
    _mediaWidth.constant=fitted.width;_mediaHeight.constant=fitted.height;
    [self invalidateIntrinsicContentSize];
    if(notify&&self.layoutChanged)self.layoutChanged();
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if(self.window&&self.stillMotionURL.length)DGLoadCommentStill(self,self.stillMotionURL);
    if(!self.window){
        AVAssetImageGenerator *generator=objc_getAssociatedObject(self,&DGCommentStillRequest);
        if(generator){
            objc_setAssociatedObject(self,&DGCommentStillRequest,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [generator cancelAllCGImageGeneration];
            self.previewLoading=NO;
        }
    }
}
@end

// Keep the text's attachment geometry fixed while each emoji loads independently.
// Updating a bitmap never replaces the label text or changes the comment height.
@interface DGCommentText:UILabel
@property(nonatomic,copy) void (^openImageAction)(NSString *,UIImageView *);
@property(nonatomic,copy) void (^saveImageAction)(DGCommentImage *);
@property(nonatomic,copy) void (^openMentionAction)(NSDictionary *);
- (void)displayText:(NSString *)plain emojis:(NSArray<NSDictionary *> *)emojis;
- (void)displayText:(NSString *)plain emojis:(NSArray<NSDictionary *> *)emojis mentions:(NSArray<NSDictionary *> *)mentions;
@end
@implementation DGCommentText{
    NSMutableArray<DGCommentImage *> *_emojiImages;NSMutableArray<NSNumber *> *_emojiPositions;
    NSTextStorage *_storage;NSLayoutManager *_layout;NSTextContainer *_container;
    UITapGestureRecognizer *_mentionTap;
}
- (void)displayText:(NSString *)plain emojis:(NSArray<NSDictionary *> *)emojis{
    [self displayText:plain emojis:emojis mentions:@[]];
}
- (void)displayText:(NSString *)plain emojis:(NSArray<NSDictionary *> *)emojis mentions:(NSArray<NSDictionary *> *)mentions{
    for(DGCommentImage *image in _emojiImages){[image remote:@""];[image removeFromSuperview];}
    _emojiImages=[NSMutableArray array];_emojiPositions=[NSMutableArray array];
    if(!plain.length&&emojis.count){NSMutableString *names=[NSMutableString string];for(NSDictionary *emoji in emojis)[names appendString:emoji[@"name"]?:@""];plain=names;}
    NSMutableAttributedString *text=[[NSMutableAttributedString alloc]initWithString:plain?:@"" attributes:@{NSFontAttributeName:self.font,NSForegroundColorAttributeName:self.textColor}];
    for(NSDictionary *mention in mentions){
        NSRange range=[mention[@"range"] rangeValue];
        if(range.length&&range.location<text.length&&range.length<=text.length-range.location)
            [text addAttributes:@{@"DGCommentMention":mention,NSForegroundColorAttributeName:UIColor.systemBlueColor} range:range];
    }
    if(mentions.count&&!_mentionTap){
        _mentionTap=[[UITapGestureRecognizer alloc]initWithTarget:self action:@selector(openMention:)];
        _mentionTap.cancelsTouchesInView=NO;
        [self addGestureRecognizer:_mentionTap];
    }
    _mentionTap.enabled=mentions.count>0;
    for(NSDictionary *emoji in emojis){NSString *name=emoji[@"name"],*url=emoji[@"url"];if(!name.length||!url.length)continue;NSUInteger start=0;
        while(start<text.length){NSRange range=[text.string rangeOfString:name options:0 range:NSMakeRange(start,text.length-start)];if(range.location==NSNotFound)break;
            NSTextAttachment *attachment=[NSTextAttachment new];
            attachment.image=DGCommentEmojiPlaceholder();
            attachment.bounds=CGRectMake(0,-4,21,21);
            NSMutableAttributedString *slot=[[NSAttributedString attributedStringWithAttachment:attachment]mutableCopy];
            [slot addAttributes:@{NSFontAttributeName:self.font,@"DGCommentEmojiURL":url} range:NSMakeRange(0,slot.length)];
            [text replaceCharactersInRange:range withAttributedString:slot];
            start=range.location+1;
        }
    }
    self.attributedText=text;self.accessibilityLabel=plain;
    [text enumerateAttribute:NSAttachmentAttributeName inRange:NSMakeRange(0,text.length) options:0 usingBlock:^(id value,NSRange range,BOOL *stop){
        NSString *url=[text attribute:@"DGCommentEmojiURL" atIndex:range.location effectiveRange:NULL];if(!value||!url.length)return;
        DGCommentImage *image=[DGCommentImage new];image.sourceURL=url;image.animatedPlayback=YES;image.maximumPixelSize=64;image.contentMode=UIViewContentModeScaleAspectFit;image.showsLoadingIndicator=YES;image.userInteractionEnabled=YES;image.isAccessibilityElement=YES;image.accessibilityLabel=@"评论表情，轻点查看，长按保存";image.accessibilityTraits=UIAccessibilityTraitImage|UIAccessibilityTraitButton;
        [image addGestureRecognizer:[[UITapGestureRecognizer alloc]initWithTarget:self action:@selector(openEmoji:)]];[image addGestureRecognizer:[[UILongPressGestureRecognizer alloc]initWithTarget:self action:@selector(saveEmoji:)]];
        [self addSubview:image];[self->_emojiImages addObject:image];[self->_emojiPositions addObject:@(range.location)];[image remote:url];
    }];
    if(_emojiImages.count||mentions.count){
        _storage=[[NSTextStorage alloc]initWithAttributedString:text];
        _layout=[NSLayoutManager new];
        [_storage addLayoutManager:_layout];
        _container=[[NSTextContainer alloc]initWithSize:CGSizeZero];
        _container.lineFragmentPadding=0;
        _container.lineBreakMode=NSLineBreakByWordWrapping;
        [_layout addTextContainer:_container];
    }else{_storage=nil;_layout=nil;_container=nil;}
    [self invalidateIntrinsicContentSize];
    [self setNeedsLayout];
    [self setNeedsDisplay];
}
- (void)openMention:(UITapGestureRecognizer *)gesture {
    if(!_layout||!_storage.length||!self.openMentionAction)return;
    [self layoutHeightAtWidth:self.bounds.size.width];
    CGPoint point=[gesture locationInView:self];
    if(!CGRectContainsPoint([_layout usedRectForTextContainer:_container],point))return;
    NSUInteger glyph=[_layout glyphIndexForPoint:point inTextContainer:_container fractionOfDistanceThroughGlyph:nil];
    if(glyph>=_layout.numberOfGlyphs)return;
    const CGRect bounds=[_layout boundingRectForGlyphRange:NSMakeRange(glyph,1) inTextContainer:_container];
    if(!CGRectContainsPoint(bounds,point))return;
    NSUInteger character=[_layout characterIndexForGlyphAtIndex:glyph];
    NSDictionary *mention=[_storage attribute:@"DGCommentMention" atIndex:character effectiveRange:NULL];
    if(mention)self.openMentionAction(mention);
}
- (CGFloat)layoutHeightAtWidth:(CGFloat)width {
    const CGSize size=CGSizeMake(MAX(1,width),CGFLOAT_MAX);
    if(!CGSizeEqualToSize(_container.size,size))_container.size=size;
    [_layout ensureLayoutForTextContainer:_container];
    return ceil(MAX(self.font.lineHeight,CGRectGetMaxY([_layout usedRectForTextContainer:_container])));
}
- (CGSize)intrinsicContentSize {
    if(!_layout)return [super intrinsicContentSize];
    CGFloat width=self.preferredMaxLayoutWidth;
    if(width<1)width=MAX(1,self.bounds.size.width);
    return CGSizeMake(UIViewNoIntrinsicMetric,[self layoutHeightAtWidth:width]);
}
- (void)drawTextInRect:(CGRect)rect {
    if(!_layout){[super drawTextInRect:rect];return;}
    [self layoutHeightAtWidth:self.bounds.size.width];
    NSRange glyphs=[_layout glyphRangeForTextContainer:_container];
    [_layout drawGlyphsForGlyphRange:glyphs atPoint:CGPointZero];
}
- (void)layoutSubviews{
    [super layoutSubviews];if(!_emojiImages.count)return;
    [self layoutHeightAtWidth:self.bounds.size.width];
    for(NSUInteger index=0;index<_emojiImages.count;++index){
        NSUInteger character=_emojiPositions[index].unsignedIntegerValue;
        NSRange glyph=[_layout glyphRangeForCharacterRange:NSMakeRange(character,1) actualCharacterRange:NULL];
        CGRect line=[_layout lineFragmentRectForGlyphAtIndex:glyph.location effectiveRange:NULL];
        CGPoint baseline=[_layout locationForGlyphAtIndex:glyph.location];
        NSTextAttachment *attachment=[_storage attribute:NSAttachmentAttributeName atIndex:character effectiveRange:NULL];
        CGRect bounds=attachment.bounds;
        _emojiImages[index].frame=CGRectMake(line.origin.x+baseline.x+bounds.origin.x,
            line.origin.y+baseline.y-CGRectGetMaxY(bounds),bounds.size.width,bounds.size.height);
    }
}
- (void)openEmoji:(UITapGestureRecognizer *)gesture{DGCommentImage *image=(DGCommentImage *)gesture.view;if(self.openImageAction)self.openImageAction(image.sourceURL,image);}
- (void)saveEmoji:(UILongPressGestureRecognizer *)gesture{if(gesture.state!=UIGestureRecognizerStateBegan)return;DGHaptic();if(self.saveImageAction)self.saveImageAction((DGCommentImage *)gesture.view);}
@end

static UIColor *DGReplyLinkColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits){
        if(traits.userInterfaceStyle==UIUserInterfaceStyleDark)return [UIColor colorWithRed:.70 green:.91 blue:.94 alpha:1];
        return [UIColor colorWithRed:.15 green:.33 blue:.42 alpha:1];
    }];
}
@interface DGCommentCell : UITableViewCell<UIGestureRecognizerDelegate>
@property(nonatomic,copy) void (^replyAction)(void);
@property(nonatomic,copy) void (^profileAction)(void);
@property(nonatomic,copy) void (^mentionAction)(NSDictionary *);
@property(nonatomic,copy) void (^openImageAction)(NSString *,UIImageView *);
@property(nonatomic,copy) void (^saveImageAction)(DGCommentImage *);
@property(nonatomic,copy) void (^copyAction)(NSString *);
@property(nonatomic,copy) dispatch_block_t mediaLayoutAction;
- (void)display:(const Comment &)comment nested:(BOOL)nested expanded:(BOOL)expanded loading:(BOOL)loading workAuthor:(BOOL)workAuthor;
- (void)setThreadConnectionAbove:(BOOL)above below:(BOOL)below depth:(NSUInteger)depth;
- (void)displayMentions:(NSArray<NSDictionary *> *)mentions;
- (void)setWorkAuthor:(BOOL)workAuthor;
- (void)setAuthorReplied:(BOOL)authorReplied;
- (void)threadExpanded:(BOOL)expanded loading:(BOOL)loading replies:(std::int64_t)replies nested:(BOOL)nested;
- (void)sizeContentForWidth:(CGFloat)width;
@end
@implementation DGCommentCell {
    DGImage *_avatar;
    CAShapeLayer *_threadPath;
    BOOL _lineAbove,_lineBelow;
    NSLayoutConstraint *_avatarTop,*_stackTop,*_stackBottom;
    UILabel *_name,*_authorBadge,*_authorReplyBadge,*_meta;DGCommentText *_body;
    NSArray<NSDictionary *> *_bodyEmojis;
    UIButton *_reply;
    UIActivityIndicatorView *_replySpinner;
    UIStackView *_stack,*_media,*_replyRow;
    NSLayoutConstraint *_leading,*_avatarWidth,*_avatarHeight,*_bodyLeading;
    NSString *_plainText;
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if((self=[super initWithStyle:style reuseIdentifier:identifier])) {
        self.backgroundColor=UIColor.clearColor; self.selectionStyle=UITableViewCellSelectionStyleNone;
        _avatar=[DGImage new]; _avatar.contentMode=UIViewContentModeScaleAspectFill; _avatar.clipsToBounds=YES;
        _avatar.backgroundColor=[UIColor colorWithWhite:1 alpha:.08]; _avatar.userInteractionEnabled=YES;
        [_avatar addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(profile)]];
        _avatar.isAccessibilityElement=YES; _avatar.accessibilityTraits=UIAccessibilityTraitButton;
        _name=Label(12,UIFontWeightSemibold); _name.textColor=UIColor.secondaryLabelColor;
        _name.userInteractionEnabled=YES; [_name addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(profile)]];
        _name.lineBreakMode=NSLineBreakByTruncatingTail;
        _authorBadge=Label(10,UIFontWeightSemibold);
        _authorBadge.text=@"作者";
        _authorBadge.textAlignment=NSTextAlignmentCenter;
        _authorBadge.textColor=UIColor.systemRedColor;
        _authorBadge.backgroundColor=[UIColor.systemRedColor colorWithAlphaComponent:.14];
        _authorBadge.layer.cornerRadius=4;
        _authorBadge.clipsToBounds=YES;
        _authorBadge.isAccessibilityElement=YES;
        _authorBadge.hidden=YES;
        NSLayoutConstraint *badgeWidth=[_authorBadge.widthAnchor constraintEqualToConstant:30];
        badgeWidth.priority=UILayoutPriorityRequired-1;
        badgeWidth.active=YES;
        _authorReplyBadge=Label(10,UIFontWeightSemibold);
        _authorReplyBadge.text=@"作者回复过";
        _authorReplyBadge.textColor=UIColor.systemRedColor;
        _authorReplyBadge.hidden=YES;
        [_authorReplyBadge setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh+1 forAxis:UILayoutConstraintAxisHorizontal];
        UIStackView *nameRow=[[UIStackView alloc]initWithArrangedSubviews:@[_name,_authorBadge,_authorReplyBadge,[UIView new]]];
        nameRow.alignment=UIStackViewAlignmentCenter;
        nameRow.spacing=5;
        _body=[DGCommentText new];_body.font=[UIFont systemFontOfSize:15];_body.textColor=UIColor.labelColor; _body.numberOfLines=0; _body.userInteractionEnabled=YES;
        [_body setContentCompressionResistancePriority:999 forAxis:UILayoutConstraintAxisVertical];
        __weak DGCommentCell *weakSelf=self;_body.openImageAction=^(NSString *url,UIImageView *source){DGCommentCell *cell=weakSelf;if(cell.openImageAction)cell.openImageAction(url,source);};_body.saveImageAction=^(DGCommentImage *image){DGCommentCell *cell=weakSelf;if(cell.saveImageAction)cell.saveImageAction(image);};
        _body.openMentionAction=^(NSDictionary *mention){DGCommentCell *cell=weakSelf;if(cell.mentionAction)cell.mentionAction(mention);};
        UILongPressGestureRecognizer *copy=[[UILongPressGestureRecognizer alloc]initWithTarget:self action:@selector(copyText:)];copy.delegate=self;[_body addGestureRecognizer:copy];
        _meta=Label(11,UIFontWeightRegular); _meta.textColor=UIColor.secondaryLabelColor;
        [_meta setContentCompressionResistancePriority:999 forAxis:UILayoutConstraintAxisVertical];
        _media=[UIStackView new]; _media.axis=UILayoutConstraintAxisVertical; _media.alignment=UIStackViewAlignmentLeading; _media.spacing=8;
        _reply=[UIButton buttonWithType:UIButtonTypeSystem]; _reply.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeft;
        _reply.titleLabel.font=[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
        _reply.tintColor=DGReplyLinkColor();
        [_reply addTarget:self action:@selector(replies) forControlEvents:UIControlEventTouchUpInside];
        _replySpinner=[[UIActivityIndicatorView alloc]initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        _replySpinner.color=_reply.tintColor;
        _replySpinner.hidesWhenStopped=YES;
        _replyRow=[[UIStackView alloc]initWithArrangedSubviews:@[_replySpinner,_reply,[UIView new]]];
        _replyRow.alignment=UIStackViewAlignmentCenter;
        _replyRow.spacing=6;
        _stack=[[UIStackView alloc] initWithArrangedSubviews:@[nameRow,_body,_media,_meta,_replyRow]];
        _stack.axis=UILayoutConstraintAxisVertical; _stack.spacing=7;
        _avatar.translatesAutoresizingMaskIntoConstraints=NO; _stack.translatesAutoresizingMaskIntoConstraints=NO;

        [self.contentView addSubview:_avatar]; [self.contentView addSubview:_stack];
        _leading=[_avatar.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:18];
        _avatarWidth=[_avatar.widthAnchor constraintEqualToConstant:36]; _avatarHeight=[_avatar.heightAnchor constraintEqualToConstant:36];
        _bodyLeading=[_stack.leadingAnchor constraintEqualToAnchor:_avatar.trailingAnchor constant:11];
        _avatarTop=[_avatar.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:14];
        _stackTop=[_stack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:14];
        _stackBottom=[_stack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-13];
        [NSLayoutConstraint activateConstraints:@[_leading,_avatarWidth,_avatarHeight,
            _avatarTop,
            _bodyLeading,
            [_stack.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-20],
            _stackTop,_stackBottom]];
    } return self;
}
- (void)clearMedia {
    for(DGCommentImage *view in _media.arrangedSubviews.copy) {
        view.layoutChanged=nil;
        [_media removeArrangedSubview:view];[view removeFromSuperview];
    }
}
- (void)addImage:(NSString *)url motion:(NSString *)motion size:(CGSize)size sticker:(BOOL)sticker {
    if(!url.length)return;
    DGCommentImage *image=[DGCommentImage new];
    image.sourceURL=url;
    image.motionURL=motion;
    image.stillMotionURL=[url isEqualToString:motion]?motion:nil;
    image.animatedPlayback=!motion.length;
    image.showsLoadingIndicator=YES;
    image.maximumPixelSize=640;
    image.translatesAutoresizingMaskIntoConstraints=NO;
    image.contentMode=UIViewContentModeScaleAspectFit; image.clipsToBounds=YES; image.layer.cornerRadius=sticker?0:12;
    image.userInteractionEnabled=YES; image.isAccessibilityElement=YES;
    image.accessibilityTraits=UIAccessibilityTraitButton|UIAccessibilityTraitImage;
    image.accessibilityLabel=sticker?@"表情包，轻点查看，长按保存":@"评论图片，轻点查看，长按保存";
    [image addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openImage:)]];
    [image addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(saveImage:)]];
    [_media addArrangedSubview:image];
    [image configureSize:size maximum:sticker?CGSizeMake(132,132):CGSizeMake(202,176)];
    [image.widthAnchor constraintLessThanOrEqualToAnchor:_media.widthAnchor].active=YES;
    __weak DGCommentCell *weak=self;
    image.layoutChanged=^{
        DGCommentCell *cell=weak;
        if(cell.mediaLayoutAction)cell.mediaLayoutAction();
    };
    if(!image.stillMotionURL.length)[image remote:url];
}
- (void)display:(const Comment &)comment nested:(BOOL)nested expanded:(BOOL)expanded loading:(BOOL)loading workAuthor:(BOOL)workAuthor {
    [_avatar remote:Text(comment.avatar)]; _leading.constant=nested?66:18;
    _avatarWidth.constant=nested?28:36; _avatarHeight.constant=nested?28:36; _avatar.layer.cornerRadius=nested?14:18;
    _avatar.accessibilityLabel=[Text(comment.author) stringByAppendingString:@"的主页"];
    _name.text=Text(comment.author); _plainText=Text(comment.text); _body.hidden=comment.text.empty()&&comment.emoticons.empty();
    [self setWorkAuthor:workAuthor];
    self.clipsToBounds=nested;
    NSMutableArray *emojis=[NSMutableArray array];for(const auto &emoji:comment.emoticons)[emojis addObject:@{@"name":Text(emoji.first),@"url":Text(emoji.second)}];_bodyEmojis=emojis.copy;
    [self clearMedia];
    for(std::size_t index=0;index<comment.images.size();++index){
        NSString *motion=index<comment.imageMotions.size()?Text(comment.imageMotions[index]):nil;
        const auto size=index<comment.imageSizes.size()?comment.imageSizes[index]:std::pair<double,double>{};
        [self addImage:Text(comment.images[index]) motion:motion size:CGSizeMake(size.first,size.second) sticker:NO];
    }
    if(!comment.sticker.empty() && std::find(comment.images.begin(),comment.images.end(),comment.sticker)==comment.images.end())
        [self addImage:Text(comment.sticker) motion:nil size:CGSizeMake(comment.stickerSize.first,comment.stickerSize.second) sticker:YES];
    _media.hidden=_media.arrangedSubviews.count==0;
    static NSDateFormatter *format;
    static dispatch_once_t once;
    dispatch_once(&once,^{format=[NSDateFormatter new];format.dateFormat=@"yyyy-MM-dd HH:mm";});
    NSString *date=comment.timestamp>0?[format stringFromDate:[NSDate dateWithTimeIntervalSince1970:comment.timestamp]]:@"";
    NSMutableArray *parts=[NSMutableArray array]; if(date.length)[parts addObject:date];
    NSString *location=Text(comment.location); if(location.length)[parts addObject:location];
     _meta.text=[parts componentsJoinedByString:@"   "];
    [self threadExpanded:expanded loading:loading replies:comment.replies nested:nested];
}
- (void)displayMentions:(NSArray<NSDictionary *> *)mentions {
    [_body displayText:_plainText emojis:_bodyEmojis mentions:mentions];
}
- (void)setThreadConnectionAbove:(BOOL)above below:(BOOL)below depth:(NSUInteger)depth {
    _lineAbove=above;_lineBelow=below;
    _threadPath.hidden=!above&&!below;
    const BOOL childReply=depth>0;
    if(childReply){
        _leading.constant=104+(MIN(depth,3)-1)*12;
        _avatarWidth.constant=_avatarHeight.constant=22;
        _avatar.layer.cornerRadius=11;
    }
    _bodyLeading.constant=childReply?8:11;
    _avatarTop.constant=_stackTop.constant=childReply?5:14;
    _stackBottom.constant=childReply?-5:-13;
    _stack.spacing=childReply?5:7;
    _name.font=[UIFont systemFontOfSize:childReply?11:12 weight:UIFontWeightSemibold];
    _body.font=[UIFont systemFontOfSize:childReply?13:15];
    _meta.font=[UIFont systemFontOfSize:childReply?10:11];
    [self setNeedsLayout];
}
- (void)setWorkAuthor:(BOOL)workAuthor {
    _authorBadge.hidden=!workAuthor;
}
- (void)setAuthorReplied:(BOOL)authorReplied {
    _authorReplyBadge.hidden=!authorReplied;
}
- (void)threadExpanded:(BOOL)expanded loading:(BOOL)loading replies:(std::int64_t)replies nested:(BOOL)nested {
    _replyRow.hidden=nested||replies<=0;
    NSString *replyText=expanded?@"收起回复 ︿":[NSString stringWithFormat:@"展开 %@ 条回复 ﹀",Text(douglass::compact(replies))];
    if(!_replyRow.hidden&&loading&&expanded){
        replyText=@"正在加载回复…";
        [_replySpinner startAnimating];
    }else [_replySpinner stopAnimating];
    [_reply setTitle:replyText forState:UIControlStateNormal];
}
- (void)layoutSubviews {
    [self sizeContentForWidth:self.bounds.size.width];
    [super layoutSubviews];
    const CGRect avatar=_avatar.frame;
    const CGFloat start=_lineAbove?0:CGRectGetMaxY(avatar);
    const CGFloat end=_lineBelow?CGRectGetHeight(self.contentView.bounds):CGRectGetMidY(avatar);
    if(_lineAbove||_lineBelow){
        const CGFloat center=80;
        if(!_threadPath){
            _threadPath=[CAShapeLayer layer];_threadPath.lineWidth=1.5;
            _threadPath.fillColor=nil;_threadPath.lineCap=kCALineCapRound;
            [self.contentView.layer insertSublayer:_threadPath atIndex:0];
        }
        UIBezierPath *path=[UIBezierPath bezierPath];
        [path moveToPoint:CGPointMake(center,start)];[path addLineToPoint:CGPointMake(center,end)];
        if(CGRectGetMinX(avatar)>center){
            [path moveToPoint:CGPointMake(center,CGRectGetMidY(avatar))];
            [path addLineToPoint:CGPointMake(CGRectGetMinX(avatar),CGRectGetMidY(avatar))];
        }
        [CATransaction begin];[CATransaction setDisableActions:YES];
        _threadPath.frame=self.contentView.bounds;
        _threadPath.strokeColor=[UIColor.separatorColor resolvedColorWithTraitCollection:self.traitCollection].CGColor;
        _threadPath.path=path.CGPath;[CATransaction commit];
    }
    _threadPath.hidden=!_lineAbove&&!_lineBelow;
}
- (void)sizeContentForWidth:(CGFloat)width {
    CGFloat bodyWidth=width-_leading.constant-_avatarWidth.constant-_bodyLeading.constant-20;
    if(bodyWidth<1)return;
    if(fabs(_body.preferredMaxLayoutWidth-bodyWidth)>.5){
        _body.preferredMaxLayoutWidth=bodyWidth;
        [_body invalidateIntrinsicContentSize];
        [_body setNeedsDisplay];
    }
    for(DGCommentImage *image in _media.arrangedSubviews)[image availableWidth:bodyWidth];
}
- (void)profile { if(self.profileAction)self.profileAction(); }
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch{for(UIView *view=touch.view;view&&view!=_body;view=view.superview)if([view isKindOfClass:DGCommentImage.class])return NO;return YES;}
- (void)replies { if(self.replyAction)self.replyAction(); }
- (void)openImage:(UITapGestureRecognizer *)gesture {
    DGCommentImage *image=(DGCommentImage *)gesture.view; if(self.openImageAction)self.openImageAction(image.sourceURL,image);
}
- (void)saveImage:(UILongPressGestureRecognizer *)gesture {
    if(gesture.state!=UIGestureRecognizerStateBegan)return;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    if(self.saveImageAction)self.saveImageAction((DGCommentImage *)gesture.view);
}
- (void)copyText:(UILongPressGestureRecognizer *)gesture {
    if(gesture.state!=UIGestureRecognizerStateBegan||!_body.text.length)return;
    if(self.copyAction)self.copyAction(_plainText);
}
- (void)prepareForReuse {
    [super prepareForReuse];
    DGClearReplyDrop(self);
    [_replySpinner stopAnimating];
    _authorReplyBadge.hidden=YES;
    self.mediaLayoutAction=nil;self.copyAction=nil;self.replyAction=nil; self.profileAction=nil;self.mentionAction=nil; self.openImageAction=nil; self.saveImageAction=nil;[_body displayText:@"" emojis:@[]]; [self clearMedia];
}
@end

@interface DGReplyFooterCell : UITableViewCell
@property(nonatomic,copy) void (^loadAction)(void);
@property(nonatomic,copy) void (^collapseAction)(void);
- (void)loading:(BOOL)loading more:(BOOL)more error:(BOOL)error count:(NSUInteger)count;
@end
@implementation DGReplyFooterCell {
    UIButton *_load,*_collapse;
    UIActivityIndicatorView *_spinner;
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if((self=[super initWithStyle:style reuseIdentifier:identifier])) {
        self.backgroundColor=UIColor.clearColor; self.selectionStyle=UITableViewCellSelectionStyleNone;
        _load=[UIButton buttonWithType:UIButtonTypeSystem]; _load.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeft;
        _load.titleLabel.font=[UIFont systemFontOfSize:12 weight:UIFontWeightMedium]; _load.tintColor=DGReplyLinkColor();
        _spinner=[[UIActivityIndicatorView alloc]initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        _spinner.hidesWhenStopped=YES;_spinner.userInteractionEnabled=NO;
        _spinner.frame=CGRectMake(0,2,26,26);[_load addSubview:_spinner];
        [_load addTarget:self action:@selector(load) forControlEvents:UIControlEventTouchUpInside];
        _collapse=[UIButton buttonWithType:UIButtonTypeSystem]; [_collapse setTitle:@"收起 ︿" forState:UIControlStateNormal];
        _collapse.titleLabel.font=[UIFont systemFontOfSize:12 weight:UIFontWeightMedium]; _collapse.tintColor=UIColor.secondaryLabelColor;
        [_collapse addTarget:self action:@selector(collapse) forControlEvents:UIControlEventTouchUpInside];
        _load.translatesAutoresizingMaskIntoConstraints=NO; _collapse.translatesAutoresizingMaskIntoConstraints=NO;
        [self.contentView addSubview:_load]; [self.contentView addSubview:_collapse];
        [NSLayoutConstraint activateConstraints:@[
            [_load.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:105],
            [_load.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:2],
            [_load.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-11],
            [_load.heightAnchor constraintGreaterThanOrEqualToConstant:30],
            [_load.trailingAnchor constraintLessThanOrEqualToAnchor:_collapse.leadingAnchor constant:-8],
            [_collapse.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-20],
            [_collapse.centerYAnchor constraintEqualToAnchor:_load.centerYAnchor],[_collapse.widthAnchor constraintEqualToConstant:56]]];
    } return self;
}
- (void)loading:(BOOL)loading more:(BOOL)more error:(BOOL)error count:(NSUInteger)count {
    NSString *title=loading?@"":error?@"加载失败，轻点重试":more?@"继续展开回复 ﹀":count?@"已显示全部回复":@"暂无可显示的回复";
    if(loading)[_spinner startAnimating];else [_spinner stopAnimating];
    [_load setTitle:title forState:UIControlStateNormal]; _load.enabled=!loading&&(more||error);
}
- (void)load { if(self.loadAction)self.loadAction(); }
- (void)collapse { if(self.collapseAction)self.collapseAction(); }
- (void)prepareForReuse {
    [super prepareForReuse];
    DGClearReplyDrop(self);
    self.loadAction=nil;
    self.collapseAction=nil;
}
@end

namespace {
struct DGReplyRow {
    std::size_t item,depth;
    bool connectedAbove,connectedBelow;
    bool operator==(const DGReplyRow &) const = default;
};
struct DGReplyState {
    douglass::CommentList items;
    std::vector<DGReplyRow> rows;
    bool regrouped=false;
    std::unordered_set<std::string> authorReplyTargets;
    douglass::CursorPage page;
    bool expanded=false,loading=false,loaded=false,failed=false;

    const Comment &atRow(std::size_t row) const { return items[rows[row-1].item]; }
    std::optional<std::size_t> rowOf(const std::string &id) const {
        const auto item=items.indexOf(id);
        if(!item)return std::nullopt;
        for(std::size_t row=0;row<rows.size();++row)if(rows[row].item==*item)return row+1;
        return std::nullopt;
    }
    void arrange(const std::string &parent) {
        const std::size_t count=items.size();
        std::vector<std::vector<std::size_t>> children(count);
        std::vector<std::size_t> roots;
        for(std::size_t index=0;index<count;++index){
            const auto &target=items[index].replyToID;
            const auto ancestor=target.empty()||target==parent?std::nullopt:items.indexOf(target);
            if(ancestor&&*ancestor!=index)children[*ancestor].push_back(index);
            else roots.push_back(index);
        }
        const auto previous=std::move(rows);
        rows.clear();
        rows.reserve(count);
        std::vector<bool> visited(count);
        std::vector<std::pair<std::size_t,std::size_t>> pending;
        const auto append=[&](std::size_t root){
            if(visited[root])return;
            const std::size_t start=rows.size();
            pending.emplace_back(root,0);
            while(!pending.empty()){
                const auto [item,depth]=pending.back();
                pending.pop_back();
                if(visited[item])continue;
                visited[item]=true;
                rows.push_back({item,depth,rows.size()>start,true});
                for(auto child=children[item].rbegin();child!=children[item].rend();++child)
                    pending.emplace_back(*child,depth+1);
            }
            rows.back().connectedBelow=false;
        };
        for(auto root:roots)append(root);
        for(std::size_t index=0;index<count;++index)append(index);
        regrouped=previous.size()>rows.size()||!std::equal(previous.begin(),previous.end(),rows.begin());
    }
}; }

static NSDictionary *DGCommentMentionLink(NSRange range, NSString *name, NSString *sec, NSString *uid) {
    return @{@"range":[NSValue valueWithRange:range],@"name":name?:@"",@"sec":sec?:@"",@"uid":uid?:@""};
}
static NSArray<NSDictionary *> *DGCommentMentionLinks(const Comment &comment) {
    NSString *text=Text(comment.text);
    NSMutableArray *links=[NSMutableArray array];
    NSMutableIndexSet *covered=[NSMutableIndexSet indexSet];
    for(const auto &entry:comment.mentions){
        NSRange range=NSMakeRange(entry.start,entry.end-entry.start);
        if(NSMaxRange(range)>text.length||[text characterAtIndex:range.location]!='@'){
            NSRange points=NSMakeRange(entry.start,entry.end-entry.start);
            NSData *prefix=[text dataUsingEncoding:NSUTF32LittleEndianStringEncoding];
            if(NSMaxRange(points)>prefix.length/4)continue;
            NSData *before=[prefix subdataWithRange:NSMakeRange(0,4*points.location)];
            NSData *token=[prefix subdataWithRange:NSMakeRange(4*points.location,4*points.length)];
            NSString *head=[[NSString alloc]initWithData:before encoding:NSUTF32LittleEndianStringEncoding];
            NSString *word=[[NSString alloc]initWithData:token encoding:NSUTF32LittleEndianStringEncoding];
            range=NSMakeRange(head.length,word.length);
        }
        if(!range.length||NSMaxRange(range)>text.length||[text characterAtIndex:range.location]!='@'||
           [covered intersectsIndexesInRange:range])continue;
        NSString *name=[[text substringWithRange:NSMakeRange(range.location+1,range.length-1)]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if(!name.length)continue;
        [links addObject:DGCommentMentionLink(range,name,Text(entry.sec),Text(entry.uid))];
        [covered addIndexesInRange:range];
    }
    static NSRegularExpression *pattern;
    static dispatch_once_t once;
    dispatch_once(&once,^{pattern=[NSRegularExpression regularExpressionWithPattern:@"(?<![\\p{L}\\p{N}._%+-])@[^\\S\\r\\n]*([\\p{L}\\p{M}\\p{N}_·.-]+)" options:0 error:nil];});
    [pattern enumerateMatchesInString:text options:0 range:NSMakeRange(0,text.length)
        usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop){
        if(links.count>=32){*stop=YES;return;}
        if(!match||[covered intersectsIndexesInRange:match.range])return;
        NSString *name=[text substringWithRange:[match rangeAtIndex:1]];
        [links addObject:DGCommentMentionLink(match.range,name,nil,nil)];
    }];
    return links.copy;
}

@interface DGComments () <UITableViewDataSource,UITableViewDelegate,UIGestureRecognizerDelegate,UITextFieldDelegate,PHPickerViewControllerDelegate>
@end
@implementation DGComments {
    DGBridge *_bridge;
    DGImage *_backdrop;UIVisualEffectView *_backdropBlur;UIView *_backdropShade;
    NSString *_workID,*_parent,*_focusID,*_focusParent,*_highlightID;
    std::string _workAuthorID,_workAuthorUID;
    NSUInteger _focusPages;
    UIView *_closeBackground;
    UIView *_handle,*_separator,*_handleHit;
    UILabel *_titleLabel,*_modeLabel,*_empty,*_sortHint;UISegmentedControl *_sort;
    UIButton *_close,*_footer,*_webRead;
    UITableView *_table;
    NSMutableDictionary<NSString *,NSNumber *> *_rowHeights;CGFloat _heightWidth;
    douglass::CursorPage _page;
    BOOL _loading,_failed,_remembered;CGPoint _savedOffset;
    BOOL _previewOpen,_previewReturning,_previewUserMoved;NSMutableDictionary *_previewUpdates;douglass::ReadingPosition _previewPosition;
    BOOL _mediaLayoutDirty,_mediaLayoutScheduled,_updatingMediaLayout;
    CFTimeInterval _replyRevealUntil;
    NSHashTable<UITableViewCell *> *_replyDropCells;
    UIView *_replyTailOverlay;
    NSUInteger _replyDropRevision;
    UIActivityIndicatorView *_loadSpinner;
    douglass::CommentList _comments;
    std::unordered_map<std::string,DGReplyState> _replyStates;
    UIVisualEffectView *_commentComposer;
    UITextField *_commentInput;
    UIButton *_commentSend;
    UIButton *_commentAlbum;
    UIStackView *_commentChoices;
    NSString *_replyParent,*_replyTarget,*_viewerUID;
    NSMutableSet<NSString *> *_pendingCommentActions;
    NSMutableArray<NSDictionary *> *_draftMentions;
    NSUInteger _mentionRequest;
    BOOL _postingComment,_loadingCommentPhotos;
    NSArray<NSData *> *_commentPhotos;
    NSMutableArray<NSDictionary *> *_uploadedCommentPhotos;
}
- (instancetype)initWithBridge:(DGBridge *)bridge work:(NSString *)work parent:(NSString *)parent {
    if((self=[super init])) { _bridge=bridge; _workID=work.copy; _parent=parent.copy; } return self;
}
- (BOOL)authorRepliedTo:(const Comment &)comment thread:(const DGReplyState *)thread {
    if(thread&&thread->authorReplyTargets.contains(comment.id))return YES;
    for(const auto &preview:comment.replyPreviewAuthors)
        if(douglass::matchesAuthor(preview.first,preview.second,_workAuthorID,_workAuthorUID))return YES;
    return NO;
}
- (void)indexAuthorReply:(const Comment &)reply parent:(const std::string &)parent thread:(DGReplyState &)thread {
    if(!douglass::matchesAuthor(reply.authorID,reply.authorUID,_workAuthorID,_workAuthorUID))return;
    thread.authorReplyTargets.insert(parent);
    if(!reply.replyToID.empty())thread.authorReplyTargets.insert(reply.replyToID);
}
- (void)setWorkAuthorID:(NSString *)sec uid:(NSString *)uid {
    auto authorID=String(sec),authorUID=String(uid);
    if(authorUID=="0")authorUID.clear();
    if(_workAuthorID==authorID&&_workAuthorUID==authorUID)return;
    _workAuthorID=std::move(authorID);
    _workAuthorUID=std::move(authorUID);
    for(auto &[parent,thread]:_replyStates){
        thread.authorReplyTargets.clear();
        for(const auto &reply:thread.items)[self indexAuthorReply:reply parent:parent thread:thread];
    }
    if(!self.isViewLoaded)return;
    for(NSIndexPath *path in _table.indexPathsForVisibleRows){
        if(path.section<0||(std::size_t)path.section>=_comments.size())continue;
        const Comment *comment=&_comments[path.section];
        const auto replies=_replyStates.find(comment->id);
        if(path.row>0){
            if(replies==_replyStates.end()||(std::size_t)path.row>replies->second.rows.size())continue;
            comment=&replies->second.atRow(path.row);
        }
        UITableViewCell *cell=[_table cellForRowAtIndexPath:path];
        if([cell isKindOfClass:DGCommentCell.class]){
            [(DGCommentCell *)cell setWorkAuthor:douglass::matchesAuthor(comment->authorID,comment->authorUID,_workAuthorID,_workAuthorUID)];
            [(DGCommentCell *)cell setAuthorReplied:[self authorRepliedTo:*comment thread:replies==_replyStates.end()?nullptr:&replies->second]];
        }
    }
}
- (void)viewDidLoad {
    [super viewDidLoad];
    _rowHeights=[NSMutableDictionary dictionary];
    _backdrop=[DGImage new];_backdrop.contentMode=UIViewContentModeScaleAspectFill;_backdrop.clipsToBounds=YES;[_backdrop remote:self.coverURL?:@""];[self.view addSubview:_backdrop];
    _backdropBlur=[[UIVisualEffectView alloc]initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];[self.view addSubview:_backdropBlur];_backdropShade=[UIView new];[self updateAppearance];[self.view addSubview:_backdropShade];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(updateAppearance) name:@"DGAppearanceChanged" object:nil];
    self.view.backgroundColor=UIColor.clearColor; self.view.clipsToBounds=YES;
    self.view.layer.cornerRadius=30; self.view.layer.cornerCurve=kCACornerCurveContinuous;
    self.view.layer.maskedCorners=kCALayerMinXMaxYCorner|kCALayerMaxXMaxYCorner;
    _handle=[UIView new]; _handle.backgroundColor=UIColor.tertiaryLabelColor; _handle.layer.cornerRadius=2.5; [self.view addSubview:_handle];
    _handleHit=[UIView new];[self.view addSubview:_handleHit];UIPanGestureRecognizer *drag=[[UIPanGestureRecognizer alloc]initWithTarget:self action:@selector(dragHandle:)];drag.delegate=self;[_handleHit addGestureRecognizer:drag];_handleHit.isAccessibilityElement=YES;_handleHit.accessibilityLabel=@"向下拖动关闭评论";
    _titleLabel=Label(18,UIFontWeightSemibold); _titleLabel.text=_parent.length?@"回复":@"评论"; _titleLabel.textAlignment=NSTextAlignmentCenter; [self.view addSubview:_titleLabel];
    _modeLabel=Label(10,UIFontWeightRegular); _modeLabel.text=@"";_modeLabel.hidden=YES; _modeLabel.textColor=[UIColor colorWithWhite:1 alpha:.5]; [self.view addSubview:_modeLabel];
    _sort=[[UISegmentedControl alloc]initWithItems:@[@"最热",@"最新"]];_sort.selectedSegmentIndex=0;[_sort addTarget:self action:@selector(sortChanged) forControlEvents:UIControlEventValueChanged];[self.view addSubview:_sort];_sort.hidden=_parent.length>0;
    _sortHint=Label(10,UIFontWeightRegular);_sortHint.text=@"后续评论追加，切换排序重排";_sortHint.textColor=UIColor.secondaryLabelColor;[self.view addSubview:_sortHint];_sortHint.hidden=_sort.hidden;
    _webRead=[UIButton buttonWithType:UIButtonTypeSystem];
    [_webRead setTitle:@"从官网读取评论" forState:UIControlStateNormal];
    _webRead.titleLabel.font=[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    [_webRead addTarget:self action:@selector(readOfficialComments) forControlEvents:UIControlEventTouchUpInside];
    _webRead.hidden=YES;[self.view addSubview:_webRead];
    _closeBackground=[UIView new];
    _closeBackground.backgroundColor=UIColor.tertiarySystemFillColor;
    _closeBackground.layer.cornerRadius=20;
    _close=Symbol(@"xmark",self,@selector(close));
    _close.accessibilityLabel=@"关闭评论，继续浏览当前作品";
    [_closeBackground addSubview:_close];[self.view addSubview:_closeBackground];
    _separator=[UIView new]; _separator.backgroundColor=[UIColor colorWithWhite:1 alpha:.10]; [self.view addSubview:_separator];
    _table=[[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain]; _table.backgroundColor=UIColor.clearColor;
    _table.separatorStyle=UITableViewCellSeparatorStyleNone; _table.rowHeight=UITableViewAutomaticDimension; _table.estimatedRowHeight=112;
    _table.estimatedSectionHeaderHeight=0; _table.estimatedSectionFooterHeight=0; _table.sectionHeaderHeight=0; _table.sectionFooterHeight=0;
    _table.sectionHeaderTopPadding=0;
    _table.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentNever; _table.alwaysBounceVertical=YES; _table.showsVerticalScrollIndicator=NO;
    _table.dataSource=self; _table.delegate=self;
    [_table registerClass:DGCommentCell.class forCellReuseIdentifier:@"comment"]; [_table registerClass:DGReplyFooterCell.class forCellReuseIdentifier:@"reply-footer"];
    [self.view addSubview:_table];
    _footer=[UIButton buttonWithType:UIButtonTypeSystem]; _footer.frame=CGRectMake(0,0,320,58);
    _footer.tintColor=UIColor.secondaryLabelColor; _footer.titleLabel.font=[UIFont systemFontOfSize:12];
    [_footer addTarget:self action:@selector(loadMore) forControlEvents:UIControlEventTouchUpInside]; _table.tableFooterView=_footer;
    _loadSpinner=[[UIActivityIndicatorView alloc]initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _loadSpinner.hidesWhenStopped=YES;_loadSpinner.userInteractionEnabled=NO;
    _loadSpinner.center=CGPointMake(_footer.bounds.size.width/2,_footer.bounds.size.height/2);
    _loadSpinner.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin|UIViewAutoresizingFlexibleRightMargin|UIViewAutoresizingFlexibleTopMargin|UIViewAutoresizingFlexibleBottomMargin;
    [_footer addSubview:_loadSpinner];
    _empty=Label(14,UIFontWeightRegular); _empty.textColor=UIColor.secondaryLabelColor; _empty.textAlignment=NSTextAlignmentCenter; _empty.numberOfLines=0;
    _table.backgroundView=_empty; [self loadMore];
    _pendingCommentActions=[NSMutableSet set];
    _draftMentions=[NSMutableArray array];
    if(![DGCurrentFeedScope() isEqualToString:@"anonymous"])_viewerUID=DGCurrentFeedScope();
    _commentComposer=Glass(21);
    _commentInput=[UITextField new];
    _commentInput.font=[UIFont systemFontOfSize:15];
    _commentInput.placeholder=@"发条评论，和大家一起讨论";
    _commentInput.returnKeyType=UIReturnKeySend;
    _commentInput.delegate=self;
    [_commentInput addTarget:self action:@selector(commentTextChanged) forControlEvents:UIControlEventEditingChanged];
    UIButton *mention=Symbol(@"at",self,@selector(beginCommentMention));mention.tag=1;
    UIButton *emoji=Symbol(@"face.smiling",self,@selector(showCommentEmoji));emoji.tag=2;
    _commentSend=Symbol(@"arrow.up.circle.fill",self,@selector(sendComment));_commentSend.tag=3;
    _commentAlbum=Symbol(@"photo",self,@selector(chooseCommentPhotos));_commentAlbum.tag=4;_commentAlbum.accessibilityLabel=@"添加评论图片";
    for(UIView *control in @[_commentInput,mention,emoji,_commentSend,_commentAlbum])[_commentComposer.contentView addSubview:control];
    [self.view addSubview:_commentComposer];
    _commentChoices=[UIStackView new];
    _commentChoices.distribution=UIStackViewDistributionFillEqually;
    _commentChoices.spacing=3;
    DGStyleSurface(_commentChoices,YES,1);
    _commentChoices.layer.cornerRadius=13;
    _commentChoices.hidden=YES;
    [self.view addSubview:_commentChoices];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews]; CGRect b=self.view.bounds; CGFloat width=b.size.width; _backdrop.frame=b;_backdropBlur.frame=b;_backdropShade.frame=b;
    if(fabs(_heightWidth-width)>.5){_heightWidth=width;[_rowHeights removeAllObjects];}
    _handle.frame=CGRectMake((width-50)/2,8,50,5); _titleLabel.frame=CGRectMake(68,24,MAX(0,width-136),30);
    _handleHit.frame=CGRectMake((width-140)/2,0,140,26);
    _modeLabel.frame=CGRectMake(20,35,40,18); _closeBackground.frame=CGRectMake(MAX(0,width-58),22,40,40); _close.frame=_closeBackground.bounds;
    CGFloat header=_parent.length?77:111;_sort.frame=CGRectMake(18,68,130,30);_sortHint.frame=CGRectMake(160,73,MAX(0,width-178),20);
    _webRead.frame=CGRectMake(152,68,MIN(132,MAX(0,width-168)),30);
    _separator.frame=CGRectMake(20,header-4,MAX(0,width-40),.5);
    _table.frame=CGRectMake(0,header,width,MAX(0,b.size.height-header));
    CGFloat bottom=MAX(12,self.view.safeAreaInsets.bottom);
    _commentComposer.hidden=[NSUserDefaults.standardUserDefaults objectForKey:@"douglass.comments.write"]&&
        ![NSUserDefaults.standardUserDefaults boolForKey:@"douglass.comments.write"];
    _commentChoices.hidden=_commentComposer.hidden||!_commentChoices.arrangedSubviews.count;
    if(!_commentComposer.hidden){
        CGFloat y=MIN(b.size.height-bottom,CGRectGetMinY(self.view.keyboardLayoutGuide.layoutFrame))-51;
        _commentComposer.frame=CGRectMake(10,MAX(header,y),MAX(0,width-20),44);
        CGFloat composerWidth=CGRectGetWidth(_commentComposer.bounds);
        _commentInput.frame=CGRectMake(13,0,MAX(0,composerWidth-178),44);
        _commentAlbum.frame=CGRectMake(composerWidth-163,0,38,44);
        for(NSInteger index=1;index<=3;++index)
            [_commentComposer.contentView viewWithTag:index].frame=CGRectMake(composerWidth-125+(index-1)*41,0,41,44);
        _commentChoices.frame=CGRectMake(10,CGRectGetMinY(_commentComposer.frame)-40,composerWidth,36);
        bottom=MAX(bottom,b.size.height-CGRectGetMinY(_commentComposer.frame)+6+(_commentChoices.hidden?0:40));
    }
    _table.contentInset=UIEdgeInsetsMake(0,0,bottom,0);
    if(_previewOpen&&!_previewUserMoved&&!_table.dragging&&!_table.decelerating)[self restorePreviewPosition];
}
- (void)updateAppearance{_backdropShade.backgroundColor=DGCommentBackground();}
- (BOOL)textFieldShouldReturn:(UITextField *)field {[self sendComment];return NO;}
- (void)setCommentChoices:(NSArray<NSDictionary *> *)choices symbol:(BOOL)symbol {
    for(UIView *view in _commentChoices.arrangedSubviews)[view removeFromSuperview];
    for(NSDictionary *choice in choices){
        UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];
        NSString *text=choice[@"name"]?:choice[@"nickname"];
        [button setTitle:text forState:UIControlStateNormal];
        button.titleLabel.lineBreakMode=NSLineBreakByTruncatingTail;
        __weak DGComments *weak=self;
        [button addAction:[UIAction actionWithHandler:^(__kindof UIAction *action){
            DGComments *panel=weak;
            if(!panel)return;
            NSString *draft=panel->_commentInput.text?:@"";
            if(symbol)panel->_commentInput.text=[draft stringByAppendingString:text];
            else{
                NSRange marker=[draft rangeOfString:@"@" options:NSBackwardsSearch];
                if(marker.location==NSNotFound)return;
                NSString *token=[@"@" stringByAppendingString:text];
                panel->_commentInput.text=[[draft substringToIndex:marker.location] stringByAppendingFormat:@"%@ ",token];
                [panel->_draftMentions addObject:@{@"token":token,@"uid":choice[@"uid"]?:@"",@"sec":choice[@"sec"]?:@""}];
            }
            [panel setCommentChoices:@[] symbol:NO];
        }] forControlEvents:UIControlEventTouchUpInside];
        [_commentChoices addArrangedSubview:button];
    }
    _commentChoices.hidden=!choices.count;
    [self.view setNeedsLayout];
}
- (void)beginCommentMention {
    _commentInput.text=[(_commentInput.text?:@"") stringByAppendingString:@"@"];
    [_commentInput becomeFirstResponder];
    [self commentTextChanged];
}
- (void)openOfficialCommentMedia {
    if(_postingComment||self.parentViewController.presentedViewController||
       [_workID rangeOfString:@"^[0-9]{8,24}$" options:NSRegularExpressionSearch].location==NSNotFound)return;
    [self.view endEditing:YES];
    NSString *path=[NSString stringWithFormat:@"/%@/%@",self.photoWork?@"note":@"video",_workID];
    [self.parentViewController presentViewController:DGMakeAccountPage(@"作品评论 · 抖音官网",path,nil) animated:YES completion:nil];
}
- (void)chooseCommentPhotos {
    if(_postingComment||_loadingCommentPhotos)return;
    PHPickerConfiguration *config=[[PHPickerConfiguration alloc]initWithPhotoLibrary:PHPhotoLibrary.sharedPhotoLibrary];
    config.filter=PHPickerFilter.imagesFilter;
    config.selectionLimit=9;
    config.selection=PHPickerConfigurationSelectionOrdered;
    PHPickerViewController *picker=[[PHPickerViewController alloc]initWithConfiguration:config];
    picker.delegate=self;
    [self.view endEditing:YES];
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    if(!results.count)return;
    _loadingCommentPhotos=YES;_commentSend.enabled=NO;
    NSMutableArray *selected=[NSMutableArray arrayWithCapacity:results.count];
    for(PHPickerResult *result in results)[selected addObject:NSNull.null];
    dispatch_group_t group=dispatch_group_create();
    for(NSUInteger index=0;index<results.count;++index){
        dispatch_group_enter(group);
        [results[index].itemProvider loadDataRepresentationForTypeIdentifier:UTTypeImage.identifier completionHandler:^(NSData *data,NSError *error){
            NSData *jpeg=nil;
            CGImageSourceRef source=data?CGImageSourceCreateWithData((__bridge CFDataRef)data,nullptr):nullptr;
            if(source){
                NSDictionary *options=@{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                    (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES,(__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@1600};
                CGImageRef thumbnail=CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)options);
                if(thumbnail){jpeg=UIImageJPEGRepresentation([UIImage imageWithCGImage:thumbnail],.80);CGImageRelease(thumbnail);}
                CFRelease(source);
            }
            dispatch_async(dispatch_get_main_queue(),^{
                if(jpeg.length)selected[index]=jpeg;
                dispatch_group_leave(group);
            });
        }];
    }
    __weak DGComments *weak=self;
    dispatch_group_notify(group,dispatch_get_main_queue(),^{
        DGComments *panel=weak;
        if(!panel)return;
        panel->_loadingCommentPhotos=NO;panel->_commentSend.enabled=YES;
        [selected removeObject:NSNull.null];
        if(!selected.count){DGToast(panel,@"无法读取所选图片");return;}
        panel->_commentPhotos=selected.copy;
        panel->_uploadedCommentPhotos=[NSMutableArray array];
        panel->_commentAlbum.tintColor=UIColor.systemPinkColor;
        panel->_commentAlbum.accessibilityValue=[NSString stringWithFormat:@"已选 %lu 张",(unsigned long)selected.count];
        DGToast(panel,panel->_commentAlbum.accessibilityValue);
    });
}
- (void)uploadCommentPhotosForScope:(NSString *)scope completion:(DGResult)completion {
    if(![scope isEqualToString:DGCurrentFeedScope()]){completion(nil,@"账号已变更");return;}
    if(_uploadedCommentPhotos.count>=_commentPhotos.count){completion(@{@"images":_uploadedCommentPhotos.copy?:@[]},nil);return;}
    __weak DGComments *weak=self;
    DGUploadCommentImage(_bridge,_commentPhotos[_uploadedCommentPhotos.count],^(NSDictionary *image,NSString *error){
        DGComments *panel=weak;
        if(!panel)return;
        if(error||!image){completion(nil,error?:@"图片上传失败");return;}
        if(![scope isEqualToString:DGCurrentFeedScope()]){completion(nil,@"账号已变更");return;}
        [panel->_uploadedCommentPhotos addObject:image];
        [panel uploadCommentPhotosForScope:scope completion:completion];
    });
}
- (void)commentTextChanged {
    NSString *draft=_commentInput.text?:@"";
    const NSUInteger request=++_mentionRequest;
    NSRange at=[draft rangeOfString:@"@" options:NSBackwardsSearch];
    if(at.location==NSNotFound){[self setCommentChoices:@[] symbol:NO];return;}
    NSString *query=[draft substringFromIndex:NSMaxRange(at)];
    if(query.length>32||[query hasSuffix:@" "]){[self setCommentChoices:@[] symbol:NO];return;}
    if(!query.length&&!_viewerUID.length)return;
    __weak DGComments *weak=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,200*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        DGComments *panel=weak;
        if(!panel||request!=panel->_mentionRequest)return;
        NSString *operation=query.length?@"searchUsers":@"following";
        NSDictionary *parameters=query.length?@{@"kw":query,@"cursor":@"0",@"_backgroundSearch":@YES}:
            @{@"uid":panel->_viewerUID?:@"",@"cursor":@"0",@"_backgroundSearch":@YES};
        [panel->_bridge request:operation parameters:parameters completion:^(NSDictionary *result,NSString *error){
            DGComments *self=weak;
            if(!self||request!=self->_mentionRequest||error)return;
            NSMutableArray *candidates=[NSMutableArray array];
            for(NSDictionary *person in Array(result[@"items"])){
                if(String(person[@"nickname"]).empty()||String(person[@"uid"]).empty())continue;
                [candidates addObject:person];
                if(candidates.count==4)break;
            }
            [self setCommentChoices:candidates symbol:NO];
        }];
    });
}
- (void)showCommentEmoji {
    ++_mentionRequest;
    NSMutableArray *choices=[NSMutableArray array];
    for(NSString *emoji in @[@"👍",@"🌹",@"😂",@"👏",@"❤️",@"😊",@"😭",@"🤔"])
        [choices addObject:@{@"name":emoji}];
    [self setCommentChoices:_commentChoices.hidden?choices:@[] symbol:YES];
}
- (void)replyToParent:(NSString *)parent target:(NSString *)target author:(NSString *)author {
    if(_commentComposer.hidden||_postingComment)return;
    _replyParent=parent;_replyTarget=target;
    _commentInput.placeholder=[@"回复 " stringByAppendingString:author?:@""];
    [_commentInput becomeFirstResponder];
}
- (void)sendComment {
    NSString *text=[_commentInput.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if(_commentComposer.hidden||(!text.length&&!_commentPhotos.count)||_postingComment||_loadingCommentPhotos)return;
    _postingComment=YES;_commentSend.enabled=NO;
    NSString *parent=_replyParent?:@"",*target=_replyTarget?:@"";
    NSString *scope=DGCurrentFeedScope();
    NSMutableArray *mentions=[NSMutableArray array];
    for(NSDictionary *mention in _draftMentions){
        NSRange range=[text rangeOfString:mention[@"token"]];
        if(range.location!=NSNotFound)[mentions addObject:@{
            @"start":@(range.location),@"end":@(NSMaxRange(range)),@"type":@0,
            @"user_id":mention[@"uid"],@"sec_uid":mention[@"sec"]
        }];
    }
    __weak DGComments *weak=self;
    DGResult publishedResult=^(NSDictionary *result,NSString *error){
        DGComments *self=weak;
        if(!self)return;
        self->_postingComment=NO;self->_commentSend.enabled=YES;
        if(![scope isEqualToString:DGCurrentFeedScope()])return;
        auto published=DGNativeComments(result);
        if(error||!published||published->empty()){DGToast(self,error?:@"平台未确认发布，请刷新核对");return;}
        if(self->_commentPhotos.count&&Number(result[@"acceptedImages"])!=(long long)self->_commentPhotos.count)
            DGToast(self,@"抖音返回的图片数量与选择不一致，请刷新核对");
        self->_commentPhotos=nil;self->_uploadedCommentPhotos=nil;
        self->_commentAlbum.tintColor=UIColor.labelColor;self->_commentAlbum.accessibilityValue=nil;
        [self.view endEditing:YES];
        if([[self->_commentInput.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] isEqualToString:text]){
            self->_commentInput.text=@"";[self->_draftMentions removeAllObjects];
            self->_replyParent=nil;self->_replyTarget=nil;self->_commentInput.placeholder=@"发条评论，和大家一起讨论";
        }
        [self setCommentChoices:@[] symbol:NO];
        NSString *identifier=Text(published->front().id);
        if(parent.length){
            auto &thread=self->_replyStates[String(parent)];
            thread.items.appendCommentPage(std::span<const Comment>(*published));
            thread.expanded=true;thread.arrange(String(parent));
            [self reloadThread:parent];
        }else{
            self->_comments.appendCommentPage(std::span<const Comment>(*published));
            [self->_table reloadData];
        }
        [self focusComment:identifier parent:parent.length?parent:nil];
    };
    [self uploadCommentPhotosForScope:scope completion:^(NSDictionary *upload,NSString *error){
        DGComments *panel=weak;
        if(!panel)return;
        if(error){publishedResult(nil,error);return;}
        [panel->_bridge request:@"commentPublish" parameters:@{
            @"id":panel->_workID,@"text":text,@"parent":parent,@"target":target,@"mentions":mentions,@"images":upload[@"images"]?:@[]
        } completion:publishedResult];
    }];
}
- (void)close {
    [self.view endEditing:YES];
    if(self.closeAction)self.closeAction();
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture{if(![gesture isKindOfClass:UIPanGestureRecognizer.class])return YES;CGPoint velocity=[(UIPanGestureRecognizer *)gesture velocityInView:self.view];return velocity.y>0&&velocity.y>fabs(velocity.x);}
- (void)dragHandle:(UIPanGestureRecognizer *)gesture {
    if(!self.dragAction)return;
    UIView *scene=self.view.superview.superview;
    CGFloat distance=MAX(0,[gesture translationInView:scene].y);
    switch(gesture.state){
        case UIGestureRecognizerStateBegan: self.dragAction(distance,DGCommentDragBegan);break;
        case UIGestureRecognizerStateChanged: self.dragAction(distance,DGCommentDragChanged);break;
        case UIGestureRecognizerStateEnded:
            self.dragAction(distance,(distance>70||[gesture velocityInView:scene].y>650)?DGCommentDragDismissed:DGCommentDragCancelled);break;
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: self.dragAction(distance,DGCommentDragCancelled);break;
        default: break;
    }
}
- (void)rememberPosition{_savedOffset=_table.contentOffset;_remembered=YES;[_table setContentOffset:_savedOffset animated:NO];}
- (void)restorePosition{if(!_remembered)return;[_table layoutIfNeeded];CGFloat maxY=MAX(-_table.adjustedContentInset.top,_table.contentSize.height-_table.bounds.size.height+_table.adjustedContentInset.bottom);[_table setContentOffset:CGPointMake(0,MAX(-_table.adjustedContentInset.top,MIN(maxY,_savedOffset.y))) animated:NO];}
- (void)capturePreviewPosition{
 NSIndexPath *path=[[_table.indexPathsForVisibleRows sortedArrayUsingSelector:@selector(compare:)]firstObject];std::string parent,row;CGFloat inset=0;
 if(path&&path.section<(NSInteger)_comments.size()){parent=_comments[path.section].id;row=parent;if(path.row>0){auto found=_replyStates.find(parent);if(found!=_replyStates.end())row=(std::size_t)path.row<=found->second.rows.size()?found->second.atRow(path.row).id:"#footer";}inset=_table.contentOffset.y-CGRectGetMinY([_table rectForRowAtIndexPath:path]);}
 _previewPosition.capture(std::move(parent),std::move(row),inset,_table.contentOffset.y);[_table setContentOffset:_table.contentOffset animated:NO];
}
- (void)restorePreviewPosition{
 if(!_previewPosition.valid())return;NSInteger section=[self indexOfComment:Text(_previewPosition.parent())],row=0;BOOL found=section!=NSNotFound;
 if(found&&_previewPosition.row()!=_previewPosition.parent()){
  found=NO;
  auto state=_replyStates.find(_previewPosition.parent());
  if(state!=_replyStates.end()&&state->second.expanded){
   if(_previewPosition.row()=="#footer"){row=state->second.rows.size()+1;found=YES;}
   else if(auto position=state->second.rowOf(_previewPosition.row())){row=*position;found=YES;}
  }
 }
 found=found&&row<[_table numberOfRowsInSection:section];CGFloat y=found?CGRectGetMinY([_table rectForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:section]]):0,minimum=-_table.adjustedContentInset.top,maximum=MAX(minimum,_table.contentSize.height-_table.bounds.size.height+_table.adjustedContentInset.bottom);double target=_previewPosition.offset(y,found,minimum,maximum);if(fabs(target-_table.contentOffset.y)>.5)[_table setContentOffset:CGPointMake(0,target) animated:NO];_savedOffset=_table.contentOffset;_remembered=YES;
}
- (BOOL)deferPreviewUpdate:(NSString *)key action:(dispatch_block_t)action{if(!_previewOpen)return NO;if(!_previewUpdates)_previewUpdates=[NSMutableDictionary dictionary];_previewUpdates[key]=[action copy];return YES;}
- (void)previewClosed{
 if(!_previewUserMoved)[self restorePreviewPosition];
 _previewOpen=NO;_previewReturning=NO;_table.scrollEnabled=YES;
 [self schedulePreviewUpdates];
}
- (void)schedulePreviewUpdates {
 __weak DGComments *weak=self;
 dispatch_async(dispatch_get_main_queue(),^{[weak flushMediaLayout];[weak flushPreviewUpdates];});
}
- (void)mediaLayoutChangedForCell:(DGCommentCell *)cell {
 NSIndexPath *path=[_table indexPathForCell:cell];
 if(!path)return;
 NSString *key=[self heightKey:path];if(key)[_rowHeights removeObjectForKey:key];
 _mediaLayoutDirty=YES;
 if(_mediaLayoutScheduled)return;
 _mediaLayoutScheduled=YES;
 __weak DGComments *weak=self;
 dispatch_async(dispatch_get_main_queue(),^{
  DGComments *panel=weak;if(!panel)return;
  panel->_mediaLayoutScheduled=NO;
  [panel flushMediaLayout];
 });
}
- (void)flushMediaLayout {
 if(!_mediaLayoutDirty||_updatingMediaLayout||_previewOpen||_previewReturning||_table.dragging||_table.decelerating||CACurrentMediaTime()<_replyRevealUntil)return;
 _mediaLayoutDirty=NO;_updatingMediaLayout=YES;
 NSIndexPath *anchor=_table.indexPathsForVisibleRows.firstObject;
 NSString *identifier=anchor&&anchor.section<(NSInteger)_comments.size()?Text(_comments[anchor.section].id):nil;
 const CGFloat inset=anchor?_table.contentOffset.y-CGRectGetMinY([_table rectForRowAtIndexPath:anchor]):0;
 [UIView performWithoutAnimation:^{
  [self->_table beginUpdates];[self->_table endUpdates];[self->_table layoutIfNeeded];
 }];
 const NSInteger section=identifier?[self indexOfComment:identifier]:NSNotFound;
 if(section!=NSNotFound&&anchor.row<[_table numberOfRowsInSection:section]){
  const CGFloat y=CGRectGetMinY([_table rectForRowAtIndexPath:[NSIndexPath indexPathForRow:anchor.row inSection:section]])+inset;
  if(fabs(y-_table.contentOffset.y)>.5)[_table setContentOffset:CGPointMake(0,y) animated:NO];
 }
 if(_remembered)_savedOffset=_table.contentOffset;
 _updatingMediaLayout=NO;
}
- (void)flushPreviewUpdates {
 if(_previewOpen||_previewReturning||_table.dragging||_table.decelerating||!_previewUpdates.count)return;
 NSDictionary *updates=_previewUpdates.copy;
 [_previewUpdates removeAllObjects];
 DGDiagnostic(@"comments.preview.publish",[NSString stringWithFormat:@"responses=%lu",(unsigned long)updates.count]);
 for(NSString *key in [updates.allKeys sortedArrayUsingSelector:@selector(compare:)]){
  dispatch_block_t action=updates[key];action();
 }
}
- (void)dgPreviewWillClose{if(_previewReturning)return;_previewReturning=YES;[self restorePreviewPosition];_table.scrollEnabled=YES;}
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView{if(_previewReturning)_previewUserMoved=YES;[self finishReplyDrop];}
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate{if(!decelerate)[self schedulePreviewUpdates];}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView{[self schedulePreviewUpdates];}
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView{[self schedulePreviewUpdates];}
- (void)openPreview:(NSString *)url source:(UIImageView *)source{
 if(!url.length)return;
 if(_previewOpen&&(!_previewReturning||!DGFinishClosingImagePreview(self)))return;
 [self finishReplyDrop];
 [self capturePreviewPosition];_previewUserMoved=NO;_previewOpen=YES;_table.scrollEnabled=NO;__weak DGComments *weak=self;if(!DGShowImageWithCompletion(self,url,source,^{[weak previewClosed];})){_previewOpen=NO;_table.scrollEnabled=YES;[self flushPreviewUpdates];}
}
- (void)sortLoaded{
    _comments.sort(_sort.selectedSegmentIndex==1);
}
- (void)sortChanged{[self finishReplyDrop];[self sortLoaded];[_table reloadData];[_table setContentOffset:CGPointZero animated:NO];_savedOffset=CGPointZero;}
- (void)focusComment:(NSString *)identifier parent:(NSString *)parent {
 _focusID=identifier.copy;_focusParent=parent.copy;_focusPages=0;
 if(self.isViewLoaded)[self advanceFocus];
}
- (void)finishFocus:(NSIndexPath *)path {
 if(!path){_focusID=nil;_focusParent=nil;DGToast(self,@"作品已打开，暂未定位到这条评论");return;}
 _highlightID=_focusID;_focusID=nil;_focusParent=nil;
 [_table reloadData];[_table layoutIfNeeded];
 if(path.section<[_table numberOfSections]&&path.row<[_table numberOfRowsInSection:path.section])[_table scrollToRowAtIndexPath:path atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
}
- (void)advanceFocus {
 if(!_focusID.length||_loading)return;
 NSInteger section=[self indexOfComment:_focusID];
 if(section!=NSNotFound){[self finishFocus:[NSIndexPath indexPathForRow:0 inSection:section]];return;}
 if(_focusParent.length){
  section=[self indexOfComment:_focusParent];
  if(section!=NSNotFound){
   DGReplyState &state=_replyStates[String(_focusParent)];state.expanded=true;
   if(auto row=state.rowOf(String(_focusID))){[self finishFocus:[NSIndexPath indexPathForRow:*row inSection:section]];return;}
   if(state.loading)return;
   if(state.page.hasMore()&&!state.failed&&_focusPages<16){++_focusPages;[self loadReplies:_focusParent];return;}
   [self finishFocus:nil];return;
  }
 }
 if(_page.hasMore()&&!_failed&&_focusPages<16){++_focusPages;[self loadMore];return;}
 [self finishFocus:nil];
}
- (void)loadMore {
    if(_previewOpen||_previewReturning||_loading||!_page.hasMore())return; _loading=YES; _failed=NO;
    [_footer setTitle:@"" forState:UIControlStateNormal]; _footer.enabled=NO;[_loadSpinner startAnimating];
    if(_comments.empty())_empty.text=@""; NSString *oldCursor=Text(_page.cursor());
    if(DGDiagnosticEnabled())DGDiagnostic(@"comments.motion.request",[NSString stringWithFormat:@"replies=%d first=%d expected=%ld",_parent.length>0,[oldCursor isEqualToString:@"0"],(long)self.expectedCount]);
    __weak DGComments *weakSelf=self;
    [_bridge request:_parent.length?@"replies":@"comments" parameters:@{@"id":_workID,@"parent":_parent?:@"",@"cursor":oldCursor,@"expectedCount":@(self.expectedCount)} completion:^(NSDictionary *result,NSString *error) {
        [weakSelf applyCommentPage:result error:error cursor:oldCursor];
    }];
}
- (void)readOfficialComments {
    if(_loading||_previewOpen||self.parentViewController.presentedViewController||
       [_workID rangeOfString:@"^[0-9]{8,24}$" options:NSRegularExpressionSearch].location==NSNotFound)return;
    __weak DGComments *weak=self;
    UIViewController *page=DGMakeCommentWebPage(_workID,self.photoWork,^(NSDictionary *result){
        DGComments *panel=weak;if(!panel||!panel.parentViewController)return;
        DGDiagnostic(@"comments.motion.official_page",[NSString stringWithFormat:@"rows=%lu",(unsigned long)DGCommentRowCount(result)]);
        [panel applyCommentPage:result error:nil cursor:Text(panel->_page.cursor())];
    });
    DGNavigationController *navigation=[[DGNavigationController alloc]initWithRootViewController:page];
    DGConfigurePageTransition(navigation);
    [self.parentViewController presentViewController:navigation animated:YES completion:nil];
}
- (void)applyCommentPage:(NSDictionary *)result error:(NSString *)error cursor:(NSString *)oldCursor{
    __weak DGComments *weak=self;if([self deferPreviewUpdate:@"comments" action:^{[weak applyCommentPage:result error:error cursor:oldCursor];}])return;
    [_loadSpinner stopAnimating];
    DGLogCommentMotion(result,_parent.length>0);

        if(error) {self->_loading=NO; self->_failed=YES; if(self->_comments.empty())self->_empty.text=error;
            const BOOL missing=[@[@"missing_rows",@"unreadable_rows"] containsObject:result[@"commentStage"]?:@""];
            if(missing&&!self->_parent.length&&self->_comments.empty()){
                self->_webRead.hidden=NO;
                self->_sortHint.hidden=YES;
            }
            [self->_footer setTitle:@"加载失败，轻点重试" forState:UIControlStateNormal]; self->_footer.enabled=YES;[self advanceFocus];return; }
         self->_failed=NO;
         self->_webRead.hidden=YES;
         self->_sortHint.hidden=self->_sort.hidden;
         NSIndexPath *anchor=self->_table.indexPathsForVisibleRows.firstObject;NSString *anchorID=anchor&&anchor.section<(NSInteger)self->_comments.size()?Text(self->_comments[anchor.section].id):@"";CGFloat anchorOffset=anchor?self->_table.contentOffset.y-CGRectGetMinY([self->_table rectForRowAtIndexPath:anchor]):0;
        const auto previousCount=DGAppendCommentPage(self->_comments,result,self->_sort.selectedSegmentIndex==1);
        self->_page.accept(String(result[@"cursor"]),[result[@"more"] boolValue]);
        self->_empty.text=self->_comments.empty()?@"还没有评论":@"";
        long long total=Number(result[@"total"]); self->_titleLabel.text=total>0?[NSString stringWithFormat:@"评论 %@",Text(douglass::compact(total))]:(self->_parent.length?@"回复":@"评论");
        [self->_footer setTitle:self->_page.hasMore()?@"继续加载评论":@"已显示全部评论" forState:UIControlStateNormal]; self->_footer.enabled=self->_page.hasMore();
        if(self->_comments.size()>previousCount){NSIndexSet *sections=[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(previousCount,self->_comments.size()-previousCount)];[UIView performWithoutAnimation:^{if(!previousCount)[self->_table reloadData];else[self->_table insertSections:sections withRowAnimation:UITableViewRowAnimationNone];[self->_table layoutIfNeeded];}];}
        NSInteger section=[self indexOfComment:anchorID];if(section!=NSNotFound&&anchor.row<[self->_table numberOfRowsInSection:section]){NSIndexPath *path=[NSIndexPath indexPathForRow:anchor.row inSection:section];CGFloat y=CGRectGetMinY([self->_table rectForRowAtIndexPath:path])+anchorOffset;if(fabs(y-self->_table.contentOffset.y)>.5)[self->_table setContentOffset:CGPointMake(0,y) animated:NO];if(self->_remembered)self->_savedOffset=self->_table.contentOffset;}
        self->_loading=NO;[self advanceFocus];
}
- (NSInteger)indexOfComment:(NSString *)identifier {
    const auto index=_comments.indexOf(String(identifier));
    return index?(NSInteger)*index:NSNotFound;
}
- (void)finishReplyDrop {
    ++_replyDropRevision;
    for(UITableViewCell *cell in _replyDropCells)DGClearReplyDrop(cell);
    [_replyDropCells removeAllObjects];
    [_replyTailOverlay removeFromSuperview];
    _replyTailOverlay=nil;
    _replyRevealUntil=0;
}
- (void)showReplyDrop:(NSArray<NSIndexPath *> *)inserted tailSnapshot:(UIView *)tail
              oldFrame:(CGRect)oldFrame following:(NSIndexPath *)following {
    if(!inserted.count||!_table.window||_table.dragging||_table.decelerating)return;
    NSIndexPath *first=inserted.firstObject;
    const CGFloat top=CGRectGetMinY([_table rectForRowAtIndexPath:first]);
    if(top<_table.contentOffset.y-.5)return;
    const NSTimeInterval duration=DGDuration(.37);
    const NSUInteger revision=++_replyDropRevision;
    _replyRevealUntil=CACurrentMediaTime()+duration;
    if(!_replyDropCells)_replyDropCells=[NSHashTable weakObjectsHashTable];
    CAMediaTimingFunction *timing=[CAMediaTimingFunction functionWithControlPoints:.20:.10:.25:1];
    __weak DGComments *weak=self;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [CATransaction setCompletionBlock:^{
        DGComments *panel=weak;
        if(!panel||revision!=panel->_replyDropRevision)return;
        [panel finishReplyDrop];
        [panel flushMediaLayout];
    }];
    const CGFloat tailY=following?CGRectGetMinY([_table rectForRowAtIndexPath:following]):top;
    if(tail&&tailY>_table.contentOffset.y+CGRectGetMinY(oldFrame)+.5){
        // Keep following comments visible even if the insertion moves their cells offscreen.
        oldFrame.origin.y+=_table.contentOffset.y;
        oldFrame.origin.x+=_table.contentOffset.x;
        tail.frame=oldFrame;
        tail.userInteractionEnabled=NO;
        tail.accessibilityElementsHidden=YES;
        [_table addSubview:tail];
        _replyTailOverlay=tail;
        CABasicAnimation *push=[CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
        push.fromValue=@0;
        push.toValue=@(tailY-oldFrame.origin.y);
        push.duration=duration;
        push.timingFunction=timing;
        push.fillMode=kCAFillModeForwards;
        push.removedOnCompletion=NO;
        [tail.layer addAnimation:push forKey:DGReplyDropKey];
    }
    for(NSIndexPath *path in _table.indexPathsForVisibleRows){
        UITableViewCell *cell=[_table cellForRowAtIndexPath:path];
        if(!cell)continue;
        const BOOL reply=path.section==first.section&&path.row>=first.row&&path.row<=inserted.lastObject.row;
        if(!reply){
            if(!_replyTailOverlay||path.section<=first.section)continue;
            CABasicAnimation *hold=[CABasicAnimation animationWithKeyPath:@"opacity"];
            hold.fromValue=hold.toValue=@0;
            hold.duration=duration;
            [cell.layer addAnimation:hold forKey:DGReplyDropKey];
            [_replyDropCells addObject:cell];
            continue;
        }
        const CGFloat distance=MAX(0,CGRectGetMinY([_table rectForRowAtIndexPath:path])-top);
        CABasicAnimation *move=[CABasicAnimation animationWithKeyPath:@"position.y"];
        move.additive=YES;
        move.fromValue=@(-MIN(72,distance*.44));
        move.toValue=@0;
        move.duration=duration;
        CABasicAnimation *fade=[CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.fromValue=@0;
        fade.toValue=@1;
        fade.duration=duration;
        CAAnimationGroup *open=[CAAnimationGroup animation];
        open.animations=@[move,fade];
        open.duration=duration;
        open.timingFunction=timing;
        [cell.layer addAnimation:open forKey:DGReplyDropKey];
        [_replyDropCells addObject:cell];
    }
    [CATransaction commit];
}
- (void)reloadThread:(NSString *)identifier { [self reloadThread:identifier anchorKey:nil]; }
- (void)reloadThread:(NSString *)identifier anchorKey:(NSString *)anchorKey {
    NSInteger section=[self indexOfComment:identifier]; if(section==NSNotFound||section>=[_table numberOfSections])return;
    NSIndexPath *anchor=_table.indexPathsForVisibleRows.firstObject;NSString *anchorID=anchor&&anchor.section<(NSInteger)_comments.size()?Text(_comments[anchor.section].id):@"";CGFloat offset=anchor?_table.contentOffset.y-CGRectGetMinY([_table rectForRowAtIndexPath:anchor]):0;
    const NSInteger before=[_table numberOfRowsInSection:section];
    const NSInteger after=[self tableView:_table numberOfRowsInSection:section];
    const Comment &parent=_comments[section];
    auto found=_replyStates.find(parent.id);
    DGReplyState *state=found==_replyStates.end()?nullptr:&found->second;
    DGCommentCell *parentCell=(DGCommentCell *)[_table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:section]];
    [parentCell threadExpanded:state&&state->expanded loading:state&&state->loading&&!state->loaded replies:parent.replies nested:NO];
    [parentCell setAuthorReplied:[self authorRepliedTo:parent thread:state]];
    if(state&&std::exchange(state->regrouped,false)&&state->expanded){
        [self finishReplyDrop];
        [UIView performWithoutAnimation:^{
            [self->_table reloadSections:[NSIndexSet indexSetWithIndex:section] withRowAnimation:UITableViewRowAnimationNone];
            [self->_table layoutIfNeeded];
        }];
        if(anchor&&!_table.dragging&&!_table.decelerating){
            NSInteger row=anchor.row;
            if(anchor.section==section&&anchorKey.length){
                if(auto position=state->rowOf(String(anchorKey)))row=*position;
                else if([anchorKey hasSuffix:@":footer"])row=state->rows.size()+1;
            }
            if(row<[_table numberOfRowsInSection:anchor.section]){
                NSIndexPath *path=[NSIndexPath indexPathForRow:row inSection:anchor.section];
                const CGFloat y=CGRectGetMinY([_table rectForRowAtIndexPath:path])+offset;
                [_table setContentOffset:CGPointMake(0,y) animated:NO];
                if(_remembered)_savedOffset=_table.contentOffset;
            }
        }
        return;
    }
    const auto plan=douglass::planReplyRows(before,after);
    NSMutableArray<NSIndexPath *> *inserted=[NSMutableArray arrayWithCapacity:plan.inserted];
    if(plan.removed||plan.inserted){
        [self finishReplyDrop];
        const BOOL expanding=after>before&&state&&state->expanded&&_table.window&&
            !_table.dragging&&!_table.decelerating&&!UIAccessibilityIsReduceMotionEnabled();
        UIView *tail=nil;
        CGRect oldFrame=CGRectZero;
        NSIndexPath *following=nil;
        if(expanding&&section+1<[_table numberOfSections]){
            following=[NSIndexPath indexPathForRow:0 inSection:section+1];
            CGRect viewport=_table.bounds;
            const CGFloat top=MAX(CGRectGetMinY(viewport),CGRectGetMinY([_table rectForRowAtIndexPath:following]));
            if(top<CGRectGetMaxY(viewport)){
                CGRect area=CGRectMake(CGRectGetMinX(viewport),top,CGRectGetWidth(viewport),CGRectGetMaxY(viewport)-top);
                tail=[_table resizableSnapshotViewFromRect:area afterScreenUpdates:NO withCapInsets:UIEdgeInsetsZero];
                oldFrame=CGRectOffset(area,-viewport.origin.x,-viewport.origin.y);
            }
        }
        NSMutableArray<NSIndexPath *> *removed=[NSMutableArray arrayWithCapacity:plan.removed];
        for(std::size_t index=0;index<plan.removed;++index)
            [removed addObject:[NSIndexPath indexPathForRow:plan.firstChanged+index inSection:section]];
        for(std::size_t index=0;index<plan.inserted;++index)
            [inserted addObject:[NSIndexPath indexPathForRow:plan.firstChanged+index inSection:section]];
        [UIView performWithoutAnimation:^{
            [self->_table beginUpdates];
            if(removed.count)[self->_table deleteRowsAtIndexPaths:removed withRowAnimation:UITableViewRowAnimationNone];
            if(inserted.count)[self->_table insertRowsAtIndexPaths:inserted withRowAnimation:UITableViewRowAnimationNone];
            [self->_table endUpdates];
            [self->_table layoutIfNeeded];
        }];

        BOOL scrolling=_table.dragging||_table.decelerating;
        NSInteger current=[self indexOfComment:anchorID];
        if(!scrolling&&current!=NSNotFound&&anchor.row<[_table numberOfRowsInSection:current]){
            NSIndexPath *path=[NSIndexPath indexPathForRow:anchor.row inSection:current];
            CGFloat y=CGRectGetMinY([_table rectForRowAtIndexPath:path])+offset;
            if(fabs(y-_table.contentOffset.y)>.5)[_table setContentOffset:CGPointMake(0,y) animated:NO];
            if(_remembered)_savedOffset=_table.contentOffset;
        }
        if(expanding)[self showReplyDrop:inserted tailSnapshot:tail oldFrame:oldFrame following:following];
    }
    if(state&&after>1){
        DGReplyFooterCell *footer=(DGReplyFooterCell *)[_table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:after-1 inSection:section]];
        if([footer isKindOfClass:DGReplyFooterCell.class])[footer loading:state->loading more:state->page.hasMore() error:state->failed count:state->items.size()];
    }
    if(state&&state->expanded){
        for(NSIndexPath *path in _table.indexPathsForVisibleRows){
            if(path.section!=section||path.row<1||(std::size_t)path.row>state->rows.size())continue;
            DGCommentCell *cell=(DGCommentCell *)[_table cellForRowAtIndexPath:path];
            [cell setAuthorReplied:[self authorRepliedTo:state->atRow(path.row) thread:state]];
        }
    }
}
- (void)toggleReplies:(NSString *)identifier {
    DGReplyState &state=_replyStates[String(identifier)]; state.expanded=!state.expanded;
    if(state.expanded&&!state.loaded&&!state.loading)[self loadReplies:identifier];else [self reloadThread:identifier];
}
- (void)collapseReplies:(NSString *)identifier {
    auto found=_replyStates.find(String(identifier)); if(found==_replyStates.end())return; found->second.expanded=false; [self reloadThread:identifier];
}
- (void)loadReplies:(NSString *)identifier {
    std::string key=String(identifier); DGReplyState &state=_replyStates[key]; if(state.loading||(!state.page.hasMore()&&!state.failed))return;
    state.loading=true; state.failed=false; state.expanded=true; NSString *cursor=Text(state.page.cursor()); [self reloadThread:identifier];
    __weak DGComments *weakSelf=self;
    [_bridge request:@"replies" parameters:@{@"id":_workID,@"parent":identifier,@"cursor":cursor} completion:^(NSDictionary *result,NSString *error) {
        [weakSelf applyReplyPage:result error:error parent:identifier cursor:cursor];
    }];
}
- (void)applyReplyPage:(NSDictionary *)result error:(NSString *)error parent:(NSString *)identifier cursor:(NSString *)cursor{
    __weak DGComments *weak=self;if([self deferPreviewUpdate:[@"reply:" stringByAppendingString:identifier] action:^{[weak applyReplyPage:result error:error parent:identifier cursor:cursor];}])return;std::string key=String(identifier);
 DGReplyState &state=self->_replyStates[key]; state.loading=false;
        DGLogCommentMotion(result,YES);
        if(error) {state.failed=true;[self reloadThread:identifier];DGToast(self,error);[self advanceFocus];return;}
        state.loaded=true;
         const auto first=DGAppendCommentPage(state.items,result);
         for(std::size_t index=first;index<state.items.size();++index){
             const Comment &reply=state.items[index];
             [self indexAuthorReply:reply parent:key thread:state];
         }
        NSIndexPath *anchor=_table.indexPathsForVisibleRows.firstObject;
        NSString *anchorKey=anchor?[self heightKey:anchor]:nil;
        state.arrange(key);
        state.page.accept(String(result[@"cursor"]),[result[@"more"] boolValue]);
        [self reloadThread:identifier anchorKey:anchorKey];
        [self advanceFocus];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {return(NSInteger)_comments.size();}
- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)path point:(CGPoint)point {
    if(_commentComposer.hidden||path.section<0||path.section>=(NSInteger)_comments.size())return nil;
    const auto &root=_comments[path.section];
    auto thread=_replyStates.find(root.id);
    if(path.row>0&&(thread==_replyStates.end()||path.row>(NSInteger)thread->second.rows.size()))return nil;
    const Comment &row=path.row?thread->second.atRow(path.row):root;
    NSString *parent=Text(root.id),*identifier=Text(row.id),*author=Text(row.author);
    const BOOL nested=path.row>0,liked=row.liked;
    const BOOL mine=_viewerUID.length&&String(_viewerUID)==row.authorUID;
    __weak DGComments *weak=self;
    return [UIContextMenuConfiguration configurationWithIdentifier:identifier previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested){
        UIAction *reply=[UIAction actionWithTitle:@"回复" image:[UIImage systemImageNamed:@"arrowshape.turn.up.left"] identifier:nil handler:^(__kindof UIAction *action){
            [weak replyToParent:parent target:nested?identifier:nil author:author];
        }];
        UIAction *like=[UIAction actionWithTitle:liked?@"取消点赞":@"点赞" image:[UIImage systemImageNamed:liked?@"heart.fill":@"heart"] identifier:nil handler:^(__kindof UIAction *action){
            [weak mutateComment:identifier parent:parent nested:nested delete:NO add:!liked];
        }];
        NSMutableArray *actions=[NSMutableArray arrayWithArray:@[reply,like]];
        if(mine){
            UIAction *remove=[UIAction actionWithTitle:@"删除" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(__kindof UIAction *action){
                DGComments *panel=weak;
                if(!panel)return;
                UIAlertController *confirm=[UIAlertController alertControllerWithTitle:@"删除这条评论？" message:nil preferredStyle:UIAlertControllerStyleAlert];
                [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
                [confirm addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *alert){
                    [weak mutateComment:identifier parent:parent nested:nested delete:YES add:NO];
                }]];
                [panel presentViewController:confirm animated:YES completion:nil];
            }];
            remove.attributes=UIMenuElementAttributesDestructive;
            [actions addObject:remove];
        }
        return [UIMenu menuWithChildren:actions];
    }];
}
- (void)mutateComment:(NSString *)identifier parent:(NSString *)parent nested:(BOOL)nested delete:(BOOL)remove add:(BOOL)add {
    if(!identifier.length||[_pendingCommentActions containsObject:identifier])return;
    [_pendingCommentActions addObject:identifier];
    NSString *scope=DGCurrentFeedScope();
    __weak DGComments *weak=self;
    [_bridge request:remove?@"commentDelete":@"commentLike" parameters:@{@"id":_workID,@"cid":identifier,@"add":@(add)} completion:^(NSDictionary *result,NSString *error){
        DGComments *panel=weak;
        if(!panel)return;
        [panel->_pendingCommentActions removeObject:identifier];
        if(![scope isEqualToString:DGCurrentFeedScope()])return;
        if(error||![result[@"ok"] boolValue]){DGToast(panel,error?:@"平台未确认操作");return;}
        auto thread=panel->_replyStates.find(String(parent));
        if(nested&&thread==panel->_replyStates.end())return;
        auto &list=nested?thread->second.items:panel->_comments;
        if(remove){
            if(!list.erase(String(identifier)))return;
            [panel->_rowHeights removeObjectForKey:identifier];
            if(nested)thread->second.arrange(String(parent));
            else panel->_replyStates.erase(String(parent));
        }else if(!list.setLiked(String(identifier),add))return;
        [panel->_table reloadData];
    }];
}
- (NSString *)heightKey:(NSIndexPath *)path{
 if(path.section<0||(std::size_t)path.section>=_comments.size())return nil;const Comment &parent=_comments[path.section];if(path.row==0)return Text(parent.id);
 auto state=_replyStates.find(parent.id);if(state==_replyStates.end()||path.row<1)return nil;if((std::size_t)path.row<=state->second.rows.size())return Text(state->second.atRow(path.row).id);return [Text(parent.id)stringByAppendingString:@":footer"];
}
- (CGFloat)tableView:(UITableView *)tableView estimatedHeightForRowAtIndexPath:(NSIndexPath *)path{NSString *key=[self heightKey:path];NSNumber *height=key?_rowHeights[key]:nil;return height?height.doubleValue:112;}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if(section<0||(std::size_t)section>=_comments.size())return 0; auto found=_replyStates.find(_comments[section].id);
    return found!=_replyStates.end()&&found->second.expanded&&(!found->second.loading||found->second.loaded)?(NSInteger)found->second.rows.size()+2:1;
}
- (void)openMention:(NSDictionary *)mention {
    NSString *sec=mention[@"sec"],*uid=mention[@"uid"],*name=mention[@"name"];
    if(sec.length){if(self.profileAction)self.profileAction(sec,name);return;}
    if(!name.length)return;
    __weak DGComments *weak=self;
    NSString *query=uid.length?uid:name;
    [_bridge request:@"searchUsers" parameters:@{@"kw":query,@"cursor":@"0",@"_backgroundSearch":@YES}
        completion:^(NSDictionary *response,NSString *error){
        DGComments *panel=weak;
        if(!panel||!panel.viewIfLoaded.window)return;
        NSMutableDictionary<NSString *,NSDictionary *> *matches=[NSMutableDictionary dictionary];
        for(NSDictionary *candidate in Array(response[@"items"])){
            NSString *identifier=Text(String(candidate[@"sec"]));
            NSString *nickname=Text(String(candidate[@"nickname"]));
            NSString *handle=Text(String(candidate[@"handle"]));
            if(!identifier.length)continue;
            if(uid.length&&[uid isEqualToString:Text(String(candidate[@"uid"]))]){
                if(panel.profileAction)panel.profileAction(identifier,nickname);
                return;
            }
            if(!uid.length&&([nickname isEqualToString:name]||[handle isEqualToString:name]))matches[identifier]=candidate;
        }
        if(matches.count==1&&panel.profileAction){
            NSString *identifier=matches.allKeys.firstObject;
            panel.profileAction(identifier,Text(String(matches[identifier][@"nickname"])));
        }else DGToast(panel,matches.count>1?@"有多个同名账号，无法确认主页":error?:@"未找到这位用户的主页");
    }];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    const Comment &parent=_comments[indexPath.section]; NSString *parentID=Text(parent.id);
    auto found=_replyStates.find(parent.id); DGReplyState *state=found==_replyStates.end()?nullptr:&found->second;
    __weak DGComments *weakSelf=self;
    if(indexPath.row>0&&state&&(std::size_t)indexPath.row>state->rows.size()) {
        DGReplyFooterCell *cell=[tableView dequeueReusableCellWithIdentifier:@"reply-footer" forIndexPath:indexPath];
        [cell loading:state->loading more:state->page.hasMore() error:state->failed count:state->items.size()];
        cell.loadAction=^{[weakSelf loadReplies:parentID];}; cell.collapseAction=^{[weakSelf collapseReplies:parentID];}; return cell;
    }
    const Comment &comment=indexPath.row==0?parent:state->atRow(indexPath.row);
    DGCommentCell *cell=[tableView dequeueReusableCellWithIdentifier:@"comment" forIndexPath:indexPath];
    cell.mediaLayoutAction=nil;
    const DGReplyRow *replyRow=indexPath.row>0?&state->rows[indexPath.row-1]:nullptr;
    const BOOL workAuthor=douglass::matchesAuthor(comment.authorID,comment.authorUID,_workAuthorID,_workAuthorUID);
    [cell display:comment nested:indexPath.row>0 expanded:state&&state->expanded loading:state&&state->loading&&!state->loaded workAuthor:workAuthor];
    [cell setThreadConnectionAbove:replyRow&&replyRow->connectedAbove below:replyRow&&replyRow->connectedBelow
        depth:replyRow?replyRow->depth:0];
    [cell displayMentions:DGCommentMentionLinks(comment)];
    cell.mentionAction=^(NSDictionary *mention){[weakSelf openMention:mention];};
    [cell sizeContentForWidth:tableView.bounds.size.width];
    [cell setAuthorReplied:[self authorRepliedTo:comment thread:state]];
    __weak DGCommentCell *weakCell=cell;
    cell.mediaLayoutAction=^{[weakSelf mediaLayoutChangedForCell:weakCell];};
    cell.contentView.backgroundColor=[_highlightID isEqualToString:Text(comment.id)]?[UIColor.systemTealColor colorWithAlphaComponent:.16]:UIColor.clearColor;
    NSString *sec=Text(comment.authorID),*name=Text(comment.author);
    cell.profileAction=^{DGComments *self=weakSelf;if(!self)return;if(!sec.length){DGToast(self,@"平台未提供该用户的主页标识");return;}if(self.profileAction)self.profileAction(sec,name);};
    cell.replyAction=^{[weakSelf toggleReplies:parentID];};
    cell.openImageAction=^(NSString *url,UIImageView *source){[weakSelf openPreview:url source:source];};
    cell.saveImageAction=^(DGCommentImage *image){
        DGComments *self=weakSelf;
        if(!self)return;
        if(image.stillMotionURL.length){DGConfirmCommentStillSave(self,image.image);return;}
        if(self->_commentComposer.hidden){DGConfirmMediaSave(self,image.sourceURL,nil,image.isGIF);return;}
        UIAlertController *menu=[UIAlertController alertControllerWithTitle:@"图片与表情包" message:nil preferredStyle:UIAlertControllerStyleAlert];
        NSString *url=image.sourceURL;
        const BOOL gif=image.isGIF;
        [menu addAction:[UIAlertAction actionWithTitle:@"保存到相册" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            DGConfirmMediaSave(weakSelf,url,nil,gif);
        }]];
        [menu addAction:[UIAlertAction actionWithTitle:@"在官网收藏表情包" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            [weakSelf openOfficialCommentMedia];
        }]];
        [menu addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:menu animated:YES completion:nil];
    };
    cell.copyAction=^(NSString *text){DGComments *self=weakSelf;if(self)DGConfirmTextCopy(self,text,@"复制这条评论？",@"评论已复制");};
    return cell;
}
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    DGCommentImagesVisible(cell,YES);
    NSString *key=[self heightKey:indexPath];if(key&&cell.bounds.size.height>1)_rowHeights[key]=@(cell.bounds.size.height);
    if(self.view.window&&!_failed&&_page.hasMore()&&!_loading&&(std::size_t)(indexPath.section+3)>=_comments.size())[self loadMore];
}
- (void)tableView:(UITableView *)tableView didEndDisplayingCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path{NSIndexPath *current=[tableView indexPathForCell:cell];if(current&&[tableView.indexPathsForVisibleRows containsObject:current])return;if([_replyDropCells containsObject:cell]){DGClearReplyDrop(cell);[_replyDropCells removeObject:cell];}DGCommentImagesVisible(cell,NO);}
- (void)dealloc{[NSNotificationCenter.defaultCenter removeObserver:self];}
@end
