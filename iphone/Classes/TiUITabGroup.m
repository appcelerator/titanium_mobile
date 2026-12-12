/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */
#ifdef USE_TI_UITAB

#import "TiUITabGroup.h"
#import "TiUITabGroupProxy.h"
#import "TiUITabProxy.h"
#import <TitaniumKit/TiApp.h>
#import <TitaniumKit/TiColor.h>
#import <TitaniumKit/TiUtils.h>

@implementation TiUITabGroup

DEFINE_EXCEPTIONS

#ifdef TI_USE_AUTOLAYOUT
- (void)initializeTiLayoutView
{
  [super initializeTiLayoutView];
  [self setDefaultHeight:TiDimensionAutoFill];
  [self setDefaultWidth:TiDimensionAutoFill];
}
#endif

- (void)dealloc
{
  RELEASE_TO_NIL(controller);
  RELEASE_TO_NIL(focusedTabProxy);
  RELEASE_TO_NIL(barColor);
  RELEASE_TO_NIL(navTintColor);
  RELEASE_TO_NIL(theAttributes)
  [super dealloc];
}

- (UITabBarController *)tabController
{
  if (controller == nil) {
    controller = [[UITabBarController alloc] init];
    controller.delegate = self;
    controller.moreNavigationController.delegate = self;
    [TiUtils configureController:controller withObject:self.proxy];
    if ([TiUtils isIOSVersionOrGreater:@"15.0"]) {
      UITabBarAppearance *appearance = controller.tabBar.standardAppearance;
      [appearance configureWithDefaultBackground];
      appearance.backgroundColor = UIColor.clearColor;
      controller.tabBar.scrollEdgeAppearance = appearance;
    }

    // force tab bar to bottom position (as before iPadOS 18 and on iPhone)
    if ([TiUtils isIOSVersionOrGreater:@"18.0"] && [TiUtils isIPad]) {
      BOOL forceBottomPosition = [TiUtils boolValue:[self.proxy valueForUndefinedKey:@"forceBottomPosition"] def:NO];
      if (forceBottomPosition) {
        controller.traitOverrides.horizontalSizeClass = UIUserInterfaceSizeClassCompact;
      }
    }
  }
  return controller;
}

- (id)accessibilityElement
{
  return [self tabbar];
}

- (UITabBar *)tabbar
{
  return [self tabController].tabBar;
}

- (int)findIndexForTab:(TiProxy *)proxy
{
  if (proxy != nil) {
    int index = 0;
    for (UINavigationController *tc in controller.viewControllers) {
      if (tc.delegate == (id)proxy) {
        return index;
      }
      index++;
    }
  }
  return -1;
}

- (void)frameSizeChanged:(CGRect)frame bounds:(CGRect)bounds
{
  if ([controller isViewLoaded]) {
    [[controller view] setFrame:bounds];
  }
  [super frameSizeChanged:frame bounds:bounds];
}

#pragma mark Dispatching focus change

- (void)handleWillShowTab:(TiUITabProxy *)newFocus
{
  if (focusedTabProxy != newFocus) {
    [focusedTabProxy handleWillBlur];
    [newFocus handleWillFocus];
  }
}

