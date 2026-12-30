//
//  LCSourceManagerAddOn_Bridging_Header.h
//  LiveContainerSwiftUI
//
//  Created by s s on 2024/8/21.
//
#ifndef LCSourceManagerAddOn_Bridging_Header_h
#define LCSourceManagerAddOn_Bridging_Header_h
#include "../../LiveContainer/Localization.h"

// Resolve LCSharedUtils at runtime: the add-on dylib intentionally does not link
// against LiveContainerShared.framework (same design as upstream add-ons).
@interface LCAddOnSharedUtilsBridge : NSObject
+ (NSURL * _Nullable)appGroupPath;
@end
#import "../../LiveContainerSwiftUI/Utilities/LCUITweakHelper.h"
#endif /* LCSourceManagerAddOn_Bridging_Header_h */
