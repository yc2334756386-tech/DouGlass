#import "DGAppearance.h"
#import "DGCommon.h"
#import <objc/runtime.h>
static NSString *const DGLightLevel=@"douglass.appearance.light";
static NSString *const DGDarkLevel=@"douglass.appearance.dark";
static NSString *const DGGlassLevel=@"douglass.appearance.glass";
static NSString *const DGSelectionLevel=@"douglass.appearance.selection";
static NSString *const DGAppearanceMode=@"douglass.appearance";
static constexpr CGFloat DGLightDefault=.50,DGDarkDefault=0,DGGlassDefault=.38,DGSelectionDefault=.50;
static char DGSurfaceKey,DGGlassKey;
CGFloat DGAppearanceLevel(NSString *key,CGFloat fallback){
 id value=[NSUserDefaults.standardUserDefaults objectForKey:key];
 const double level=value?[value doubleValue]:fallback;
 return std::isfinite(level)?std::clamp(level,0.,1.):fallback;
}
UIUserInterfaceStyle DGPreferredStyle(void) {
 switch([NSUserDefaults.standardUserDefaults integerForKey:DGAppearanceMode]){
  case 1:return UIUserInterfaceStyleLight;
  case 2:return UIUserInterfaceStyleUnspecified;
  default:return UIUserInterfaceStyleDark;
 }
}
UIColor *DGSurfaceColor(BOOL card,CGFloat alpha){
 const CGFloat light=DGAppearanceLevel(DGLightLevel,DGLightDefault),dark=DGAppearanceLevel(DGDarkLevel,DGDarkDefault);
 return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits){
  if(traits.userInterfaceStyle==UIUserInterfaceStyleDark)return [UIColor colorWithWhite:dark*.25+(card?.12:0) alpha:alpha];
  const CGFloat base=.60+light*.35+(card?.047:0);
  return [UIColor colorWithRed:base-.006 green:base blue:MIN(1,base+.013) alpha:alpha];
 }];
}
UIColor *DGPageBackground(void){return DGSurfaceColor(NO,1);}
UIColor *DGCardBackground(void){return DGSurfaceColor(YES,1);}
UIColor *DGCommentBackground(void){
 UIColor *page=DGPageBackground();
 return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits){
  UIColor *surface=[page resolvedColorWithTraitCollection:traits];
  return [surface colorWithAlphaComponent:traits.userInterfaceStyle==UIUserInterfaceStyleDark?.28:1];
 }];
}
void DGStyleSurface(UIView *view,BOOL card,CGFloat alpha){
 if(!view)return;
 objc_setAssociatedObject(view,&DGSurfaceKey,@[@(card),@(alpha)],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 view.backgroundColor=DGSurfaceColor(card,alpha);
}
void DGUnstyleSurface(UIView *view){
 if(view)objc_setAssociatedObject(view,&DGSurfaceKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
void DGStyleGlass(UIVisualEffectView *view,BOOL card){
 if(!view)return;
 objc_setAssociatedObject(view,&DGGlassKey,@(card),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 const CGFloat level=DGAppearanceLevel(DGGlassLevel,DGGlassDefault);
 view.contentView.backgroundColor=DGSurfaceColor(YES,card?.28+level*.66:level*.68);
}
void DGUnstyleGlass(UIVisualEffectView *view){
 objc_setAssociatedObject(view,&DGGlassKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 view.contentView.backgroundColor=UIColor.clearColor;
}
UIColor *DGSelectedControlBackground(void) {
 const CGFloat selection=DGAppearanceLevel(DGSelectionLevel,DGSelectionDefault);
 const CGFloat light=DGAppearanceLevel(DGLightLevel,DGLightDefault);
 const CGFloat dark=DGAppearanceLevel(DGDarkLevel,DGDarkDefault);
 return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits){
  const BOOL isDark=traits.userInterfaceStyle==UIUserInterfaceStyleDark;
  const CGFloat base=isDark?.12+dark*.25:.647+light*.35;
  const CGFloat offset=(selection-DGSelectionDefault)*(isDark?.30:.32);
  return [UIColor colorWithWhite:std::clamp(base+offset,isDark?.05:.50,isDark?.50:.99) alpha:1];
 }];
}
static void DGRefreshAppearance(UIView *view){
 NSArray *surface=objc_getAssociatedObject(view,&DGSurfaceKey);
 if(surface)view.backgroundColor=DGSurfaceColor([surface[0]boolValue],[surface[1]doubleValue]);
 NSNumber *glass=objc_getAssociatedObject(view,&DGGlassKey);
 if(glass)DGStyleGlass((UIVisualEffectView *)view,glass.boolValue);
 if([view isKindOfClass:UISegmentedControl.class])
  ((UISegmentedControl *)view).selectedSegmentTintColor=DGSelectedControlBackground();
 for(UIView *child in view.subviews.copy)DGRefreshAppearance(child);
}
void DGApplyAppearance(void) {
 static BOOL pending=NO;
 if(pending)return;
 pending=YES;
 dispatch_async(dispatch_get_main_queue(),^{
  pending=NO;
  const UIUserInterfaceStyle style=DGPreferredStyle();
  [UISegmentedControl appearance].selectedSegmentTintColor=DGSelectedControlBackground();
  [UIView performWithoutAnimation:^{
   for(UIScene *scene in UIApplication.sharedApplication.connectedScenes){
    if(![scene isKindOfClass:UIWindowScene.class])continue;
    for(UIWindow *window in ((UIWindowScene *)scene).windows){
     UIViewController *root=window.rootViewController;
     if(!root)continue;
     if(window.overrideUserInterfaceStyle!=style)window.overrideUserInterfaceStyle=style;
     DGRefreshAppearance(window);
     [root setNeedsStatusBarAppearanceUpdate];
     [root.presentedViewController setNeedsStatusBarAppearanceUpdate];
    }
   }
   [NSNotificationCenter.defaultCenter postNotificationName:@"DGAppearanceChanged" object:nil];
  }];
 });
}

@interface DGAppearanceSettings:UIViewController
@property(nonatomic,copy) NSDictionary *profile;
@end
@implementation DGAppearanceSettings {
 UIScrollView *_scroll,*_previewScroll;
 UIView *_preview;
 DGImage *_avatar;
 UILabel *_name,*_bio;
 NSArray<UIView *> *_tiles;
 UIVisualEffectView *_tabsGlass;
 UISegmentedControl *_tabs,*_modes;
 NSArray<UISlider *> *_sliders;
 NSArray<UILabel *> *_captions;
 UIButton *_reset;
}
- (void)viewDidLoad {
 [super viewDidLoad];
 self.title=@"外观调节";
 self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc]initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
 DGStyleSurface(self.view,NO,1);
 _scroll=[UIScrollView new];
 [self.view addSubview:_scroll];
 _preview=[UIView new];
 _preview.layer.cornerRadius=26;
 _preview.layer.cornerCurve=kCACornerCurveContinuous;
 _preview.clipsToBounds=YES;
 DGStyleSurface(_preview,YES,1);
 [_scroll addSubview:_preview];
 _previewScroll=[UIScrollView new];
 _previewScroll.alwaysBounceVertical=YES;
 _previewScroll.showsVerticalScrollIndicator=YES;
 _previewScroll.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentNever;
 [_preview addSubview:_previewScroll];
 [_scroll.panGestureRecognizer requireGestureRecognizerToFail:_previewScroll.panGestureRecognizer];
 _avatar=[DGImage new];
 _avatar.contentMode=UIViewContentModeScaleAspectFill;
 _avatar.clipsToBounds=YES;
 _avatar.layer.cornerRadius=25;
 _avatar.tintColor=UIColor.secondaryLabelColor;
 _avatar.placeholderImage=[UIImage systemImageNamed:@"person.crop.circle.fill"];
 [_avatar remote:Text(String(self.profile[@"avatar"]))];
 [_previewScroll addSubview:_avatar];
 _name=Label(21,UIFontWeightBold);
 NSString *nickname=Text(String(self.profile[@"nickname"]));
 _name.text=nickname.length?nickname:@"个人主页";
 [_previewScroll addSubview:_name];
 _bio=Label(12,UIFontWeightRegular);
 _bio.textColor=UIColor.secondaryLabelColor;
 NSString *signature=Text(String(self.profile[@"signature"]));
 _bio.text=signature.length?signature:@"作品、喜欢和收藏";
 [_previewScroll addSubview:_bio];
 NSMutableArray *tiles=[NSMutableArray array];
 for(NSString *symbol in @[@"play.rectangle",@"photo.on.rectangle",@"music.note",
                           @"photo.on.rectangle",@"play.rectangle",@"music.note",
                           @"music.note",@"photo.on.rectangle",@"play.rectangle"]){
  UIImageView *tile=[[UIImageView alloc]initWithImage:[UIImage systemImageNamed:symbol]];
  tile.tintColor=UIColor.secondaryLabelColor;
  tile.contentMode=UIViewContentModeCenter;
  tile.layer.cornerRadius=8;
  DGStyleSurface(tile,NO,1);
  [_previewScroll addSubview:tile];
  [tiles addObject:tile];
 }
 _tiles=tiles.copy;
 _tabsGlass=Glass(19);
 [_preview addSubview:_tabsGlass];
 _tabs=[[UISegmentedControl alloc]initWithItems:@[@"作品",@"喜欢",@"收藏"]];
 _tabs.selectedSegmentIndex=0;
 [_tabsGlass.contentView addSubview:_tabs];
 _modes=[[UISegmentedControl alloc]initWithItems:@[@"深色",@"浅色",@"自动"]];
 _modes.selectedSegmentIndex=std::clamp([NSUserDefaults.standardUserDefaults integerForKey:DGAppearanceMode],(NSInteger)0,(NSInteger)2);
 [_modes addTarget:self action:@selector(modeChanged) forControlEvents:UIControlEventValueChanged];
 [_scroll addSubview:_modes];
 NSMutableArray *sliders=[NSMutableArray array],*captions=[NSMutableArray array];
 NSArray *keys=@[DGLightLevel,DGDarkLevel,DGGlassLevel,DGSelectionLevel];
 NSArray *labels=@[@"浅色亮度",@"深色亮度",@"玻璃色调",@"选中背景亮度"];
 const CGFloat defaults[]={DGLightDefault,DGDarkDefault,DGGlassDefault,DGSelectionDefault};
 for(NSUInteger index=0;index<keys.count;++index){
  UILabel *caption=Label(15,UIFontWeightSemibold);
  caption.text=labels[index];
  [_scroll addSubview:caption];
  [captions addObject:caption];
  UISlider *slider=[UISlider new];
  slider.continuous=YES;
  slider.minimumValue=0;
  slider.maximumValue=1;
  slider.value=DGAppearanceLevel(keys[index],defaults[index]);
  slider.accessibilityIdentifier=keys[index];
  slider.accessibilityLabel=labels[index];
  NSString *min=index==2?@"square.on.square":@"sun.min";
  NSString *max=index==2?@"square.fill.on.square.fill":@"sun.max";
  slider.minimumValueImage=[UIImage systemImageNamed:min];
  slider.maximumValueImage=[UIImage systemImageNamed:max];
  DGStyleSurface(slider,YES,1);
  slider.layer.cornerRadius=18;
  [slider addTarget:self action:@selector(levelChanged:) forControlEvents:UIControlEventValueChanged];
  [_scroll addSubview:slider];
  [sliders addObject:slider];
 }
 _sliders=sliders.copy;_captions=captions.copy;
 _reset=[UIButton buttonWithType:UIButtonTypeSystem];
 [_reset setTitle:@"重置默认" forState:UIControlStateNormal];
 [_reset addTarget:self action:@selector(resetDefaults) forControlEvents:UIControlEventTouchUpInside];
 DGStyleSurface(_reset,YES,1);
 _reset.layer.cornerRadius=18;
 [_scroll addSubview:_reset];
 [self updateBrightnessControls];
}
- (void)viewDidLayoutSubviews {
 [super viewDidLayoutSubviews];
 _scroll.frame=self.view.bounds;
 const CGFloat width=MIN(470,self.view.bounds.size.width-36);
 const CGFloat left=(self.view.bounds.size.width-width)*.5;
 _preview.frame=CGRectMake(left,14,width,244);
 _previewScroll.frame=_preview.bounds;
 _avatar.frame=CGRectMake(16,16,50,50);
 _name.frame=CGRectMake(78,17,width-96,26);
 _bio.frame=CGRectMake(78,44,width-96,18);
 const CGFloat tileWidth=(width-44)/3;
 for(NSUInteger index=0;index<_tiles.count;++index)
  _tiles[index].frame=CGRectMake(16+(index%3)*(tileWidth+6),87+(index/3)*141,tileWidth,135);
 _previewScroll.contentSize=CGSizeMake(width,87+((_tiles.count+2)/3)*141+53);
 _tabsGlass.frame=CGRectMake(16,181,width-32,42);
 _tabs.frame=CGRectInset(_tabsGlass.bounds,5,5);
 _modes.frame=CGRectMake(left,278,width,34);
 CGFloat y=333;
 for(NSUInteger index=0;index<_sliders.count;++index){
  if(_sliders[index].hidden)continue;
  _captions[index].frame=CGRectMake(left+2,y,width-4,21);
  _sliders[index].frame=CGRectMake(left,y+26,width,39);
  y+=79;
 }
 _reset.frame=CGRectMake(left,y+3,width,44);
 _scroll.contentSize=CGSizeMake(self.view.bounds.size.width,CGRectGetMaxY(_reset.frame)+24);
}
- (void)updateBrightnessControls {
 const NSInteger mode=_modes.selectedSegmentIndex;
 const BOOL dark=mode==0||(mode==2&&self.traitCollection.userInterfaceStyle==UIUserInterfaceStyleDark);
 _sliders[0].hidden=_captions[0].hidden=dark;
 _sliders[1].hidden=_captions[1].hidden=!dark;
 [self.view setNeedsLayout];
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
 [super traitCollectionDidChange:previous];
 if(_sliders.count&&[previous hasDifferentColorAppearanceComparedToTraitCollection:self.traitCollection])[self updateBrightnessControls];
}
- (void)modeChanged{
 [NSUserDefaults.standardUserDefaults setInteger:_modes.selectedSegmentIndex forKey:DGAppearanceMode];
 [self updateBrightnessControls];
 DGApplyAppearance();
}
- (void)levelChanged:(UISlider *)slider{
 if(slider.hidden)return;
 [NSUserDefaults.standardUserDefaults setDouble:slider.value forKey:slider.accessibilityIdentifier];
 DGApplyAppearance();
}
- (void)resetDefaults {
 NSUserDefaults *preferences=NSUserDefaults.standardUserDefaults;
 for(NSString *key in @[DGLightLevel,DGDarkLevel,DGGlassLevel,DGSelectionLevel])[preferences removeObjectForKey:key];
 [_sliders[0] setValue:DGLightDefault animated:YES];
 [_sliders[1] setValue:DGDarkDefault animated:YES];
 [_sliders[2] setValue:DGGlassDefault animated:YES];
 [_sliders[3] setValue:DGSelectionDefault animated:YES];
 DGApplyAppearance();
}
- (void)close{[self dismissViewControllerAnimated:YES completion:nil];}
@end
UIViewController *DGMakeAppearanceSettings(NSDictionary *profile){
 DGAppearanceSettings *settings=[DGAppearanceSettings new];settings.profile=profile;return settings;
}
