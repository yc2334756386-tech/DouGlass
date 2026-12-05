#import "DGAppearance.h"
UIUserInterfaceStyle DGPreferredStyle(void) {
 switch([NSUserDefaults.standardUserDefaults integerForKey:@"douglass.appearance"]){
  case 1:return UIUserInterfaceStyleLight;
  case 2:return UIUserInterfaceStyleUnspecified;
  default:return UIUserInterfaceStyleDark;
 }
}
UIColor *DGPageBackground(void) {
 static UIColor *color;
 static dispatch_once_t once;
 dispatch_once(&once,^{color=[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits){
  if(traits.userInterfaceStyle==UIUserInterfaceStyleDark)return UIColor.systemBackgroundColor;
  return [UIColor colorWithRed:.827 green:.837 blue:.853 alpha:1];
 }];});
 return color;
}
UIColor *DGCardBackground(void) {
 static UIColor *color;
 static dispatch_once_t once;
 dispatch_once(&once,^{color=[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits){
  if(traits.userInterfaceStyle==UIUserInterfaceStyleDark)return [UIColor colorWithWhite:.12 alpha:1];
  return [UIColor colorWithRed:.873 green:.881 blue:.893 alpha:1];
 }];});
 return color;
}
UIColor *DGSelectedControlBackground(void) {
 static UIColor *color;
 static dispatch_once_t once;
 dispatch_once(&once,^{color=[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits){
  if(traits.userInterfaceStyle==UIUserInterfaceStyleDark)return [UIColor colorWithWhite:.48 alpha:.88];
  return [DGCardBackground() resolvedColorWithTraitCollection:traits];
 }];});
 return color;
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
     if(!root||window.overrideUserInterfaceStyle==style)continue;
     window.overrideUserInterfaceStyle=style;
     [root setNeedsStatusBarAppearanceUpdate];
     [root.presentedViewController setNeedsStatusBarAppearanceUpdate];
    }
   }
   [NSNotificationCenter.defaultCenter postNotificationName:@"DGAppearanceChanged" object:nil];
  }];
 });
}
