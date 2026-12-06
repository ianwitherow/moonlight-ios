//
//  SettingsViewController.h
//  Moonlight
//
//  Created by Diego Waxemberg on 10/27/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import <UIKit/UIKit.h>
#import "AppDelegate.h"

@interface SettingsViewController : UIViewController
@property (strong, nonatomic) IBOutlet UILabel *bitrateLabel;
@property (strong, nonatomic) IBOutlet UISlider *bitrateSlider;
@property (strong, nonatomic) IBOutlet UISegmentedControl *framerateSelector;
@property (strong, nonatomic) IBOutlet UISegmentedControl *resolutionSelector;
@property (strong, nonatomic) IBOutlet UIView *resolutionDisplayView;
@property (strong, nonatomic) IBOutlet UISegmentedControl *touchModeSelector;
@property (strong, nonatomic) IBOutlet UISegmentedControl *onscreenControlSelector;
@property (strong, nonatomic) IBOutlet UISegmentedControl *optimizeSettingsSelector;
@property (strong, nonatomic) IBOutlet UISegmentedControl *multiControllerSelector;
@property (strong, nonatomic) IBOutlet UISegmentedControl *swapABXYButtonsSelector;
@property (strong, nonatomic) IBOutlet UISegmentedControl *audioOnPCSelector;
@property (strong, nonatomic) IBOutlet UISegmentedControl *codecSelector;
@property (strong, nonatomic) IBOutlet UISegmentedControl *hdrSelector;
@property (strong, nonatomic) IBOutlet UISegmentedControl *framePacingSelector;
@property (strong, nonatomic) IBOutlet UISegmentedControl *btMouseSelector;
@property (strong, nonatomic) IBOutlet UISegmentedControl *statsOverlaySelector;
@property (strong, nonatomic) IBOutlet UIScrollView *scrollView;

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunguarded-availability"

// This is okay because it's just an enum and access uses @available checks
@property(nonatomic) UIUserInterfaceStyle overrideUserInterfaceStyle;

#pragma clang diagnostic pop

- (void) saveSettings;

#if !TARGET_OS_TV
// If the user picked one of the screen-sized resolutions, returns the stream size
// for the screen the window is on right now. iPhone Duo changes screens when it
// folds or unfolds, so the size saved in settings may belong to the other screen.
+ (BOOL) getScreenMatchedStreamSize:(CGSize*)size forWindow:(UIWindow*)window;

// The stream size that a screen-sized resolution gives on the window's screen right now
+ (CGSize) screenStreamSizeForWindow:(UIWindow*)window excludeSafeArea:(BOOL)excludeSafeArea;

// Which screen-sized resolution is selected: 0 none, 1 safe area, 2 full screen
+ (NSInteger) screenMatchMode;
+ (void) setScreenMatchMode:(NSInteger)mode;
// Render scale for screen-matched resolutions, as a percentage (25-100)
+ (NSInteger) screenMatchScale;
+ (void) setScreenMatchScale:(NSInteger)scale;
#endif

@end
