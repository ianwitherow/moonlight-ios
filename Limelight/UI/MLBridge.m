//
//  MLBridge.m
//  Moonlight
//

#import "MLBridge.h"
#import "TemporaryHost.h"
#import "TemporaryApp.h"
#import "TemporarySettings.h"
#import "DataManager.h"
#import "HttpManager.h"
#import "HttpResponse.h"
#import "ServerInfoResponse.h"
#import "StreamConfiguration.h"
#import "ControllerSupport.h"
#import "SettingsViewController.h"
#import "StreamFrameViewController.h"
#import "ConnectionHelper.h"
#import "AppListResponse.h"
#import "AppAssetManager.h"
#import "WakeOnLanManager.h"

#import <VideoToolbox/VideoToolbox.h>
#import <AVFoundation/AVFoundation.h>

#include <Limelight.h>

@implementation MLBridge

+ (void)log:(NSString*)message level:(MLLogLevel)level {
    LogLevel logLevel;
    switch (level) {
        case MLLogLevelDebug: logLevel = LOG_D; break;
        case MLLogLevelInfo: logLevel = LOG_I; break;
        case MLLogLevelWarning: logLevel = LOG_W; break;
        default: logLevel = LOG_E; break;
    }
    Log(logLevel, @"%@", message);
}

#pragma mark - Saved data

+ (NSArray<TemporaryHost*>*)savedHosts {
    DataManager* dataMan = [[DataManager alloc] init];
    NSArray* hosts = [dataMan getHosts];

    // Initialize the non-persistent host state
    for (TemporaryHost* host in hosts) {
        if (host.activeAddress == nil) {
            host.activeAddress = host.localAddress;
        }
        if (host.activeAddress == nil) {
            host.activeAddress = host.externalAddress;
        }
        if (host.activeAddress == nil) {
            host.activeAddress = host.address;
        }
        if (host.activeAddress == nil) {
            host.activeAddress = host.ipv6Address;
        }
    }
    return hosts;
}

+ (NSArray<TemporaryApp*>*)appsForHost:(TemporaryHost*)host {
    return [host.appList allObjects];
}

+ (TemporaryApp*)runningAppForHost:(TemporaryHost*)host {
    for (TemporaryApp* app in host.appList) {
        if ([app.id isEqualToString:host.currentGame]) {
            return app;
        }
    }
    return nil;
}

+ (NSString*)refreshAppListForHost:(TemporaryHost*)host {
    AppListResponse* appListResp = [ConnectionHelper getAppListForHost:host];
    NSSet* newList = [appListResp getAppList];
    if (![appListResp isStatusOk] || newList == nil) {
        Log(LOG_W, @"Failed to get applist: %@", appListResp.statusMessage);
        return appListResp.statusMessage.length > 0 ? appListResp.statusMessage : @"Couldn't get the list of apps.";
    }

    // Merge on the main thread: the UI reads the host's app list there
    void (^merge)(void) = ^{
        DataManager* database = [[DataManager alloc] init];
        NSMutableSet* newHostAppList = [NSMutableSet setWithSet:host.appList];

        for (TemporaryApp* app in newList) {
            BOOL appAlreadyInList = NO;
            for (TemporaryApp* savedApp in newHostAppList) {
                if ([app.id isEqualToString:savedApp.id]) {
                    savedApp.name = app.name;
                    savedApp.hdrSupported = app.hdrSupported;
                    // Don't propagate hidden, because we want the local data to prevail
                    appAlreadyInList = YES;
                    break;
                }
            }
            if (!appAlreadyInList) {
                app.host = host;
                [newHostAppList addObject:app];
            }
        }

        // Drop apps the host no longer has. Their database records must go too,
        // or saving the host breaks a constraint.
        NSMutableSet* newIds = [NSMutableSet set];
        for (TemporaryApp* app in newList) {
            if (app.id != nil) {
                [newIds addObject:app.id];
            }
        }
        for (TemporaryApp* app in [newHostAppList allObjects]) {
            if (app.id == nil || ![newIds containsObject:app.id]) {
                [newHostAppList removeObject:app];
                [database removeApp:app];
            }
        }

        host.appList = newHostAppList;
        [database updateAppsForExistingHost:host];
    };
    if ([NSThread isMainThread]) {
        merge();
    }
    else {
        dispatch_sync(dispatch_get_main_queue(), merge);
    }
    return nil;
}

