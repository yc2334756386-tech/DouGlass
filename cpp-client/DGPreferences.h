#pragma once
#import "DGCommon.h"
extern NSString *const DGVideoPitchModeKey;
extern NSString *const DGCleanShortcutKey;
BOOL DGVideoPitchFollowsRate(void);
void DGRenderDanmaku(UILabel *label,NSString *plain,NSArray *emoticons);
