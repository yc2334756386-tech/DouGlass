#pragma once
#import "DGCommon.h"
extern NSString *const DGCleanShortcutKey;
extern NSString *const DGCommentMaterialKey;
extern NSString *const DGPlaybackControlsGlassKey;
typedef NS_ENUM(NSInteger,DGCommentMaterial) {
 DGCommentMaterialPlain,DGCommentMaterialBlur,DGCommentMaterialGlass
};
void DGRenderDanmaku(UILabel *label,NSString *plain,NSArray *emoticons);