+ (void)saveApp:(TemporaryApp*)app {
    TemporaryHost* host = app.host;
    if (host == nil) {
        return;
    }
    // Saving goes through the host's app list (it's what the database stores)
    host.appList = [NSSet setWithSet:host.appList];
    [[[DataManager alloc] init] updateAppsForExistingHost:host];
}

+ (void)deleteSavedHost:(TemporaryHost*)host {
    [[[DataManager alloc] init] removeHost:host];
}

+ (NSString*)boxArtPathForApp:(TemporaryApp*)app {
    if (app.host.uuid == nil || app.id == nil) {
        return nil;
    }
    return [AppAssetManager boxArtPathForApp:app];
}

+ (BOOL)hostHasMacAddress:(TemporaryHost*)host {
    return host.mac != nil && ![host.mac isEqualToString:@"00:00:00:00:00:00"];
}

+ (void)wakeHost:(TemporaryHost*)host {
    [WakeOnLanManager wakeHost:host];
}

#pragma mark - Settings

+ (TemporarySettings*)loadSettings {
    return [[[DataManager alloc] init] getSettings];
}

+ (void)saveSettings:(TemporarySettings*)settings preferredCodec:(NSInteger)codec {
    uint32_t preferredCodec;
    switch (codec) {
        case 1: preferredCodec = CODEC_PREF_H264; break;
        case 2: preferredCodec = CODEC_PREF_HEVC; break;
        case 3: preferredCodec = CODEC_PREF_AV1; break;
        default: preferredCodec = CODEC_PREF_AUTO; break;
    }
    [[[DataManager alloc] init] saveSettingsWithBitrate:[settings.bitrate integerValue]
                                              framerate:[settings.framerate integerValue]
                                                 height:[settings.height integerValue]
                                                  width:[settings.width integerValue]
                                            audioConfig:[settings.audioConfig integerValue]
                                       onscreenControls:[settings.onscreenControls integerValue]
                                          optimizeGames:settings.optimizeGames
                                        multiController:settings.multiController
                                        swapABXYButtons:settings.swapABXYButtons
                                              audioOnPC:settings.playAudioOnPC
                                         preferredCodec:preferredCodec
                                         useFramePacing:settings.useFramePacing
                                              enableHdr:settings.enableHdr
                                         btMouseSupport:settings.btMouseSupport
                                      absoluteTouchMode:settings.absoluteTouchMode
                                           statsOverlay:settings.statsOverlay];
}

+ (NSInteger)screenMatchMode {
    return [SettingsViewController screenMatchMode];
}

+ (void)setScreenMatchMode:(NSInteger)mode {
    [SettingsViewController setScreenMatchMode:mode];
}

+ (NSInteger)screenMatchScale {
    return [SettingsViewController screenMatchScale];
}

+ (void)setScreenMatchScale:(NSInteger)scale {
    [SettingsViewController setScreenMatchScale:scale];
}

+ (CGSize)screenStreamSizeForWindow:(UIWindow*)window excludeSafeArea:(BOOL)excludeSafeArea {
    if (window == nil) {
        // No window yet: use the whole main screen, in landscape
        CGSize pixels = [UIScreen mainScreen].nativeBounds.size;
        double scale = [SettingsViewController screenMatchScale] / 100.0;
        int longSide = (int)lround(MAX(pixels.width, pixels.height) * scale);
        int shortSide = (int)lround(MIN(pixels.width, pixels.height) * scale);
        return CGSizeMake(longSide & ~1, shortSide & ~1);
    }
    return [SettingsViewController screenStreamSizeForWindow:window excludeSafeArea:excludeSafeArea];
}

+ (NSInteger)maximumFramesPerSecond {
    return [UIScreen mainScreen].maximumFramesPerSecond;
}

#pragma mark - Streaming

