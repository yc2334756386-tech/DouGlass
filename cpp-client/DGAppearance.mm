#import "DGAppearance.h"
#import "DGCommon.h"
#import <objc/runtime.h>
static NSString *const DGLightLevel=@"douglass.appearance.light";
static NSString *const DGDarkLevel=@"douglass.appearance.dark";
static NSString *const DGGlassLevel=@"douglass.appearance.glass";
static char DGSurfaceKey,DGGlassKey;
CGFloat DGAppearanceLevel(NSString *key,CGFloat fallback){
 id value=[NSUserDefaults.standardUserDefaults objectForKey:key];
 const double level=value?[value doubleValue]:fallback;
 return std::isfinite(level)?std::clamp(level,0.,1.):fallback;
}
UIUserInterfaceStyle DGPreferredStyle(void) {
 switch([NSUserDefaults.standardUserDefaults integerForKey:@"douglass.appearance"]){
  case 1:return UIUserInterfaceStyleLight;
  case 2:return UIUserInterfaceStyleUnspecified;
  default:return UIUserInterfaceStyleDark;
 }
}
UIColor *DGSurfaceColor(BOOL card,CGFloat alpha){
 const CGFloat light=DGAppearanceLevel(DGLightLevel,.50),dark=DGAppearanceLevel(DGDarkLevel,0);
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
 const CGFloat level=DGAppearanceLevel(DGGlassLevel,.38);
 view.contentView.backgroundColor=DGSurfaceColor(YES,card?.28+level*.66:level*.68);
}
UIColor *DGSelectedControlBackground(void) {
 UIColor *card=DGCardBackground();
 return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits){
  if(traits.userInterfaceStyle==UIUserInterfaceStyleDark)return [[card resolvedColorWithTraitCollection:traits] colorWithAlphaComponent:.88];
  return [card resolvedColorWithTraitCollection:traits];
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
 UIScrollView *_scroll;
 UIView *_preview;
 DGImage *_avatar;
 UILabel *_name,*_bio;
 NSArray<UIView *> *_tiles;
 UIVisualEffectView *_tabsGlass;
 UISegmentedControl *_tabs,*_modes;
 NSArray<UISlider *> *_sliders;
 NSArray<UILabel *> *_captions;
}
- (void)viewDidLoad {
 [super viewDidLoad];
 self.title=@"外观调节";
 self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc]initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
 DGStyleSurface(self.view,NO,1);
 _scroll=[UIScrollView new];
 _scroll.alwaysBounceVertical=YES;
 [self.view addSubview:_scroll];
 _preview=[UIView new];
 _preview.layer.cornerRadius=26;
 _preview.layer.cornerCurve=kCACornerCurveContinuous;
 _preview.clipsToBounds=YES;
 DGStyleSurface(_preview,YES,1);
 [_scroll addSubview:_preview];
 _avatar=[DGImage new];
 _avatar.contentMode=UIViewContentModeScaleAspectFill;
 _avatar.clipsToBounds=YES;
 _avatar.layer.cornerRadius=25;
 _avatar.tintColor=UIColor.secondaryLabelColor;
 _avatar.placeholderImage=[UIImage systemImageNamed:@"person.crop.circle.fill"];
 [_avatar remote:Text(String(self.profile[@"avatar"]))];
 [_preview addSubview:_avatar];
 _name=Label(21,UIFontWeightBold);
 NSString *nickname=Text(String(self.profile[@"nickname"]));
 _name.text=nickname.length?nickname:@"个人主页";
 [_preview addSubview:_name];
 _bio=Label(12,UIFontWeightRegular);
 _bio.textColor=UIColor.secondaryLabelColor;
 NSString *signature=Text(String(self.profile[@"signature"]));
 _bio.text=signature.length?signature:@"作品、喜欢和收藏";
 [_preview addSubview:_bio];
 NSMutableArray *tiles=[NSMutableArray array];
 for(NSString *symbol in @[@"play.rectangle",@"photo.on.rectangle",@"music.note"]){
  UIImageView *tile=[[UIImageView alloc]initWithImage:[UIImage systemImageNamed:symbol]];
  tile.tintColor=UIColor.secondaryLabelColor;
  tile.contentMode=UIViewContentModeCenter;
  tile.layer.cornerRadius=8;
  DGStyleSurface(tile,NO,1);
  [_preview addSubview:tile];
  [tiles addObject:tile];
 }
 _tiles=tiles.copy;
 _tabsGlass=Glass(19);
 [_preview addSubview:_tabsGlass];
 _tabs=[[UISegmentedControl alloc]initWithItems:@[@"作品",@"喜欢",@"收藏"]];
 _tabs.selectedSegmentIndex=0;
 [_tabsGlass.contentView addSubview:_tabs];
 _modes=[[UISegmentedControl alloc]initWithItems:@[@"深色",@"浅色",@"自动"]];
 _modes.selectedSegmentIndex=std::clamp([NSUserDefaults.standardUserDefaults integerForKey:@"douglass.appearance"],(NSInteger)0,(NSInteger)2);
 [_modes addTarget:self action:@selector(modeChanged) forControlEvents:UIControlEventValueChanged];
 [_scroll addSubview:_modes];
 NSMutableArray *sliders=[NSMutableArray array],*captions=[NSMutableArray array];
 NSArray *keys=@[DGLightLevel,DGDarkLevel,DGGlassLevel],*labels=@[@"浅色亮度",@"深色亮度",@"玻璃色调"];
 for(NSUInteger index=0;index<keys.count;++index){
  UILabel *caption=Label(15,UIFontWeightSemibold);
  caption.text=labels[index];
  [_scroll addSubview:caption];
  [captions addObject:caption];
  UISlider *slider=[UISlider new];
  slider.continuous=YES;
  slider.minimumValue=0;
  slider.maximumValue=1;
  slider.value=DGAppearanceLevel(keys[index],index==0?.50:index==1?0:.38);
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
}
- (void)viewDidLayoutSubviews {
 [super viewDidLayoutSubviews];
 _scroll.frame=self.view.bounds;
 const CGFloat width=MIN(470,self.view.bounds.size.width-36);
 const CGFloat left=(self.view.bounds.size.width-width)*.5;
 _preview.frame=CGRectMake(left,14,width,244);
 _avatar.frame=CGRectMake(16,16,50,50);
 _name.frame=CGRectMake(78,17,width-96,26);
 _bio.frame=CGRectMake(78,44,width-96,18);
 const CGFloat tileWidth=(width-44)/3;
 for(NSUInteger index=0;index<_tiles.count;++index)_tiles[index].frame=CGRectMake(16+index*(tileWidth+6),87,tileWidth,135);
 _tabsGlass.frame=CGRectMake(16,181,width-32,42);
 _tabs.frame=CGRectInset(_tabsGlass.bounds,5,5);
 _modes.frame=CGRectMake(left,278,width,34);
 for(NSUInteger index=0;index<_sliders.count;++index){
  const CGFloat y=333+index*79;
  _captions[index].frame=CGRectMake(left+2,y,width-4,21);
  _sliders[index].frame=CGRectMake(left,y+26,width,39);
 }
 _scroll.contentSize=CGSizeMake(self.view.bounds.size.width,587);
}
- (void)modeChanged{
 [NSUserDefaults.standardUserDefaults setInteger:_modes.selectedSegmentIndex forKey:@"douglass.appearance"];
 _preview.overrideUserInterfaceStyle=UIUserInterfaceStyleUnspecified;
 DGApplyAppearance();
}
- (void)levelChanged:(UISlider *)slider{
 NSString *key=slider.accessibilityIdentifier;
 [NSUserDefaults.standardUserDefaults setDouble:slider.value forKey:key];
 if([key isEqualToString:DGLightLevel])_preview.overrideUserInterfaceStyle=UIUserInterfaceStyleLight;
 else if([key isEqualToString:DGDarkLevel])_preview.overrideUserInterfaceStyle=UIUserInterfaceStyleDark;
 DGApplyAppearance();
}
- (void)close{[self dismissViewControllerAnimated:YES completion:nil];}
@end
UIViewController *DGMakeAppearanceSettings(NSDictionary *profile){
 DGAppearanceSettings *settings=[DGAppearanceSettings new];settings.profile=profile;return settings;
}
