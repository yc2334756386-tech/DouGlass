#pragma once
#import <UIKit/UIKit.h>
UIUserInterfaceStyle DGPreferredStyle(void);
UIColor *DGPageBackground(void);
UIColor *DGCardBackground(void);
UIColor *DGSelectedControlBackground(void);
UIColor *DGSurfaceColor(BOOL card,CGFloat alpha);
UIColor *DGCommentBackground(void);
void DGStyleSurface(UIView *view, BOOL card, CGFloat alpha);
void DGUnstyleSurface(UIView *view);
void DGStyleGlass(UIVisualEffectView *view, BOOL card);
void DGUnstyleGlass(UIVisualEffectView *view);
CGFloat DGAppearanceLevel(NSString *key, CGFloat fallback);
UIViewController *DGMakeAppearanceSettings(NSDictionary *profile);
void DGApplyAppearance(void);