+ (StreamConfiguration*)streamConfigurationForApp:(TemporaryApp*)app window:(UIWindow*)window {
    StreamConfiguration* config = [[StreamConfiguration alloc] init];
    config.host = app.host.activeAddress;
    config.httpsPort = app.host.httpsPort;
    config.appID = app.id;
    config.appName = app.name;
    config.serverCert = app.host.serverCert;

    DataManager* dataMan = [[DataManager alloc] init];
    TemporarySettings* streamSettings = [dataMan getSettings];

    config.frameRate = [streamSettings.framerate intValue];
    // Don't stream more FPS than the display can show
    NSInteger maxFps = (window != nil ? window.screen : [UIScreen mainScreen]).maximumFramesPerSecond;
    if (config.frameRate > maxFps) {
        config.frameRate = (int)maxFps;
        Log(LOG_W, @"Clamping FPS to maximum refresh rate: %d", config.frameRate);
    }

    config.height = [streamSettings.height intValue];
    config.width = [streamSettings.width intValue];

    // Screen-sized resolutions follow the screen the app is on now, so iPhone Duo
    // streams at the inner display's size when unfolded and the outer one's when folded
    CGSize screenSize;
    if (window != nil && [SettingsViewController getScreenMatchedStreamSize:&screenSize forWindow:window]) {
        config.width = (int)screenSize.width;
        config.height = (int)screenSize.height;
        Log(LOG_I, @"Streaming at the current screen size: %dx%d", config.width, config.height);
    }

    config.bitRate = [streamSettings.bitrate intValue];
    config.optimizeGameSettings = streamSettings.optimizeGames;
    config.playAudioOnPC = streamSettings.playAudioOnPC;
    config.useFramePacing = streamSettings.useFramePacing;
    config.swapABXYButtons = streamSettings.swapABXYButtons;

    // multiController must be set before calling getConnectedGamepadMask
    config.multiController = streamSettings.multiController;
    config.gamepadMask = [ControllerSupport getConnectedGamepadMask:config];

    // Probe for supported channel configurations
    int physicalOutputChannels = (int)[AVAudioSession sharedInstance].maximumOutputNumberOfChannels;
    int numberOfChannels = MIN([streamSettings.audioConfig intValue], physicalOutputChannels);
    if (numberOfChannels >= 8) {
        config.audioConfiguration = AUDIO_CONFIGURATION_71_SURROUND;
    }
    else if (numberOfChannels >= 6) {
        config.audioConfiguration = AUDIO_CONFIGURATION_51_SURROUND;
    }
    else {
        config.audioConfiguration = AUDIO_CONFIGURATION_STEREO;
    }

    config.serverCodecModeSupport = app.host.serverCodecModeSupport;

    switch (streamSettings.preferredCodec) {
        case CODEC_PREF_AV1:
            if (VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)) {
                config.supportedVideoFormats |= VIDEO_FORMAT_AV1_MAIN8;
            }
            // Fall-through

        case CODEC_PREF_AUTO:
        case CODEC_PREF_HEVC:
            if (VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)) {
                config.supportedVideoFormats |= VIDEO_FORMAT_H265;
            }
            // Fall-through

        case CODEC_PREF_H264:
            config.supportedVideoFormats |= VIDEO_FORMAT_H264;
            break;
    }

    // HEVC is supported if the user wants it (or it's required by the chosen resolution) and the SoC supports it
    if ((config.width > 4096 || config.height > 4096 || streamSettings.enableHdr) && VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)) {
        config.supportedVideoFormats |= VIDEO_FORMAT_H265;

        // HEVC Main10 is supported if the user wants it and the display supports it
        if (streamSettings.enableHdr && (AVPlayer.availableHDRModes & AVPlayerHDRModeHDR10) != 0) {
            config.supportedVideoFormats |= VIDEO_FORMAT_H265_MAIN10;
        }
    }

    // Add the AV1 Main10 format if AV1 and HDR are both enabled and supported
    if ((config.supportedVideoFormats & VIDEO_FORMAT_MASK_AV1) && streamSettings.enableHdr &&
        VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1) && (AVPlayer.availableHDRModes & AVPlayerHDRModeHDR10) != 0) {
        config.supportedVideoFormats |= VIDEO_FORMAT_AV1_MAIN10;
    }

    return config;
}

+ (UIViewController*)streamViewControllerWithConfiguration:(StreamConfiguration*)config
                                               exitHandler:(void (^)(void))exitHandler {
    StreamFrameViewController* streamFrame = [[StreamFrameViewController alloc] init];
    streamFrame.streamConfig = config;
    streamFrame.exitHandler = exitHandler;
    streamFrame.modalPresentationStyle = UIModalPresentationFullScreen;
    streamFrame.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    return streamFrame;
}