- (void)handleDidShowTab:(TiUITabProxy *)newFocus selected:(BOOL)selected
{
  // Do nothing if no tabs are being focused or blurred (or the window is opening)
  if (focusedTabProxy == nil && newFocus == nil) {
    // TIMOB-10796. Ensure activeTab is set to focused on early return
    if (focusedTabProxy != nil) {
      [self.proxy replaceValue:focusedTabProxy forKey:@"activeTab" notification:NO];
    }
    return;
  }

  // FIXME: COmbine with focusEvent! That one builds the very first focus event
  // This builds later ones
  NSMutableDictionary *event = [NSMutableDictionary dictionaryWithCapacity:4];

  NSArray *tabArray = [controller viewControllers];

  NSInteger previousIndex = 0;
  NSInteger index = 0;

  if ([self.proxy valueForKey:@"index"] > 0) {
    index = -1;
  }

  if ([self.proxy valueForKey:@"previousIndex"] > 0) {
    previousIndex = -1;
  }

  if (focusedTabProxy != nil) {
    [event setObject:focusedTabProxy forKey:@"previousTab"];
    previousIndex = [tabArray indexOfObject:[(TiUITabProxy *)focusedTabProxy controller]];
  }

  if (newFocus != nil) {
    [event setObject:newFocus forKey:@"tab"];
    index = [tabArray indexOfObject:[(TiUITabProxy *)newFocus controller]];
  }

  [event setObject:NUMINTEGER(previousIndex) forKey:@"previousIndex"];
  [event setObject:NUMINTEGER(index) forKey:@"index"];

  if ([self.proxy _hasListeners:@"blur"]) {
    [self.proxy fireEvent:@"blur" withObject:event];
  }

  [focusedTabProxy handleDidBlur:event];
  [focusedTabProxy replaceValue:[NSNumber numberWithBool:NO] forKey:@"active" notification:NO];

  RELEASE_TO_NIL(focusedTabProxy);
  focusedTabProxy = [newFocus retain];
  [self.proxy replaceValue:focusedTabProxy forKey:@"activeTab" notification:NO];
  [focusedTabProxy replaceValue:[NSNumber numberWithBool:YES] forKey:@"active" notification:NO];

  // If we're in the middle of opening, the focus happens once the tabgroup is opened
  if (![(TiWindowProxy *)[self proxy] opening]) {
    if ([self.proxy _hasListeners:@"focus"]) {
      [self.proxy fireEvent:@"focus" withObject:event];
    }
  }
  // TIMOB-15187. Don't fire focus of tabs if proxy does not have focus
  if ([(TiUITabGroupProxy *)[self proxy] canFocusTabs]) {
    [focusedTabProxy handleDidFocus:event];
  }

  if (selected) {
    [focusedTabProxy handleDidSelect:event];
  }
}

#pragma mark More tab delegate

- (void)updateMoreBar:(UINavigationController *)moreController
{
  UIColor *theColor = [TiUtils barColorForColor:barColor];
  UIBarStyle navBarStyle = [TiUtils barStyleForColor:barColor];
  UIColor *nTintColor = [navTintColor color];
  BOOL translucent = [TiUtils boolValue:[self.proxy valueForUndefinedKey:@"translucent"] def:YES];

  // Update the UINavigationBar appearance
  [[UINavigationBar appearanceWhenContainedInInstancesOfClasses:@[ [UITabBarController class] ]] setBarStyle:navBarStyle];
  [[UINavigationBar appearanceWhenContainedInInstancesOfClasses:@[ [UITabBarController class] ]] setTitleTextAttributes:theAttributes];
  [[UINavigationBar appearanceWhenContainedInInstancesOfClasses:@[ [UITabBarController class] ]] setBarTintColor:theColor];
  [[UINavigationBar appearanceWhenContainedInInstancesOfClasses:@[ [UITabBarController class] ]] setTintColor:nTintColor];

  if ([[moreController viewControllers] count] != 1) {
    return;
  }
  // Update the actual nav bar here in case the windows changed the stuff.
  UINavigationBar *navBar = [moreController navigationBar];
  [navBar setBarStyle:navBarStyle];
  [navBar setTitleTextAttributes:theAttributes];
  [navBar setTranslucent:translucent];
  [navBar setBarTintColor:theColor];
  [navBar setTintColor:nTintColor];
}

- (void)setEditButton:(UINavigationController *)moreController
{
  if ([[moreController viewControllers] count] == 1) {
    UINavigationBar *navBar = [moreController navigationBar];
    UINavigationItem *navItem = [navBar topItem];
    UIBarButtonItem *editButton = [navItem rightBarButtonItem];
    if (editTitle != nil) {
      editButton.title = editTitle;
    } else {
      // TODO: Need to get the localized value here
      editButton.title = NSLocalizedString(@"Edit", @"Edit");
    }
  }
}

