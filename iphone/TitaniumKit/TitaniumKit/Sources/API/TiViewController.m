/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */

#import "TiViewController.h"
#import "TiApp.h"
#import "TiLayoutQueue.h"
#import "TiSceneRegistry.h"
#import "TiUIWindowProxy.h"

@implementation TiViewController

- (id)initWithViewProxy:(TiViewProxy *)window
{
  if (self = [super init]) {
    _proxy = window;
    [self updateOrientations];
    [TiUtils configureController:self withObject:_proxy];
  }
  return self;
}

- (void)dealloc
{
  RELEASE_TO_NIL(_previewActions);
  [super dealloc];
}

- (NSArray<id<UIPreviewActionItem>> *)previewActionItems
{
  if ([self previewActions] == nil) {
    [self setPreviewActions:[NSArray array]];
  }

  return [self previewActions];
}

- (void)updateOrientations
{
  id object = [_proxy valueForUndefinedKey:@"orientationModes"];
  _supportedOrientations = [TiUtils TiOrientationFlagsFromObject:object];
  if (_supportedOrientations == TiOrientationNone) {
    _supportedOrientations = [[[self owningInstance] controller] getDefaultOrientations];
  }
}

- (TiApp *)owningInstance
{
  if (@available(iOS 13.0, *)) {
    if ([self isViewLoaded]) {
      UIWindow *window = [self view].window;
      if (window != nil) {
        TiApp *app = [[TiSceneRegistry sharedRegistry] appForWindow:window];
        if (app != nil) {
          return app;
        }
      }
    }
    // View not loaded yet — use proxy's owningInstance (via executionContext.host)
    if (_proxy != nil && [_proxy respondsToSelector:@selector(owningInstance)]) {
      TiApp *app = [(id)_proxy owningInstance];
      if (app != nil && [app isKindOfClass:[TiApp class]]) {
        return app;
      }
    }
  }
  return [TiApp app];
}

- (TiViewProxy *)proxy
{
  return _proxy;
}

#ifdef DEVELOPER
- (void)viewWillLayoutSubviews
{
  CGRect bounds = [[self view] bounds];
  NSLog(@"TIVIEWCONTROLLER WILL LAYOUT SUBVIEWS %.1f %.1f", bounds.size.width, bounds.size.height);
  [super viewWillLayoutSubviews];
}
#endif

#ifndef TI_USE_AUTOLAYOUT
- (void)layoutPendingWindow
{
  [TiLayoutQueue layoutProxyIfPending:_proxy];
  if ([_proxy isKindOfClass:[TiUIWindowProxy class]]) {
    // Laying out the window moves its safe area view, which gets queued on its own.
    [TiLayoutQueue layoutProxyIfPending:[(TiUIWindowProxy *)_proxy safeAreaViewProxy]];
  }
}
#endif

- (void)viewDidLayoutSubviews
{
#ifdef DEVELOPER
  CGRect bounds = [[self view] bounds];
  NSLog(@"TIVIEWCONTROLLER DID LAYOUT SUBVIEWS %.1f %.1f", bounds.size.width, bounds.size.height);
#endif
  if (_proxy != nil && !CGRectEqualToRect([_proxy sandboxBounds], [[self view] bounds])) {
    [_proxy parentSizeWillChange];
  }
#ifndef TI_USE_AUTOLAYOUT
  if (_proxy != nil && [self view].window != nil && [_proxy willBeRelaying]) {
    // The size or the safe area changed during this UIKit layout pass (e.g. a tab that is shown for the first
    // time only gets its safe area once it is in the window). Waiting for the layout timer would draw one frame
    // with the old layout, so the content would jump into the safe area afterwards.
    // Only this window is laid out here, everything else that is queued stays with the layout timer.
    [self layoutPendingWindow];
    if ([_proxy willBeRelaying]) {
      // The safe area changed while the window was laid out, which queues the window once more.
      [self layoutPendingWindow];
    }
  }
#endif
  [super viewDidLayoutSubviews];
}

