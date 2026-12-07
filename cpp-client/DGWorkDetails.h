#pragma once
#import "DGCommon.h"
BOOL DGWorkNeedsDetails(NSDictionary *record);
BOOL DGWorkHasGalleryMotion(NSDictionary *record);
BOOL DGWorkDeclaresGalleryMotion(NSDictionary *record);
BOOL DGKnownGalleryMotion(NSString *identifier);
void DGRememberGalleryMotion(NSDictionary *record);
NSDictionary *DGCachedGallerySources(NSString *identifier);
void DGResolveGalleryMotion(DGBridge *bridge,NSDictionary *record,BOOL priority,DGResult completion);
NSDictionary *DGMergeGalleryMotion(NSDictionary *record,NSDictionary *sources);
void DGResolveWorkDetails(DGBridge *bridge,NSDictionary *record,BOOL priority,DGResult completion);