- (void)removeEditButton:(UINavigationController *)moreController
{
  if ([[moreController viewControllers] count] == 1) {
    UINavigationBar *navBar = [moreController navigationBar];
    UINavigationItem *navItem = [navBar topItem];
    [navItem setRightBarButtonItem:nil];
  }
}

#ifdef USE_TI_UIIOSTRANSITIONANIMATION
- (id<UIViewControllerAnimatedTransitioning>)navigationController:(UINavigationController *)navigationController
                                  animationControllerForOperation:(UINavigationControllerOperation)operation
                                               fromViewController:(UIViewController *)fromVC
                                                 toViewController:(UIViewController *)toVC
{
  if ([toVC isKindOfClass:[TiViewController class]]) {
    TiViewController *toViewController = (TiViewController *)toVC;
    if ([[toViewController proxy] isKindOfClass:[TiWindowProxy class]]) {
      TiWindowProxy *windowProxy = (TiWindowProxy *)[toViewController proxy];
      return [windowProxy transitionAnimation];
    }
  }
  return nil;
}
#endif

- (void)navigationController:(UINavigationController *)navigationController willShowViewController:(UIViewController *)viewController animated:(BOOL)animated
{
  NSArray *moreViewControllerStack = [navigationController viewControllers];
  NSUInteger stackHeight = [moreViewControllerStack count];
  if (stackHeight > 1) {
    UIViewController *rootController = [moreViewControllerStack objectAtIndex:1];
    if ([rootController respondsToSelector:@selector(proxy)]) {
      id theProxy = [(id)rootController proxy];
      if ([theProxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
        TiUITabProxy *tabProxy = (TiUITabProxy *)[(id)theProxy tab];
        [tabProxy handleWillShowViewController:viewController animated:animated];
      } else {
        DebugLog(@"[ERROR] The view controller is not hosting a window proxy. Can not find tab.");
      }
    } else {
      DebugLog(@"[ERROR] The view controller does not respond to selector proxy. Can not find window");
    }
  } else {
    [self handleWillShowTab:nil];
    [self updateMoreBar:navigationController];
    if (allowConfiguration) {
      [self setEditButton:navigationController];
    }
    // However, under iOS 4, we have to manage the appearance/disappearance of the edit button ourselves.
    else {
      [self removeEditButton:navigationController];
    }
  }
}

- (void)navigationController:(UINavigationController *)navigationController didShowViewController:(UIViewController *)viewController animated:(BOOL)animated
{
  NSArray *moreViewControllerStack = [navigationController viewControllers];
  NSUInteger stackHeight = [moreViewControllerStack count];
  if (stackHeight < 2) { // No more faux roots.
    if (focusedTabProxy != nil) {
      [self handleDidShowTab:nil selected:NO];
    }
    // Ensure that the moreController has only top edge extended
    [TiUtils configureController:viewController withObject:[NSDictionary dictionaryWithObject:NUMINT(1) forKey:@"extendEdges"]];
    return;
  }

  UIViewController *rootController = [moreViewControllerStack objectAtIndex:1];
  TiUITabProxy *tabProxy = nil;
  if ([rootController respondsToSelector:@selector(proxy)]) {
    id theProxy = [(id)rootController proxy];
    if ([theProxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
      tabProxy = (TiUITabProxy *)[(id)theProxy tab];
    } else {
      DebugLog(@"[ERROR] The view controller is not hosting a window proxy. Can not find tab.");
      return;
    }
  } else {
    DebugLog(@"[ERROR] The view controller does not respond to selector proxy. Can not find window");
    return;
  }

  if (stackHeight == 2) { // One for the picker, one for the faux root.
    if (tabProxy != focusedTabProxy) {
      [self handleDidShowTab:tabProxy selected:YES];
    }
  }

  [tabProxy handleDidShowViewController:viewController animated:animated];
}

#pragma mark TabBarController Delegates

- (BOOL)tabBarController:(UITabBarController *)tabBarController shouldSelectViewController:(UIViewController *)viewController
{
  TiUITabProxy *target = nil;
  if ([tabBarController moreNavigationController] == viewController) {
    NSArray *moreViewControllerStack = [(UINavigationController *)viewController viewControllers];
    if ([moreViewControllerStack count] > 1) {
      UIViewController *rootController = [moreViewControllerStack objectAtIndex:1];
      if ([rootController respondsToSelector:@selector(proxy)]) {
        id theProxy = [(id)rootController proxy];
        if ([theProxy conformsToProtocol:@protocol(TiWindowProtocol)]) {
          target = (TiUITabProxy *)[(id)theProxy tab];
        } else {
          DebugLog(@"[ERROR] The view controller is not hosting a window proxy. Can not find tab.");
        }
      } else {
        DebugLog(@"[ERROR] The view controller does not respond to selector proxy. Can not find window");
      }
    }
  } else {
    target = (TiUITabProxy *)[(UINavigationController *)viewController delegate];
  }

  [self handleWillShowTab:target];

  return YES;
}

- (void)tabBarController:(UITabBarController *)tabBarController didSelectViewController:(UIViewController *)viewController
{
  // TIMOB-24663: Previous implementations nil'd the VC and then passed it, which is invalid.
  // Now we check if the VC should be passed and if not we pass nil instead of nilling the VC itself.
  BOOL shouldPassVC = YES;

  if ([tabBarController moreNavigationController] == viewController) {
    if (self != [(UINavigationController *)viewController delegate]) {
      [(UINavigationController *)viewController setDelegate:self];
    }
    NSArray *moreViewControllerStack = [(UINavigationController *)viewController viewControllers];
    NSUInteger stackCount = [moreViewControllerStack count];
    if (stackCount > 1) {
      viewController = [moreViewControllerStack objectAtIndex:1];
    } else {
      [self updateMoreBar:(UINavigationController *)viewController];
      shouldPassVC = NO;
    }
  }

  [self handleDidShowTab:shouldPassVC ? (TiUITabProxy *)[(UINavigationController *)viewController delegate] : nil selected:YES];
}

- (void)tabBarController:(UITabBarController *)tabBarController didEndCustomizingViewControllers:(NSArray *)viewControllers changed:(BOOL)changed
{
  if (changed) {
    NSMutableArray *tabProxies = [NSMutableArray arrayWithCapacity:[viewControllers count]];
    for (UINavigationController *controller_ in viewControllers) {
      id delegate = [controller_ delegate];
      if ([delegate isKindOfClass:[TiUITabProxy class]]) {
        TiUITabProxy *tabProxy = (TiUITabProxy *)delegate;
        [tabProxies addObject:tabProxy];
      }
    }

    // We do it this way to reset the 'tabs' array on the proxy without changing the active
    // controller.  The SDK documentation actually conflicts itself on whether or not the 'more' tab
    // can be manually reselected anyway.
    [(TiUITabGroupProxy *)[self proxy] _resetTabArray:tabProxies];
  }
}

- (void)setTabBarVisible_:(id)value
{
  BOOL isiOS17OrLower = [TiUtils isIOSVersionLower:@"18.0"];
  if (isiOS17OrLower) {
    DEPRECATED_REPLACED_REMOVED(@"UI.TabGroup.tabBarVisible animation on iOS < 18 is",
        @"12.7.0", @"13.0.0",
        @"UI.TabGroup.showTabBar/hideTabBar methods.");
  }

  [self hideTabBar:![TiUtils boolValue:value def:YES] animated:isiOS17OrLower];
}

- (void)hideTabBar:(BOOL)hidden animated:(BOOL)animated
{
  if (@available(iOS 18.0, *)) {
    [self.tabController setTabBarHidden:hidden animated:animated];
    return;
  }

  if (!animated) {
    self.tabController.tabBar.hidden = hidden;
    return;
  }

  if (isTabBarHidden == hidden) {
    return;
  }

  CGRect frame = self.tabController.tabBar.frame;
  CGFloat height = frame.size.height;

  [UIView animateWithDuration:0.3
      animations:^{
        self.tabController.tabBar.frame = CGRectOffset(frame, 0, hidden ? height : -height);
      }
      completion:^(BOOL finished) {
        if (finished) {
          isTabBarHidden = hidden;

          // Adjust the bottom padding for the current tab view.
          CGRect viewFrame = self.tabController.view.frame;
          CGFloat viewHeight = viewFrame.size.height + (hidden ? height : -height);
          self.tabController.view.frame = CGRectMake(0, 0, viewFrame.size.width, viewHeight);
        }
      }];
}

#if IS_SDK_IOS_26
- (void)setBottomAccessoryView_:(id)bottomAccessoryViewProxy
{
  if (bottomAccessoryView != nil) {
    [self.proxy forgetProxy:bottomAccessoryView.proxy];
    RELEASE_TO_NIL(bottomAccessoryView);
  }

  if (bottomAccessoryViewProxy == [NSNull null]) {
    [[self tabController] setBottomAccessory:nil];
    return;
  }

  [self.proxy rememberProxy:bottomAccessoryViewProxy];

  bottomAccessoryView = [(TiViewProxy *)bottomAccessoryViewProxy view];
  [bottomAccessoryView retain];

  UITabAccessory *tabAccessory = [[UITabAccessory alloc] initWithContentView:bottomAccessoryView];
  [[self tabController] setBottomAccessory:tabAccessory animated:NO];
}

- (void)setMinimizeBehavior_:(NSNumber *)minimizeBehavior
{
  [[self tabController] setTabBarMinimizeBehavior:minimizeBehavior.integerValue];
}
#endif

- (void)setTabsBackgroundColor_:(id)value
{
  TiColor *color = [TiUtils colorValue:value];
  UITabBar *tabBar = [controller tabBar];
  // A nil tintColor is fine, too.
  [tabBar setBarTintColor:[color color]];
  if ([TiUtils isIOSVersionOrGreater:@"15.0"]) {
    // Update main tab bar's appearance.
    tabBar.standardAppearance.backgroundColor = [color color];
    tabBar.scrollEdgeAppearance.backgroundColor = [color color];

    // We must also update each tab in case they override main tab bar's appearance.
    id tabs = [[self proxy] valueForKey:@"tabs"];
    if ([tabs isKindOfClass:[NSArray class]]) {
      for (TiUITabProxy *tabProxy in (NSArray *)tabs) {
        [tabProxy updateTabBarItem];
      }
    }
  }
}

- (void)setTabsTintColor_:(id)value
{
  [[controller tabBar] setTintColor:[[TiUtils colorValue:value] color]];
}

- (void)setUnselectedItemTintColor_:(id)value
{
  [[controller tabBar] setUnselectedItemTintColor:[[TiUtils colorValue:value] color]];
}

- (void)setTabsTranslucent_:(id)value
{
  BOOL tabsTranslucent = [TiUtils boolValue:value def:YES];
  controller.tabBar.translucent = tabsTranslucent;
}

- (void)setTabsBackgroundImage_:(id)value
{
  controller.tabBar.backgroundImage = [self loadImage:value];
}

- (void)setActiveTabBackgroundImage_:(id)value
{
  controller.tabBar.selectionIndicatorImage = [self loadImage:value];
}

- (void)setShadowImage_:(id)value
{
  // Because we still support XCode 4.3, we cannot use the shadowImage property
  [controller.tabBar setShadowImage:[self loadImage:value]];
}

- (void)setActiveTabIconTint_:(id)value
{
  TiColor *color = [TiUtils colorValue:value];
  // A nil tintColor is fine, too.
  controller.tabBar.tintColor = color.color;
}

#pragma mark Public APIs

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator
{
  [controller viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
}

- (void)willTransitionToTraitCollection:(UITraitCollection *)newCollection withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator
{
  [controller willTransitionToTraitCollection:newCollection withTransitionCoordinator:coordinator];
}

- (void)systemLayoutFittingSizeDidChangeForChildContentContainer:(id<UIContentContainer>)container
{
  [controller systemLayoutFittingSizeDidChangeForChildContentContainer:container];
}

- (void)preferredContentSizeDidChangeForChildContentContainer:(id<UIContentContainer>)container
{
  [controller preferredContentSizeDidChangeForChildContentContainer:container];
}

- (void)setTranslucent_:(id)value
{
  [[self proxy] replaceValue:value forKey:@"translucent" notification:NO];
  [self updateMoreBar:[controller moreNavigationController]];
}

- (void)setBarColor_:(id)value
{
  [barColor release];
  barColor = [[TiUtils colorValue:value] retain];
  [self.proxy replaceValue:value forKey:@"barColor" notification:NO];
  [self updateMoreBar:[controller moreNavigationController]];
}

- (void)setTitleAttributes_:(id)args
{
  ENSURE_SINGLE_ARG_OR_NIL(args, NSDictionary);
  [self.proxy replaceValue:args forKey:@"titleAttributes" notification:NO];
  RELEASE_TO_NIL(theAttributes)
  if (args != nil) {
    theAttributes = [[NSMutableDictionary dictionary] retain];
    if ([args objectForKey:@"color"] != nil) {
      UIColor *theColor = [[TiUtils colorValue:@"color" properties:args] _color];
      if (theColor != nil) {
        [theAttributes setObject:theColor forKey:NSForegroundColorAttributeName];
      }
    }
    if ([args objectForKey:@"shadow"] != nil) {
      NSShadow *shadow = [TiUtils shadowValue:[args objectForKey:@"shadow"]];
      if (shadow != nil) {
        [theAttributes setObject:shadow forKey:NSShadowAttributeName];
      }
    }

    if ([args objectForKey:@"font"] != nil) {
      UIFont *theFont = [[TiUtils fontValue:[args objectForKey:@"font"] def:nil] font];
      if (theFont != nil) {
        [theAttributes setObject:theFont forKey:NSFontAttributeName];
      }
    }

    if ([theAttributes count] == 0) {
      RELEASE_TO_NIL(theAttributes)
    }
  }
  [self updateMoreBar:[controller moreNavigationController]];
}

- (void)setNavTintColor_:(id)value
{
  [navTintColor release];
  navTintColor = [[TiUtils colorValue:value] retain];
  [self.proxy replaceValue:value forKey:@"navTintColor" notification:NO];
  [self updateMoreBar:[controller moreNavigationController]];
}

- (void)setActiveTab_:(id)value
{
  UIViewController *active = nil;

  if (controller == nil) {
    return;
  }
  if ([value isKindOfClass:[TiUITabProxy class]]) {

    TiUITabProxy *tab = (TiUITabProxy *)value;
    for (UIViewController *c in [self tabController].viewControllers) {
      if ([[tab controller] isEqual:c]) {
        active = c;
        break;
      }
    }
  } else if (value != nil) {
    int index = [TiUtils intValue:value];
    if (index >= 0 && index < [[self tabController].viewControllers count]) {
      active = [[self tabController].viewControllers objectAtIndex:index];
    }
  }
  if (active == nil && [self tabController].viewControllers.count > 0) {
    active = [self tabController].selectedViewController;
  }
  if (active == nil) {
    DebugLog(@"setActiveTab called but active view controller could not be determined");
  } else {
    [self tabController].selectedViewController = active;
  }
  [self tabBarController:[self tabController] didSelectViewController:active];
}

- (void)setAllowUserCustomization_:(id)value
{
  allowConfiguration = [TiUtils boolValue:value def:YES];
  if (allowConfiguration) {
    [self tabController].customizableViewControllers = [self tabController].viewControllers;
    [self setEditButton:[controller moreNavigationController]];
  } else {
    [self tabController].customizableViewControllers = nil;
    [self removeEditButton:[controller moreNavigationController]];
  }
}

- (void)setEditButtonTitle_:(id)value
{
  editTitle = [TiUtils stringValue:value];
  [self setEditButton:[controller moreNavigationController]];
}

- (void)setTabs_:(id)tabs
{
  ENSURE_TYPE_OR_NIL(tabs, NSArray);

  if (tabs != nil && [tabs count] > 0) {
    NSMutableArray *controllers = [[NSMutableArray alloc] init];
    id thisTab = [[self proxy] valueForKey:@"activeTab"];

    TiUITabProxy *theActiveTab = nil;

    if (thisTab != nil && thisTab != [NSNull null]) {
      if (![thisTab isKindOfClass:[TiUITabProxy class]]) {
        int index = [TiUtils intValue:thisTab];
        if (index < [tabs count]) {
          theActiveTab = [tabs objectAtIndex:index];
        }
      } else {
        if ([tabs containsObject:thisTab]) {
          theActiveTab = thisTab;
        }
      }
    }

    for (TiUITabProxy *tabProxy in tabs) {
      [controllers addObject:[tabProxy controller]];
      if ([TiUtils boolValue:[tabProxy valueForKey:@"active"]]) {
        RELEASE_TO_NIL(focusedTabProxy);
        focusedTabProxy = [tabProxy retain];
      }
    }

    if (theActiveTab != nil && focusedTabProxy != theActiveTab) {
      RELEASE_TO_NIL(focusedTabProxy);
      focusedTabProxy = [theActiveTab retain];
    }

    self.tabController.viewControllers = controllers;

    if (focusedTabProxy != nil && ![tabs containsObject:focusedTabProxy]) {
      if (theActiveTab != nil) {
        [self setActiveTab_:theActiveTab];
      } else {
        DebugLog(@"[WARN] ActiveTab property points to tab not in list. Ignoring");
        RELEASE_TO_NIL(focusedTabProxy);
      }
    }

    [controllers release];
  } else {
    RELEASE_TO_NIL(focusedTabProxy);
    [self tabController].viewControllers = nil;
  }

  [self.proxy replaceValue:focusedTabProxy forKey:@"activeTab" notification:YES];
  [self setAllowUserCustomization_:[NSNumber numberWithBool:allowConfiguration]];
}

- (void)open:(id)args
{
  TiThreadPerformOnMainThread(
      ^{
        isTabBarHidden = NO;
        UIViewController *parentController = [self.proxy windowHoldingController];
        // The tab controller is already attached if the tab group appeared before this block ran
        // (see -[TiUITabGroupProxy viewWillAppear:]), e.g. as the root window of a NavigationWindow.
        BOOL needsAttach = (self.tabController.parentViewController != parentController);
        if (needsAttach) {
          [parentController addChildViewController:self.tabController];
        }
        [self addSubview:self.tabController.view];
        self.tabController.view.frame = self.bounds;
        if (needsAttach) {
          [self.tabController didMoveToParentViewController:parentController];
        }
      },
      NO);
}

- (void)close:(id)args
{
  if (controller != nil) {
    controller.viewControllers = nil;
    [controller willMoveToParentViewController:nil];
    [controller.view removeFromSuperview];
    [controller removeFromParentViewController];
  }

  RELEASE_TO_NIL(controller);
}

// This is the focus event we fire on initial open, or when the TabGroup gets focus
// Note that handleDidShowTab builds the more complex event for switching tabs
// (and also fires a blur event)
- (NSDictionary *)focusEvent
{
  NSArray *tabArray = [controller viewControllers];
  NSInteger index = 0;
  if (focusedTabProxy != nil) {
    index = [tabArray indexOfObject:[(TiUITabProxy *)focusedTabProxy controller]];
  }
  return @{
    @"tab" : NULL_IF_NIL(focusedTabProxy),
    @"index" : NUMINTEGER(index),
    @"previousIndex" : NUMINT(-1),
    @"previousTab" : [NSNull null]
  };
}

@end

#endif