- (BOOL)automaticallyForwardAppearanceAndRotationMethodsToChildViewControllers
{
  return YES;
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)toInterfaceOrientation
{
  return TI_ORIENTATION_ALLOWED(_supportedOrientations, toInterfaceOrientation) ? YES : NO;
}

- (BOOL)shouldAutomaticallyForwardRotationMethods
{
  return YES;
}

- (BOOL)shouldAutomaticallyForwardAppearanceMethods
{
  return YES;
}

- (BOOL)shouldAutorotate
{
  return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations
{
  /*
     If we are in a navigation controller, let us match so it doesn't get freaked
     out in when pushing/popping. We are going to force orientation anyways.
     */
  /*
   TIMOB-28282. Shouldn't UINavigationController.topViewController decide the supported orientation?
   */
  if ([self navigationController] != nil && [[self navigationController] topViewController] != self) {
    return [[[self navigationController] topViewController] supportedInterfaceOrientations];
  }
  // This would be for modal.
  return (UIInterfaceOrientationMask)_supportedOrientations;
}

- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation
{
  return [[[self owningInstance] controller] lastValidOrientation:_supportedOrientations];
}

- (void)loadView
{
  if (_proxy == nil) {
    DebugLog(@"NO PROXY ASSOCIATED WITH VIEWCONTROLLER. RETURNING") return;
  }
  [self updateOrientations];
  [self setHidesBottomBarWhenPushed:[TiUtils boolValue:[_proxy valueForUndefinedKey:@"tabBarHidden"] def:NO]];
  // Always wrap proxy view with a wrapperView.
  // This way proxy always has correct sandbox when laying out
  [_proxy parentWillShow];
  UIView *wrapperView = [[UIView alloc] initWithFrame:[self owningInstance].window.frame];
  wrapperView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [wrapperView addSubview:[_proxy view]];
  [wrapperView bringSubviewToFront:[_proxy view]];
  self.view = wrapperView;
  [wrapperView release];
}

#pragma mark - Appearance & rotation methods

- (void)viewWillAppear:(BOOL)animated
{
  if (_proxy != nil) {
    [_proxy parentWillShow];
    if ([_proxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
      [(id<TiWindowProtocol>)_proxy viewWillAppear:animated];
    }
  }
  [super viewWillAppear:animated];
}

- (void)viewSafeAreaInsetsDidChange
{
  if (_proxy != nil && [_proxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
    [(id<TiWindowProtocol>)_proxy viewSafeAreaInsetsDidChange];
  }
  [super viewSafeAreaInsetsDidChange];
}

- (void)viewWillDisappear:(BOOL)animated
{
  if (_proxy != nil) {
    [_proxy parentWillHide];
    if ([_proxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
      [(id<TiWindowProtocol>)_proxy viewWillDisappear:animated];
    }
  }
  [super viewWillDisappear:animated];
}

- (void)viewDidAppear:(BOOL)animated
{
  if (_proxy != nil && [_proxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
    [(id<TiWindowProtocol>)_proxy viewDidAppear:animated];
  }
  [super viewDidAppear:animated];
}

- (void)viewDidDisappear:(BOOL)animated
{
  if (_proxy != nil && [_proxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
    [(id<TiWindowProtocol>)_proxy viewDidDisappear:animated];
  }
  [super viewDidDisappear:animated];
}

- (void)presentationControllerWillDismiss:(UIPresentationController *)presentationController
{
  if (_proxy != nil && [_proxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
    [(id<TiWindowProtocol>)_proxy presentationControllerWillDismiss:presentationController];
  }
}

- (void)presentationControllerDidDismiss:(UIPresentationController *)presentationController
{
  if (_proxy != nil && [_proxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
    [(id<TiWindowProtocol>)_proxy presentationControllerDidDismiss:presentationController];
  }
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator
{
  if (_proxy != nil && [_proxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
    [(id<TiWindowProtocol>)_proxy viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
  }
  [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
}

- (void)systemLayoutFittingSizeDidChangeForChildContentContainer:(id<UIContentContainer>)container
{
  if (_proxy != nil && [_proxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
    [(id<TiWindowProtocol>)_proxy systemLayoutFittingSizeDidChangeForChildContentContainer:container];
  }
  [super systemLayoutFittingSizeDidChangeForChildContentContainer:container];
}

- (void)willTransitionToTraitCollection:(UITraitCollection *)newCollection withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator
{
  if (_proxy != nil && [_proxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
    [(id<TiWindowProtocol>)_proxy willTransitionToTraitCollection:newCollection withTransitionCoordinator:coordinator];
  }
  [super willTransitionToTraitCollection:newCollection withTransitionCoordinator:coordinator];
}

- (void)preferredContentSizeDidChangeForChildContentContainer:(id<UIContentContainer>)container
{
  if (_proxy != nil && [_proxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
    [(id<TiWindowProtocol>)_proxy preferredContentSizeDidChangeForChildContentContainer:container];
  }
  [super preferredContentSizeDidChangeForChildContentContainer:container];
}

#pragma mark - HomeIndicatorAutoHidden

- (BOOL)prefersHomeIndicatorAutoHidden
{
  if (_proxy != nil && [_proxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
    return [(id<TiWindowProtocol>)_proxy homeIndicatorAutoHide];
  }

  return NO;
}

#pragma mark - Vertical Bar Behavior (iPhone Duo)

#if IS_SDK_IOS_27_1
- (UIVerticalBarBehavior)preferredVerticalBarBehavior
{
  if (_proxy != nil && [_proxy conformsToProtocol:@protocol(TiWindowProtocol)] && [_proxy respondsToSelector:@selector(preferredVerticalBarBehavior)]) {
    return [(id<TiWindowProtocol>)_proxy preferredVerticalBarBehavior] == UIVerticalBarBehaviorDisabled ? UIVerticalBarBehaviorDisabled : UIVerticalBarBehaviorAutomatic;
  }

  return UIVerticalBarBehaviorAutomatic;
}
#endif

- (UIRectEdge)edgesForExtendedLayout
{
  UIRectEdge edges = [super edgesForExtendedLayout];
#if IS_SDK_IOS_27_1
  // With the vertical tab bar, UIKit insets a window that does not extend under the bottom bars
  // by the full height of the tab bar, which leaves the window without any height. The vertical
  // tab bar is at the side of the window, so let the window extend under the bottom edge instead.
  if (@available(iOS 27.1, *)) {
    UIViewController *rootController = self.viewIfLoaded.window.rootViewController;
    if (self.tabBarController != nil
        && self.traitCollection.verticalBarEdge != UIVerticalBarEdgeUnspecified
        && rootController.preferredVerticalBarBehavior != UIVerticalBarBehaviorDisabled) {
      edges |= UIRectEdgeBottom;
    }
  }
#endif
  return edges;
}

#pragma mark - Status Bar Appearance

- (BOOL)prefersStatusBarHidden
{
  if (_proxy != nil && [_proxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
    return [(id<TiWindowProtocol>)_proxy hidesStatusBar];
  }

  return NO;
}

- (UIStatusBarStyle)preferredStatusBarStyle
{
  if (_proxy != nil && [_proxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
    return [(id<TiWindowProtocol>)_proxy preferredStatusBarStyle];
  }

  if ([[[self owningInstance] controller] topContainerController] != nil) {
    // Prefer the style of the most recent view controller.
    return [[[[self owningInstance] controller] topContainerController] preferredStatusBarStyle];
  }

  return UIStatusBarStyleDefault;
}

- (BOOL)modalPresentationCapturesStatusBarAppearance
{
  return YES;
}

- (UIStatusBarAnimation)preferredStatusBarUpdateAnimation
{
  return UIStatusBarAnimationNone;
}
- (BOOL)disablesAutomaticKeyboardDismissal
{
  return NO;
}
@end
