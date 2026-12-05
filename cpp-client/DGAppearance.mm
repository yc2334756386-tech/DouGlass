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
  return [UIColor colorWithRed:.920 green:.923 blue:.933 alpha:1];
 }];});
 return color;
}
UIColor *DGCardBackground(void) {
 static UIColor *color;
 static dispatch_once_t once;
 dispatch_once(&once,^{color=[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits){
  if(traits.userInterfaceStyle==UIUserInterfaceStyleDark)return [UIColor colorWithWhite:.12 alpha:1];
  return [UIColor colorWithRed:.949 green:.950 blue:.956 alpha:1];
 }];});
 return color;
}
static void DGUpdateStatusAppearance(UIViewController *controller){
 if(!controller)return;[controller setNeedsStatusBarAppearanceUpdate];
 for(UIViewController *child in controller.childViewControllers)DGUpdateStatusAppearance(child);
 DGUpdateStatusAppearance(controller.presentedViewController);
}
void DGApplyAppearance(void) {
 for(UIScene *scene in UIApplication.sharedApplication.connectedScenes){
  if(![scene isKindOfClass:UIWindowScene.class])continue;
  for(UIWindow *window in ((UIWindowScene *)scene).windows){window.overrideUserInterfaceStyle=DGPreferredStyle();window.backgroundColor=DGPageBackground();DGUpdateStatusAppearance(window.rootViewController);}
 }
 [NSNotificationCenter.defaultCenter postNotificationName:@"DGAppearanceChanged" object:nil];
}
