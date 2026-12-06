//
//  MLBridge.h
//  Moonlight
//
//  Objective-C helpers for the SwiftUI interface: the parts of the old
//  MainFrameViewController that need C APIs or macros Swift can't call.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@class TemporaryHost, TemporaryApp, TemporarySettings, StreamConfiguration;

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, MLLogLevel) {
    MLLogLevelDebug,
    MLLogLevelInfo,
    MLLogLevelWarning,
    MLLogLevelError,
};

@interface MLBridge : NSObject

+ (void)log:(NSString*)message level:(MLLogLevel)level NS_SWIFT_NAME(log(_:level:));

// MARK: Saved data

// Saved PCs, with their active address set from the saved addresses
+ (NSArray<TemporaryHost*>*)savedHosts;

// A host's apps as a typed array
+ (NSArray<TemporaryApp*>*)appsForHost:(TemporaryHost*)host NS_SWIFT_NAME(apps(for:));

// The app the host says is running, if it's one of its apps
+ (nullable TemporaryApp*)runningAppForHost:(TemporaryHost*)host NS_SWIFT_NAME(runningApp(for:));

// Fetches the app list and merges it into the saved one. Hidden flags stay as set
// on this device. Returns nil on success, or the failure message. Slow: call it off
// the main thread.
+ (nullable NSString*)refreshAppListForHost:(TemporaryHost*)host NS_SWIFT_NAME(refreshAppList(for:));

// Saves a change to an app's hidden flag
+ (void)saveApp:(TemporaryApp*)app NS_SWIFT_NAME(save(_:));

+ (void)deleteSavedHost:(TemporaryHost*)host NS_SWIFT_NAME(deleteSavedHost(_:));

+ (nullable NSString*)boxArtPathForApp:(TemporaryApp*)app NS_SWIFT_NAME(boxArtPath(for:));

+ (BOOL)hostHasMacAddress:(TemporaryHost*)host NS_SWIFT_NAME(hasMacAddress(_:));
+ (void)wakeHost:(TemporaryHost*)host NS_SWIFT_NAME(wake(_:));

// MARK: Settings

+ (TemporarySettings*)loadSettings;
// Codec: 0 automatic, 1 H.264, 2 HEVC, 3 AV1
+ (void)saveSettings:(TemporarySettings*)settings preferredCodec:(NSInteger)codec NS_SWIFT_NAME(save(_:preferredCodec:));

// Screen-sized resolution: 0 none, 1 safe area, 2 full screen
+ (NSInteger)screenMatchMode;
+ (void)setScreenMatchMode:(NSInteger)mode;
// Share of the screen's pixels a screen-sized resolution uses, as a percentage
+ (NSInteger)screenMatchScale;
+ (void)setScreenMatchScale:(NSInteger)scale;
+ (CGSize)screenStreamSizeForWindow:(nullable UIWindow*)window excludeSafeArea:(BOOL)excludeSafeArea NS_SWIFT_NAME(screenStreamSize(for:excludeSafeArea:));
+ (NSInteger)maximumFramesPerSecond;

// MARK: Streaming

// Builds the stream configuration for launching or resuming an app. The window
// decides the size when a screen-sized resolution is selected.
+ (StreamConfiguration*)streamConfigurationForApp:(TemporaryApp*)app window:(nullable UIWindow*)window NS_SWIFT_NAME(streamConfiguration(for:window:));

// Creates the stream screen. exitHandler runs on the main thread once, when the stream ends.
+ (UIViewController*)streamViewControllerWithConfiguration:(StreamConfiguration*)config
                                               exitHandler:(void (^)(void))exitHandler NS_SWIFT_NAME(streamViewController(configuration:exitHandler:));

// Fetches serverinfo and updates the host with it.
// Returns nil on success, or a message describing the failure.
+ (nullable NSString*)refreshServerInfoForHost:(TemporaryHost*)host NS_SWIFT_NAME(refreshServerInfo(for:));

// Asks the host to quit its running app, then confirms it really quit.
// Returns nil on success, or a message describing the failure.
+ (nullable NSString*)quitAppOnHost:(TemporaryHost*)host NS_SWIFT_NAME(quitApp(on:));

// Runs Moonlight's network test and describes the result. Slow: call it off the main thread.
+ (NSString*)networkTestResult;

// YES if this network blocks the ports used to reach a PC. Slow: call it off the main thread.
+ (BOOL)networkBlocksHostPorts;

// Codec preference stored in settings: 0 automatic, 1 H.264, 2 HEVC, 3 AV1
+ (NSInteger)preferredCodecForSettings:(TemporarySettings*)settings NS_SWIFT_NAME(preferredCodec(for:));

// Hardware decode support on this device
+ (BOOL)supportsHEVC;
+ (BOOL)supportsAV1;
+ (BOOL)supportsHDR;

// Explains launch failures in plain words where we know the cause
+ (NSString*)friendlyLaunchFailure:(NSString*)message NS_SWIFT_NAME(friendlyLaunchFailure(_:));

@end

NS_ASSUME_NONNULL_END
