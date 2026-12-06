//
//  Use this file to import your target's public headers that you would like to expose to Swift.
//

#include <TargetConditionals.h>

#if !TARGET_OS_TV

// Swift doesn't see the prefix header, so pull in what these headers expect from it
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>
#import "Logger.h"

#import "Utils.h"
#import "AppDelegate.h"
#import "DataManager.h"
#import "TemporaryHost.h"
#import "TemporaryApp.h"
#import "TemporarySettings.h"
#import "DiscoveryManager.h"
#import "PairManager.h"
#import "AppAssetManager.h"
#import "ConnectionHelper.h"
#import "WakeOnLanManager.h"
#import "HttpManager.h"
#import "AppListResponse.h"
#import "CryptoManager.h"
#import "IdManager.h"
#import "StreamConfiguration.h"
// Not StreamFrameViewController.h: it imports Moonlight-Swift.h, which would make a cycle.
// MLBridge creates the stream screen instead.
#import "SettingsViewController.h"
#import "MLBridge.h"

#endif