+ (NSString*)refreshServerInfoForHost:(TemporaryHost*)host {
    HttpManager* hMan = [[HttpManager alloc] initWithHost:host];
    ServerInfoResponse* serverInfoResp = [[ServerInfoResponse alloc] init];
    [hMan executeRequestSynchronously:[HttpRequest requestForResponse:serverInfoResp
                                                       withUrlRequest:[hMan newServerInfoRequest:false]
                                                        fallbackError:401
                                                      fallbackRequest:[hMan newHttpServerInfoRequest]]];
    if (![serverInfoResp isStatusOk]) {
        Log(LOG_W, @"Failed to get server info: %@", serverInfoResp.statusMessage);
        return serverInfoResp.statusMessage.length > 0 ? serverInfoResp.statusMessage : @"Couldn't reach the PC.";
    }

    [serverInfoResp populateHost:host];
    return nil;
}

+ (NSString*)quitAppOnHost:(TemporaryHost*)host {
    HttpManager* hMan = [[HttpManager alloc] initWithHost:host];
    HttpResponse* quitResponse = [[HttpResponse alloc] init];
    [hMan executeRequestSynchronously:[HttpRequest requestForResponse:quitResponse withUrlRequest:[hMan newQuitAppRequest]]];

    if (quitResponse.statusCode == 200) {
        ServerInfoResponse* serverInfoResp = [[ServerInfoResponse alloc] init];
        [hMan executeRequestSynchronously:[HttpRequest requestForResponse:serverInfoResp
                                                           withUrlRequest:[hMan newServerInfoRequest:false]
                                                            fallbackError:401
                                                          fallbackRequest:[hMan newHttpServerInfoRequest]]];
        if (![serverInfoResp isStatusOk] || [[serverInfoResp getStringTag:@"state"] hasSuffix:@"_SERVER_BUSY"]) {
            // On newer GFE versions, the quit request succeeds even though the app doesn't
            // really quit if another client tries to kill your app.
            quitResponse.statusCode = 599;
        }
        else {
            [serverInfoResp populateHost:host];
        }
    }

    if (quitResponse.statusCode != 200) {
        return @"The app couldn't be quit. If another device started it, quit it from that device.";
    }

    host.currentGame = @"0";
    return nil;
}

+ (NSString*)networkTestResult {
    unsigned int portTestResult = LiTestClientConnectivity(CONN_TEST_SERVER, 443, ML_PORT_FLAG_ALL);

    if (portTestResult == 0) {
        return @"This network doesn't appear to be blocking Moonlight. If you still can't connect, check your PC's firewall settings.";
    }
    else if (portTestResult == ML_TEST_RESULT_INCONCLUSIVE) {
        return @"The test couldn't run because none of Moonlight's test servers were reachable. Check your internet connection and try again.";
    }
    else {
        char blockedPorts[512];
        LiStringifyPortFlags(portTestResult, "\n", blockedPorts, sizeof(blockedPorts));
        return [NSString stringWithFormat:@"This network seems to be blocking Moonlight, so streaming may not work on it.\n\nBlocked ports:\n%s", blockedPorts];
    }
}

+ (BOOL)networkBlocksHostPorts {
    unsigned int portTestResults = LiTestClientConnectivity(CONN_TEST_SERVER, 443,
                                                            ML_PORT_FLAG_TCP_47984 | ML_PORT_FLAG_TCP_47989);
    return portTestResults != ML_TEST_RESULT_INCONCLUSIVE && portTestResults != 0;
}

+ (NSInteger)preferredCodecForSettings:(TemporarySettings*)settings {
    switch (settings.preferredCodec) {
        case CODEC_PREF_H264: return 1;
        case CODEC_PREF_HEVC: return 2;
        case CODEC_PREF_AV1: return 3;
        default: return 0;
    }
}

+ (BOOL)supportsHEVC {
    return VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC);
}

+ (BOOL)supportsAV1 {
    return VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1);
}

+ (BOOL)supportsHDR {
    return [self supportsHEVC] && (AVPlayer.availableHDRModes & AVPlayerHDRModeHDR10) != 0;
}

+ (NSString*)friendlyLaunchFailure:(NSString*)message {
    if ([message rangeOfString:@"permission denied" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        return @"Your PC didn't give this device permission to start apps.\n\nIn Apollo's web UI, open Clients, find this device and allow Launch (and the input types you want).";
    }
    return message;
}

@end
