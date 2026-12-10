/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */

#import "TiUIWindowProxy.h"
#import "ImageLoader.h"
#import "TiApp.h"
#import "TiComplexValue.h"
#import "TiLayoutQueue.h"
#import "TiUIViewProxy.h"
#import "Webcolor.h"

// this is how long we should wait on the new JS context to be loaded
// holding the UI thread before we return during an window open. we
// attempt to hold it for a small period of time to allow the window
// to loaded before we return from the open such that the paint will be
// much smoother on the new window during a tab transition
#define EXTERNAL_JS_WAIT_TIME (150 / 1000)

/**
 * This class is a helper that will be used when we have an external
 * window w/ JS so that we can attempt to wait for the window context
 * to be fully loaded on the UI thread (since JS runs in a different
 * thread) and attempt to wait up til EXTERNAL_JS_WAIT_TIME before
 * timing out. If timed out, will go ahead and start opening the window
 * and as the JS context finishes, will continue opening from there -
 * this has a nice effect of immediately opening if fast but not delaying
 * if slow (so you get weird button delay effects for example)
 *
 */

@interface TiUIWindowProxyLatch : NSObject {
  dispatch_semaphore_t semaphore;
  dispatch_queue_t stateQueue;
  TiUIWindowProxy *window;
  id args;
  BOOL completed;
  BOOL timedOut;
}
@end

@implementation TiUIWindowProxyLatch

- (id)initWithTiWindow:(id)window_ args:(id)args_
{
  if (self = [super init]) {
    window = [window_ retain];
    args = [args_ retain];
    semaphore = dispatch_semaphore_create(0);
    stateQueue = dispatch_queue_create("ti.window.latch", DISPATCH_QUEUE_SERIAL);
  }
  return self;
}

- (void)dealloc
{
  if (semaphore) {
    dispatch_release(semaphore);
  }
  if (stateQueue) {
    dispatch_release(stateQueue);
  }
  RELEASE_TO_NIL(window);
  RELEASE_TO_NIL(args);
  [super dealloc];
}

- (void)booted:(id)arg
{
  __block BOOL shouldBoot = NO;
  dispatch_sync(stateQueue, ^{
    completed = YES;
    if (timedOut) {
      shouldBoot = YES;
    }
  });
  dispatch_semaphore_signal(semaphore);
  if (shouldBoot) {
    [window boot:YES args:args];
  }
}

- (BOOL)waitForBoot
{
  __block BOOL alreadyCompleted = NO;
  dispatch_sync(stateQueue, ^{
    alreadyCompleted = completed;
  });

  if (alreadyCompleted) {
    return YES;
  }

  dispatch_time_t timeout_time = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(EXTERNAL_JS_WAIT_TIME * NSEC_PER_SEC));
  long result = dispatch_semaphore_wait(semaphore, timeout_time);

  if (result != 0) {
    // Timed out
    dispatch_sync(stateQueue, ^{
      timedOut = YES;
    });
    return NO;
  }
  return YES;
}

@end

// Implemented by TiViewProxy, but not declared in a public header
@interface TiWindowProxy (ListenerHooks)
- (void)_listenerAdded:(NSString *)type count:(int)count;
- (void)_listenerRemoved:(NSString *)type count:(int)count;
@end

@implementation TiUIWindowProxy

- (void)_destroy
{
  // Only the first call, from the context shutdown, may still close the window. The root window
  // of a tab refuses to close there, so it is still "opened" when it is finally freed with the
  // JS VM, long after its tab and controller are gone. The second call from dealloc must not
  // touch them anymore.
  if (!closing && opened && ![self destroyed]) {
    TiThreadPerformOnMainThread(
        ^{
          [self close:nil];
        },
        YES);
  }

  TiThreadPerformOnMainThread(
      ^{
        [barImageView removeFromSuperview];
        RELEASE_TO_NIL(barImageView);
      },
      YES);

  if (context != nil) {
    [context shutdown:nil];
    RELEASE_TO_NIL(context);
  }
  RELEASE_TO_NIL(oldBaseURL);
  RELEASE_TO_NIL(latch);
  [super _destroy];
}

- (void)_configure
{
  [self replaceValue:nil forKey:@"barColor" notification:NO];
  [self replaceValue:nil forKey:@"navTintColor" notification:NO];
  [self replaceValue:nil forKey:@"barImage" notification:NO];
  [self replaceValue:nil forKey:@"translucent" notification:NO];
  [self replaceValue:nil forKey:@"titleAttributes" notification:NO];
  [self replaceValue:NUMBOOL(NO) forKey:@"tabBarHidden" notification:NO];
  [self replaceValue:NUMBOOL(NO) forKey:@"navBarHidden" notification:NO];
  [self replaceValue:NUMBOOL(NO) forKey:@"hidesBarsOnSwipe" notification:NO];
  [self replaceValue:NUMBOOL(NO) forKey:@"hidesBarsOnTap" notification:NO];
  [self replaceValue:NUMBOOL(NO) forKey:@"hidesBarsWhenKeyboardAppears" notification:NO];
  [self replaceValue:NUMBOOL(NO) forKey:@"hidesBackButton" notification:NO];
  [super _configure];
}

- (NSString *)apiName
{
  return @"Ti.UI.Window";
}

- (void)dealloc
{
  self.safeAreaViewProxy = nil;
  RELEASE_TO_NIL(barImageView);
  RELEASE_TO_NIL(lastReservedRegions);
  [super dealloc];
}

#pragma mark - Reserved regions (iPhone Duo, iOS 27.1+)

// Must be called on the main thread
- (NSArray *)currentReservedRegions
{
#if IS_SDK_IOS_27_1
  if (@available(iOS 27.1, *)) {
    if (![self viewAttached]) {
      return @[];
    }

    UIView *windowView = [self view];
    NSArray<NSString *> *names = @[ @"division", @"occlusion" ];
    NSArray<UIViewReservedRegionKind *> *kinds = @[ [UIViewReservedRegionKind divisionRegionKind], [UIViewReservedRegionKind occlusionRegionKind] ];
    NSMutableArray *regions = [NSMutableArray array];

    for (NSUInteger i = 0; i < kinds.count; i++) {
      NSArray<UIViewReservedRegion *> *regionsOfKind = [windowView reservedRegionsOfKind:kinds[i] options:UIViewReservedRegionQueryOptionsIncludeInactive];
      for (UIViewReservedRegion *region in regionsOfKind) {
        UIEdgeInsets margins = region.margins;
        [regions addObject:@{
          @"kind" : names[i],
          @"active" : @(region.active),
          @"rect" : [TiUtils rectToDictionary:region.frame],
          @"margins" : @{
            @"top" : @(margins.top),
            @"left" : @(margins.left),
            @"bottom" : @(margins.bottom),
            @"right" : @(margins.right)
          }
        }];
      }
    }
    return regions;
  }
#endif
  return @[];
}

- (NSArray *)reservedRegions
{
  __block NSArray *regions = nil;
  TiThreadPerformOnMainThread(
      ^{
        regions = [[self currentReservedRegions] retain];
      },
      YES);
  return [regions autorelease];
}

- (void)reservedRegionsMightHaveChanged
{
  if (!observesReservedRegions) {
    return;
  }

  NSArray *regions = [self currentReservedRegions];
  if (lastReservedRegions != nil && [regions isEqualToArray:lastReservedRegions]) {
    return;
  }
  RELEASE_TO_NIL(lastReservedRegions);
  lastReservedRegions = [regions retain];

  [self fireEvent:@"reservedregionschange" withObject:@{ @"regions" : regions }];
}

- (void)_listenerAdded:(NSString *)type count:(int)count
{
  if ([type isEqualToString:@"reservedregionschange"]) {
    observesReservedRegions = (count > 0);
    if (count == 1) {
      // Take the current state as the baseline, so the first event is a real change
      TiThreadPerformOnMainThread(
          ^{
            RELEASE_TO_NIL(lastReservedRegions);
            lastReservedRegions = [[self currentReservedRegions] retain];
          },
          NO);
    }
  }
  [super _listenerAdded:type count:count];
}

- (void)_listenerRemoved:(NSString *)type count:(int)count
{
  if ([type isEqualToString:@"reservedregionschange"]) {
    observesReservedRegions = (count > 0);
  }
  [super _listenerRemoved:type count:count];
}

- (void)boot:(BOOL)timeout args:args
{
  RELEASE_TO_NIL(latch);
  if (timeout) {
    if (![context evaluationError]) {
      contextReady = YES;
      [self open:args];
    } else {
      DebugLog(@"Could not boot context. Context has evaluation error");
    }
  }
}

- (BOOL)optimizeSubviewInsertion
{
  return YES;
}

- (NSMutableDictionary *)langConversionTable
{
  return [NSMutableDictionary dictionaryWithObjectsAndKeys:@"title", @"titleid", @"titlePrompt", @"titlepromptid", nil];
}

#pragma mark - TiWindowProtocol overrides

- (UIViewController *)hostingController;
{
  if (controller == nil) {
    UIViewController *theController = [super hostingController];
    [theController setHidesBottomBarWhenPushed:[TiUtils boolValue:[self valueForUndefinedKey:@"tabBarHidden"] def:NO]];
    return theController;
  }
  return [super hostingController];
}

- (BOOL)_handleOpen:(id)args
{
  // this is a special case that calls open again above to cause the event lifecycle to
  // happen after the JS context is fully up and ready
  if (contextReady && context != nil) {
    return [super _handleOpen:args];
  }

  //
  // at this level, open is top-level since this is a window.  if you want
  // to open a window within a tab, you'll need to call tab.open(window)
  //

  return [super _handleOpen:args];
}

- (void)windowDidClose
{
  // Because other windows or proxies we have open and wish to continue functioning might be relying
  // on our created context, we CANNOT explicitly shut down here.  Instead we should memory-manage
  // contexts better so they stop when they're no longer in use.

  // Sadly, today is not that day. Without shutdown, we leak all over the place.
  if (context != nil) {
    NSMutableArray *childrenToRemove = [[NSMutableArray alloc] init];
    dispatch_sync(childrenQueue, ^{
      for (TiViewProxy *child in children) {
        if ([child belongsToContext:context]) {
          [childrenToRemove addObject:child];
        }
      }
    });
    [context performSelector:@selector(shutdown:) withObject:nil afterDelay:1.0];
    RELEASE_TO_NIL(context);

    for (TiViewProxy *child in childrenToRemove) {
      [self remove:child];
    }
    [childrenToRemove release];
  }
  [super windowDidClose];
}

- (BOOL)_handleClose:(id)args
{
  if (oldBaseURL != nil) {
    [self _setBaseURL:oldBaseURL];
  }
  RELEASE_TO_NIL(oldBaseURL);
  return [super _handleClose:args];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator
{
  // The status bar and navigation bar bounds are only final once the rotation animation has finished.
  if (coordinator != nil) {
    [coordinator animateAlongsideTransition:nil
                                 completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
                                   [self updateStatusBarView];
                                   [self updateNavBar];
                                 }];
  } else {
    [self updateStatusBarView];
    [self updateNavBar];
  }

  [super viewWillTransitionToSize:size
        withTransitionCoordinator:coordinator];
  [self willChangeSize];
}

- (void)systemLayoutFittingSizeDidChangeForChildContentContainer:(id<UIContentContainer>)container
{
  [super systemLayoutFittingSizeDidChangeForChildContentContainer:container];
}

- (void)willTransitionToTraitCollection:(UITraitCollection *)newCollection withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator
{
  [super willTransitionToTraitCollection:newCollection withTransitionCoordinator:coordinator];
}

- (void)preferredContentSizeDidChangeForChildContentContainer:(id<UIContentContainer>)container
{
  [super preferredContentSizeDidChangeForChildContentContainer:container];
}

- (void)viewWillAppear:(BOOL)animated; // Called when the view is about to made visible. Default does nothing
{
  // TODO: Refactor navigation bar customisation iOS 13
  if ([self shouldUseNavBarApperance]) {
    TiColor *newColor = [TiUtils colorValue:[self valueForKey:@"barColor"]];
    if (newColor == nil) {
      newColor = [TiUtils colorValue:[[self tabGroup] valueForKey:@"barColor"]];
    }
    UINavigationBarAppearance *appearance = controller.navigationController.navigationBar.standardAppearance ?: [[[UINavigationBarAppearance alloc] init] autorelease];
    if ([TiUtils boolValue:[self valueForKey:@"largeTitleEnabled"] def:NO]) {
      [appearance configureWithTransparentBackground];
      if (newColor == nil) {
        appearance.backgroundColor = self.view.backgroundColor;
      } else {
        appearance.backgroundColor = newColor.color;
      }
    } else {
      [appearance configureWithDefaultBackground];
      if (newColor != nil) {
        appearance.backgroundColor = newColor.color;
      }
    }
    controller.navigationController.navigationBar.standardAppearance = appearance;
    controller.navigationController.navigationBar.scrollEdgeAppearance = appearance;
    controller.navigationController.navigationBar.backgroundColor = UIColor.clearColor;
  } else if (controller != nil && [controller navigationController] != nil) {
    // This window relies on the system navigation bar (e.g. Liquid Glass on iOS 26).
    // Drop any custom appearance a previously shown window installed on the shared
    // bar, otherwise its background and title colors leak into this window.
    UINavigationBar *navBar = [[controller navigationController] navigationBar];
    navBar.standardAppearance = [[[UINavigationBarAppearance alloc] init] autorelease];
    navBar.scrollEdgeAppearance = nil;
    navBar.compactAppearance = nil;
    navBar.compactScrollEdgeAppearance = nil;
  }
  shouldUpdateNavBar = YES;
  [self setupWindowDecorations];
  [super viewWillAppear:animated];
}

- (void)viewDidAppear:(BOOL)animated; // Called when the view has been fully transitioned onto the screen. Default does nothing
{
  [self updateTitleView];
  [self updateStatusBarView];
  [super viewDidAppear:animated];
}

- (void)viewWillDisappear:(BOOL)animated; // Called when the view is dismissed, covered or otherwise hidden. Default does nothing
{
  shouldUpdateNavBar = NO;
  [self cleanupWindowDecorations];
  [super viewWillDisappear:animated];
}

- (void)viewDidDisappear:(BOOL)animated; // Called after the view was dismissed, covered or otherwise hidden. Default does nothing
{
  [super viewDidDisappear:animated];
}

#pragma mark - UINavController, NavItem UI

- (void)setNavTintColor:(id)color
{
  // Must run inline when called from viewWillAppear: (inside UINavigationController's
  // push). Dispatching asynchronously would apply the change only once the push
  // animation has finished, which makes the bar items flicker.
  ENSURE_UI_THREAD(setNavTintColor, color);

  TiColor *newColor = [TiUtils colorValue:color];
  [self replaceValue:newColor forKey:@"navTintColor" notification:NO];

  if (controller == nil) {
    return;
  }
  if (newColor == nil) {
    // Get from TabGroup
    newColor = [TiUtils colorValue:[[self tabGroup] valueForKey:@"navTintColor"]];
  }
  UINavigationBar *navBar = [[controller navigationController] navigationBar];
  [navBar setTintColor:[newColor color]];
  [self refreshBackButton];
}

- (void)setBarColor:(id)color
{
  ENSURE_UI_THREAD(setBarColor, color);

  TiColor *newColor = [TiUtils colorValue:color];
  [self replaceValue:newColor forKey:@"barColor" notification:NO];

  if (shouldUpdateNavBar && controller != nil && [controller navigationController] != nil) {
    if (newColor == nil) {
      newColor = [TiUtils colorValue:[[self tabGroup] valueForKey:@"barColor"]];
    }

    UIColor *barColor = [TiUtils barColorForColor:newColor];
    UIBarStyle navBarStyle = [TiUtils barStyleForColor:newColor];

    UINavigationBar *navBar = [[controller navigationController] navigationBar];
    [navBar setBarStyle:navBarStyle];
    [navBar setBarTintColor:barColor];
    if ([self shouldUseNavBarApperance]) {
      barColor = barColor ?: self.view.backgroundColor;
      navBar.standardAppearance.backgroundColor = barColor;
      navBar.scrollEdgeAppearance.backgroundColor = barColor;
    }
    [self refreshBackButton];
  }
}

- (void)setTitleAttributes:(id)args
{
  ENSURE_UI_THREAD(setTitleAttributes, args);
  ENSURE_SINGLE_ARG_OR_NIL(args, NSDictionary);
  [self replaceValue:args forKey:@"titleAttributes" notification:NO];

  if (args == nil) {
    args = [[self tabGroup] valueForUndefinedKey:@"titleAttributes"];
  }

  NSMutableDictionary *theAttributes = nil;
  if (args != nil) {
    theAttributes = [NSMutableDictionary dictionary];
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
      theAttributes = nil;
    }
  }

  if (shouldUpdateNavBar && ([controller navigationController] != nil)) {
    UINavigationBar *navigationBar = controller.navigationController.navigationBar;
    BOOL largeTitleEnabled = [TiUtils boolValue:[self valueForKey:@"largeTitleEnabled"] def:NO];
    if (largeTitleEnabled) {
      navigationBar.largeTitleTextAttributes = theAttributes;
    }
    navigationBar.titleTextAttributes = theAttributes;

    // viewWillAppear: always installs an explicit appearance on the shared bar, and
    // UIKit then ignores the legacy properties above, so mirror the attributes into
    // the bar's appearances as well. The appearance properties are copy-on-assign,
    // so follow UIKit's pattern: copy, modify, assign back. A nil appearance is
    // derived by UIKit from standardAppearance and needs no update of its own.
    UINavigationBarAppearance * (^withTitleAttributes)(UINavigationBarAppearance *) = ^UINavigationBarAppearance *(UINavigationBarAppearance *appearance)
    {
      if (appearance == nil) {
        return nil;
      }
      UINavigationBarAppearance *updated = [[appearance copy] autorelease];
      updated.titleTextAttributes = theAttributes;
      if (largeTitleEnabled) {
        updated.largeTitleTextAttributes = theAttributes;
      }
      return updated;
    };
    navigationBar.standardAppearance = withTitleAttributes(navigationBar.standardAppearance ?: [[[UINavigationBarAppearance alloc] init] autorelease]);
    navigationBar.compactAppearance = withTitleAttributes(navigationBar.compactAppearance);
    navigationBar.scrollEdgeAppearance = withTitleAttributes(navigationBar.scrollEdgeAppearance);
    navigationBar.compactScrollEdgeAppearance = withTitleAttributes(navigationBar.compactScrollEdgeAppearance);
  }
}

- (BOOL)shouldUseNavBarApperance
{
  // Use the configured edges, the controller extends the bottom edge for the vertical tab bar
  UIRectEdge edges = [TiUtils extendedEdgesFromProp:[self valueForUndefinedKey:@"extendEdges"]];
  return controller != nil && !(edges == UIRectEdgeTop || edges == UIRectEdgeAll);
}

- (void)updateBarImage
{
  if (controller == nil || [controller navigationController] == nil || !shouldUpdateNavBar) {
    return;
  }

  id barImageValue = [self valueForUndefinedKey:@"barImage"];

  UINavigationBar *ourNB = [[controller navigationController] navigationBar];
  UIImage *theImage = nil;
  theImage = [TiUtils toImage:barImageValue proxy:self];

  if (theImage == nil) {
    [ourNB setBackgroundImage:nil forBarMetrics:UIBarMetricsDefault];
  } else {
    UIImage *resizableImage = [theImage resizableImageWithCapInsets:UIEdgeInsetsMake(0, 0, 0, 0) resizingMode:UIImageResizingModeStretch];

    if ([self shouldUseNavBarApperance]) {
      ourNB.standardAppearance.backgroundImage = resizableImage;
      ourNB.scrollEdgeAppearance.backgroundImage = resizableImage;
    }
    [ourNB setBackgroundImage:resizableImage
                forBarMetrics:UIBarMetricsDefault];

    // You can only set up the shadow image with a custom background image.
    id shadowImageValue = [self valueForUndefinedKey:@"shadowImage"];
    theImage = [TiUtils toImage:shadowImageValue proxy:self];

    if (theImage != nil) {
      UIImage *resizableImage = [theImage resizableImageWithCapInsets:UIEdgeInsetsMake(0, 0, 0, 0) resizingMode:UIImageResizingModeStretch];
      ourNB.shadowImage = resizableImage;
      if ([self shouldUseNavBarApperance]) {
        ourNB.standardAppearance.shadowImage = resizableImage;
        ourNB.scrollEdgeAppearance.shadowImage = resizableImage;
      }
    } else {
      BOOL clipValue = [TiUtils boolValue:[self valueForUndefinedKey:@"hideShadow"] def:NO];
      if (clipValue) {
        // Set an empty Image.
        ourNB.shadowImage = [[[UIImage alloc] init] autorelease];
        if ([self shouldUseNavBarApperance]) {
          ourNB.standardAppearance.shadowColor = nil;
          ourNB.scrollEdgeAppearance.shadowColor = nil;
        }
      } else {
        ourNB.shadowImage = nil;
      }
    }
  }
}

- (void)setBarImage:(id)value
{
  [self replaceValue:value forKey:@"barImage" notification:NO];
  if (controller != nil) {
    TiThreadPerformOnMainThread(
        ^{
          [self updateBarImage];
        },
        NO);
  }
}

- (void)setShadowImage:(id)value
{
  [self replaceValue:value forKey:@"shadowImage" notification:NO];
  if (controller != nil) {
    TiThreadPerformOnMainThread(
        ^{
          [self updateBarImage];
        },
        NO);
  }
}

- (void)setHideShadow:(id)value
{
  [self replaceValue:value forKey:@"hideShadow" notification:NO];
  if (controller != nil) {
    TiThreadPerformOnMainThread(
        ^{
          [self updateBarImage];
        },
        NO);
  }
}

- (void)setTranslucent:(id)value
{
  ENSURE_UI_THREAD(setTranslucent, value);
  [self replaceValue:value forKey:@"translucent" notification:NO];
  if (controller != nil) {
    [controller navigationController].navigationBar.translucent = [TiUtils boolValue:value def:YES];
  }
}

- (void)updateNavButtons
{
  // Update LeftNavButton
  NSDictionary *lProperties = [self valueForUndefinedKey:@"leftNavSettings"];
  id leftNavButtons = [self valueForUndefinedKey:@"leftNavButtons"];
  if (!IS_NULL_OR_NIL(leftNavButtons)) {
    [self setLeftNavButtons:leftNavButtons withObject:lProperties];
  } else {
    leftNavButtons = [self valueForUndefinedKey:@"leftNavButton"];
    [self setLeftNavButton:leftNavButtons withObject:lProperties];
  }
  // Update RightNavButton
  NSDictionary *rProperties = [self valueForUndefinedKey:@"rightNavSettings"];
  id rightNavButtons = [self valueForUndefinedKey:@"rightNavButtons"];
  if (!IS_NULL_OR_NIL(rightNavButtons)) {
    [self setRightNavButtons:rightNavButtons withObject:rProperties];
  } else {
    rightNavButtons = [self valueForUndefinedKey:@"rightNavButton"];
    [self setRightNavButton:rightNavButtons withObject:rProperties];
  }
}

- (void)refreshRightNavButtons:(id)unused
{
  if (controller == nil || [controller navigationController] == nil) {
    return; // No need to refresh
  }
  NSArray *theObjects = [self valueForUndefinedKey:@"rightNavButtons"];
  NSDictionary *theProperties = [self valueForUndefinedKey:@"rightNavSettings"];

  ENSURE_TYPE_OR_NIL(theObjects, NSArray);
  ENSURE_TYPE_OR_NIL(theProperties, NSDictionary);

  NSMutableArray *theItems = [[NSMutableArray alloc] init];
  for (TiViewProxy *theProxy in theObjects) {
    if ([theProxy supportsNavBarPositioning]) {
      NSArray<UIBarButtonItem *> *separateItems = [theProxy separateBarButtonItemsWithHiddenSharedBackground:NO];
      if (separateItems != nil) {
        // The navigation bar lays out the right items from right to left.
        [theItems addObjectsFromArray:[[separateItems reverseObjectEnumerator] allObjects]];
        continue;
      }
      UIBarButtonItem *item = [theProxy barButtonItem];
#if IS_SDK_IOS_26
      if (@available(iOS 26.0, *)) {
        item.hidesSharedBackground = [TiUtils boolValue:[theProxy valueForUndefinedKey:@"hideSharedBackground"] def:NO];
      }
#endif
      [theItems addObject:item];
    } else {
      DebugLog(@"%@ does not support nav bar positioning", theProxy);
    }
  }

  BOOL animated = [TiUtils boolValue:@"animated" properties:theProperties def:NO];

  if ([theItems count] > 0) {
    [controller.navigationItem setRightBarButtonItems:theItems animated:animated];
  } else {
    [controller.navigationItem setRightBarButtonItems:nil animated:animated];
  }
  [theItems release];
}

- (void)setRightNavButtons:(id)arg withObject:(id)properties
{
  ENSURE_TYPE_OR_NIL(arg, NSArray);
  ENSURE_TYPE_OR_NIL(properties, NSDictionary);
  // See setNavTintColor: for why this has to run inline on the main thread.
  ENSURE_UI_THREAD_WITH_OBJ(setRightNavButtons, arg, properties);

  NSArray *curValues = [self valueForUndefinedKey:@"rightNavButtons"];
  ENSURE_TYPE_OR_NIL(curValues, NSArray);

  // Clean up current values
  for (TiViewProxy *curProxy in curValues) {
    if (![(NSArray *)arg containsObject:curProxy]) {
      [curProxy removeBarButtonView];
      [self forgetProxy:curProxy];
    }
  }
  for (TiViewProxy *proxy in arg) {
    if ([proxy isKindOfClass:[TiViewProxy class]]) {
      [self rememberProxy:proxy];
    }
  }

  [self replaceValue:arg forKey:@"rightNavButtons" notification:NO];
  [self replaceValue:properties forKey:@"rightNavSettings" notification:NO];
  [self refreshRightNavButtons:nil];
}

- (void)setRightNavButton:(id)proxy withObject:(id)properties
{
  [self replaceValue:proxy forKey:@"rightNavButton" notification:NO];
  if (IS_NULL_OR_NIL(proxy)) {
    [self setRightNavButtons:nil withObject:properties];
  } else {
    [self setRightNavButtons:[NSArray arrayWithObject:proxy] withObject:properties];
  }
}

- (void)refreshLeftNavButtons:(id)unused
{
  if (controller == nil || [controller navigationController] == nil) {
    return; // No need to refresh
  }
  NSArray *theObjects = [self valueForUndefinedKey:@"leftNavButtons"];
  NSDictionary *theProperties = [self valueForUndefinedKey:@"leftNavSettings"];

  ENSURE_TYPE_OR_NIL(theObjects, NSArray);
  ENSURE_TYPE_OR_NIL(theProperties, NSDictionary);

  NSMutableArray *theItems = [[NSMutableArray alloc] init];
  for (TiViewProxy *theProxy in theObjects) {
    if ([theProxy supportsNavBarPositioning]) {
      NSArray<UIBarButtonItem *> *separateItems = [theProxy separateBarButtonItemsWithHiddenSharedBackground:NO];
      if (separateItems != nil) {
        [theItems addObjectsFromArray:separateItems];
        continue;
      }
      UIBarButtonItem *item = [theProxy barButtonItem];
#if IS_SDK_IOS_26
      if (@available(iOS 26.0, *)) {
        item.hidesSharedBackground = [TiUtils boolValue:[theProxy valueForUndefinedKey:@"hideSharedBackground"] def:NO];
      }
#endif
      [theItems addObject:item];
    } else {
      DebugLog(@"%@ does not support nav bar positioning", theProxy);
    }
  }

#if IS_SDK_IOS_26
  if ([theItems count] == 0) {
    if (@available(iOS 26.0, *)) {
      UIBarButtonItem *backItem = [self backButtonItemWithoutSharedBackground];
      if (backItem != nil) {
        [theItems addObject:backItem];
      }
    }
  }
#endif

  BOOL animated = [TiUtils boolValue:@"animated" properties:theProperties def:NO];

  if ([theItems count] > 0) {
    [controller.navigationItem setLeftBarButtonItems:theItems animated:animated];
  } else {
    [controller.navigationItem setLeftBarButtonItems:nil animated:animated];
  }
  [theItems release];
}

- (void)setLeftNavButtons:(id)arg withObject:(id)properties
{
  ENSURE_TYPE_OR_NIL(arg, NSArray);
  ENSURE_TYPE_OR_NIL(properties, NSDictionary);
  // See setNavTintColor: for why this has to run inline on the main thread.
  ENSURE_UI_THREAD_WITH_OBJ(setLeftNavButtons, arg, properties);

  NSArray *curValues = [self valueForUndefinedKey:@"leftNavButtons"];
  ENSURE_TYPE_OR_NIL(curValues, NSArray);

  // Clean up current values
  for (TiViewProxy *curProxy in curValues) {
    if (![(NSArray *)arg containsObject:curProxy]) {
      [curProxy removeBarButtonView];
      [self forgetProxy:curProxy];
    }
  }
  for (TiViewProxy *proxy in arg) {
    if ([proxy isKindOfClass:[TiViewProxy class]]) {
      [self rememberProxy:proxy];
    }
  }
  [self replaceValue:arg forKey:@"leftNavButtons" notification:NO];
  [self replaceValue:properties forKey:@"leftNavSettings" notification:NO];
  [self refreshLeftNavButtons:nil];
}

- (void)setLeftNavButton:(id)proxy withObject:(id)properties
{
  [self replaceValue:proxy forKey:@"leftNavButton" notification:NO];
  if (IS_NULL_OR_NIL(proxy)) {
    [self setLeftNavButtons:nil withObject:properties];
  } else {
    [self setLeftNavButtons:[NSArray arrayWithObject:proxy] withObject:properties];
  }
}

- (void)setTabBarHidden:(id)value
{
  [self replaceValue:value forKey:@"tabBarHidden" notification:NO];
  TiThreadPerformOnMainThread(
      ^{
        if (controller != nil) {
          [controller setHidesBottomBarWhenPushed:[TiUtils boolValue:value]];
        }
      },
      NO);
}

- (void)hideTabBar:(id)value
{
  DEPRECATED_REPLACED_REMOVED(@"UI.Window.hideTabBar()", @"12.7.0", @"13.0.0", @"UI.Window.tabBarHidden");
  [self setTabBarHidden:[NSNumber numberWithBool:YES]];
}

- (void)showTabBar:(id)value
{
  DEPRECATED_REPLACED_REMOVED(@"UI.Window.showTabBar()", @"12.7.0", @"13.0.0", @"UI.Window.tabBarHidden");
  [self setTabBarHidden:[NSNumber numberWithBool:NO]];
}

- (void)refreshBackButton
{
  ENSURE_UI_THREAD_0_ARGS;

  if (controller == nil || [controller navigationController] == nil) {
    return; // No need to refresh
  }

  NSArray *controllerArray = [[controller navigationController] viewControllers];
  NSUInteger controllerPosition = [controllerArray indexOfObject:controller];
  if ((controllerPosition == 0) || (controllerPosition == NSNotFound)) {
    return;
  }

  UIViewController *prevController = [controllerArray objectAtIndex:controllerPosition - 1];
  UIBarButtonItem *backButton = nil;

  UIImage *backImage = [TiUtils image:[self valueForKey:@"backButtonTitleImage"] proxy:self];
  if (backImage != nil) {
    backButton = [[UIBarButtonItem alloc] initWithImage:backImage style:UIBarButtonItemStylePlain target:nil action:nil];
  } else {
    NSString *backTitle = [TiUtils stringValue:[self valueForKey:@"backButtonTitle"]];
    if ((backTitle == nil) && [prevController isKindOfClass:[TiViewController class]]) {
      id tc = [(TiViewController *)prevController proxy];
      backTitle = [TiUtils stringValue:[tc valueForKey:@"title"]];
    }
    if (backTitle != nil) {
      backButton = [[UIBarButtonItem alloc] initWithTitle:backTitle style:UIBarButtonItemStylePlain target:nil action:nil];
    }
  }
  [[prevController navigationItem] setBackBarButtonItem:backButton];
  [backButton release];
}

- (void)setHidesBackButton:(id)value
{
  ENSURE_UI_THREAD_1_ARG(value);
  // The window sets this property again each time it appears. Refresh only after a change.
  BOOL changed = [TiUtils boolValue:[self valueForUndefinedKey:@"hidesBackButton"] def:NO] != [TiUtils boolValue:value def:NO];
  [super setHidesBackButton:value];
  if (changed) {
    [self refreshBackButtonWithoutSharedBackground];
  }
}

// Shows, updates, or removes the back button without the shared background.
// Does nothing if the window uses the back button of the system.
- (void)refreshBackButtonWithoutSharedBackground
{
  if ((controller != nil) && [TiUtils boolValue:[self valueForUndefinedKey:@"hideBackButtonSharedBackground"] def:NO]) {
    [self refreshLeftNavButtons:nil];
  }
}

- (void)setHideBackButtonSharedBackground:(id)value
{
  ENSURE_UI_THREAD_1_ARG(value);
  [self replaceValue:value forKey:@"hideBackButtonSharedBackground" notification:NO];
  if (controller != nil) {
    [self refreshLeftNavButtons:nil];
  }
}

#if IS_SDK_IOS_26
// UIKit ignores "hidesSharedBackground" on the back button of the system. To remove the glass
// background, the window shows its own back button as a left bar button item. UIKit then hides
// the back button of the system. The swipe-back gesture stays, because its delegate is the
// navigation window or the tab.
- (UIBarButtonItem *)backButtonItemWithoutSharedBackground API_AVAILABLE(ios(26.0))
{
  if (![TiUtils boolValue:[self valueForUndefinedKey:@"hideBackButtonSharedBackground"] def:NO]) {
    return nil;
  }
  if ([TiUtils boolValue:[self valueForUndefinedKey:@"hidesBackButton"] def:NO]) {
    return nil;
  }

  NSArray *controllerArray = [[controller navigationController] viewControllers];
  NSUInteger controllerPosition = [controllerArray indexOfObject:controller];
  if ((controllerPosition == 0) || (controllerPosition == NSNotFound)) {
    return nil; // The root window has no back button.
  }
  UIViewController *prevController = [controllerArray objectAtIndex:controllerPosition - 1];

  // Same as the back button of the system: the chevron, then the image or the title.
  NSString *backTitle = nil;
  UIImage *backImage = [TiUtils image:[self valueForKey:@"backButtonTitleImage"] proxy:self];
  if (backImage == nil) {
    backTitle = [TiUtils stringValue:[self valueForKey:@"backButtonTitle"]];
    if ((backTitle == nil) && [prevController isKindOfClass:[TiViewController class]]) {
      id tc = [(TiViewController *)prevController proxy];
      backTitle = [TiUtils stringValue:[tc valueForKey:@"title"]];
    }
  }

  UIButtonConfiguration *configuration = [UIButtonConfiguration plainButtonConfiguration];
  // The chevron of the system back button is heavier than the default symbol weight.
  configuration.image = [UIImage systemImageNamed:@"chevron.backward" withConfiguration:[UIImageSymbolConfiguration configurationWithWeight:UIImageSymbolWeightSemibold]];
  if (backImage != nil) {
    // A button configuration has only one image, so show the image in the position of the title.
    if (backImage.renderingMode == UIImageRenderingModeAutomatic) {
      backImage = [backImage imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]; // Use the tint color, like a bar button item.
    }
    UIFont *font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    NSTextAttachment *attachment = [NSTextAttachment textAttachmentWithImage:backImage];
    // Center the image on the height of the capital letters, so it aligns with the chevron.
    attachment.bounds = CGRectMake(0, (font.capHeight - backImage.size.height) / 2, backImage.size.width, backImage.size.height);
    configuration.attributedTitle = [NSAttributedString attributedStringWithAttachment:attachment];
  } else {
    configuration.title = backTitle;
  }
  configuration.imagePadding = 4;
  configuration.contentInsets = NSDirectionalEdgeInsetsZero;

  UIButton *button = [UIButton buttonWithConfiguration:configuration primaryAction:nil];
  [button addTarget:self action:@selector(backButtonWithoutSharedBackgroundClicked:) forControlEvents:UIControlEventTouchUpInside];
  if (backTitle == nil) {
    // An image has no accessibility label. Use the localized label of the system back button.
    button.accessibilityLabel = [[NSBundle bundleForClass:[UIApplication class]] localizedStringForKey:@"Back" value:@"Back" table:nil];
  }

  UIBarButtonItem *item = [[[UIBarButtonItem alloc] initWithCustomView:button] autorelease];
  item.hidesSharedBackground = YES;
  return item;
}

- (void)backButtonWithoutSharedBackgroundClicked:(id)sender
{
  // Same as a tap on the back button of the system: the navigation delegate closes the window.
  [[controller navigationController] popViewControllerAnimated:YES];
}
#endif

- (void)setBackButtonTitle:(id)proxy
{
  ENSURE_UI_THREAD_1_ARG(proxy);
  [self replaceValue:proxy forKey:@"backButtonTitle" notification:NO];
  if (controller != nil) {
    [self refreshBackButton]; // Because this is actually a property of a DIFFERENT view controller,
    // we can't attach this until we're in the navbar stack.
    [self refreshBackButtonWithoutSharedBackground];
  }
}

- (void)setBackButtonTitleImage:(id)proxy
{
  ENSURE_UI_THREAD_1_ARG(proxy);
  [self replaceValue:proxy forKey:@"backButtonTitleImage" notification:NO];
  if (controller != nil) {
    [self refreshBackButton]; // Because this is actually a property of a DIFFERENT view controller,
    // we can't attach this until we're in the navbar stack.
    [self refreshBackButtonWithoutSharedBackground];
  }
}

- (void)updateNavBar
{
  // Called from the view when the screen rotates.
  // Resize titleControl and barImage based on navbar bounds
  if (!shouldUpdateNavBar || controller == nil || [controller navigationController] == nil) {
    return; // No need to update the title if not in a nav controller
  }
  TiThreadPerformOnMainThread(
      ^{
        if ([[self valueForKey:@"titleControl"] isKindOfClass:[TiViewProxy class]]) {
          [self updateTitleView];
        }
      },
      NO);
}

- (void)updateTitleView
{
  UIView *newTitleView = nil;

  if (!shouldUpdateNavBar || controller == nil || [controller navigationController] == nil) {
    return; // No need to update the title if not in a nav controller
  }

  UINavigationItem *ourNavItem = [controller navigationItem];
  UINavigationBar *ourNB = [[controller navigationController] navigationBar];
  CGRect barFrame = [ourNB bounds];
  CGSize availableTitleSize = CGSizeZero;
  availableTitleSize.width = barFrame.size.width - (2 * TI_NAVBAR_BUTTON_WIDTH);
  availableTitleSize.height = barFrame.size.height;

  // Check for titlePrompt. Ugly hack. Assuming 50% for prompt height.
  if (ourNavItem.prompt != nil) {
    availableTitleSize.height /= 2.0f;
    barFrame.origin.y = barFrame.size.height = availableTitleSize.height;
  }

  TiViewProxy *titleControl = [self valueForKey:@"titleControl"];

  UIView *oldView = [ourNavItem titleView];
  if ([oldView isKindOfClass:[TiUIView class]]) {
    TiViewProxy *oldProxy = (TiViewProxy *)[(TiUIView *)oldView proxy];
    if (oldProxy == titleControl) {
      // relayout titleControl
      CGRect barBounds;
      barBounds.origin = CGPointZero;
#ifndef TI_USE_AUTOLAYOUT
      barBounds.size = SizeConstraintViewWithSizeAddingResizing(titleControl.layoutProperties, titleControl, availableTitleSize, NULL);
#endif
      [oldView setBounds:barBounds];
      [oldView setAutoresizingMask:UIViewAutoresizingNone];

      // layout the titleControl children
      [titleControl layoutChildren:NO];

      return;
    }
    [oldProxy removeBarButtonView];
  }

  if ([titleControl isKindOfClass:[TiViewProxy class]]) {
    newTitleView = [titleControl barButtonViewForSize:availableTitleSize];
  } else {
    NSURL *path = [TiUtils toURL:[self valueForKey:@"titleImage"] proxy:self];
    // Todo: This should be [TiUtils navBarTitleViewSize] with the thumbnail scaling. For now, however, we'll go with auto.
    UIImage *image = [[ImageLoader sharedLoader] loadImmediateImage:path withSize:CGSizeZero];
    if (image != nil) {
      if ([oldView isKindOfClass:[UIImageView class]]) {
        [(UIImageView *)oldView setImage:image];
        newTitleView = oldView;
      } else {
        newTitleView = [[[UIImageView alloc] initWithImage:image] autorelease];
      }
    }
  }

  if (oldView != newTitleView) {
    [ourNavItem setTitleView:newTitleView];
  }
}

- (void)setTitleControl:(id)proxy
{
  ENSURE_UI_THREAD(setTitleControl, proxy);
  [self replaceValue:proxy forKey:@"titleControl" notification:NO];
  if (controller != nil) {
    [self updateTitleView];
  }
}

- (void)setTitleImage:(id)image
{
  ENSURE_UI_THREAD(setTitleImage, image);
  NSURL *path = [TiUtils toURL:image proxy:self];
  [self replaceValue:[path absoluteString] forKey:@"titleImage" notification:NO];
  if (controller != nil) {
    [self updateTitleView];
  }
}

- (void)setTitle:(NSString *)title_
{
  NSString *title = [TiUtils stringValue:title_];
  [self replaceValue:title forKey:@"title" notification:NO];
  TiThreadPerformOnMainThread(
      ^{
        if (shouldUpdateNavBar && controller != nil && [controller navigationController] != nil) {
          controller.navigationItem.title = title;
        }
      },
      [NSThread isMainThread]);
}

- (void)setLargeTitleEnabled:(id)value
{
  ENSURE_UI_THREAD(setLargeTitleEnabled, value);
  ENSURE_TYPE_OR_NIL(value, NSNumber);

  [self replaceValue:value forKey:@"largeTitleEnabled" notification:NO];

  if (shouldUpdateNavBar && controller != nil && [controller navigationController] != nil) {
    [[[controller navigationController] navigationBar] setPrefersLargeTitles:[TiUtils boolValue:value def:NO]];
    [[[controller navigationController] navigationBar] sizeToFit];
  }
}

- (void)setLargeTitleDisplayMode:(id)value
{
  ENSURE_UI_THREAD(setLargeTitleDisplayMode, value);
  ENSURE_TYPE_OR_NIL(value, NSNumber);

  [self replaceValue:value forKey:@"largeTitleDisplayMode" notification:NO];

  if (shouldUpdateNavBar && controller != nil && [controller navigationController] != nil) {
    [[controller navigationItem] setLargeTitleDisplayMode:[TiUtils intValue:value def:UINavigationItemLargeTitleDisplayModeAutomatic]];
  }
}

- (void)setHidesSearchBarWhenScrolling:(id)value
{
  ENSURE_UI_THREAD(setHidesSearchBarWhenScrolling, value);
  ENSURE_TYPE_OR_NIL(value, NSNumber);

  [self replaceValue:value forKey:@"hidesSearchBarWhenScrolling" notification:NO];

  if (shouldUpdateNavBar && controller != nil && [controller navigationController] != nil) {
    [controller navigationItem].hidesSearchBarWhenScrolling = [TiUtils intValue:value def:YES];
  }
}
- (void)setTitlePrompt:(NSString *)title_
{
  ENSURE_UI_THREAD(setTitlePrompt, title_);
  NSString *title = [TiUtils stringValue:title_];
  [self replaceValue:title forKey:@"titlePrompt" notification:NO];
  if (controller != nil && [controller navigationController] != nil) {
    controller.navigationItem.prompt = title;
  }
}

- (void)setToolbar:(id)items withObject:(id)properties
{
  ENSURE_TYPE_OR_NIL(items, NSArray);
  if (properties == nil) {
    properties = [self valueForKey:@"toolbarSettings"];
  } else {
    [self setValue:properties forKey:@"toolbarSettings"];
  }
  NSArray *oldarray = [self valueForUndefinedKey:@"toolbar"];
  if ((id)oldarray == [NSNull null]) {
    oldarray = nil;
  }
  for (TiViewProxy *oldProxy in oldarray) {
    if (![items containsObject:oldProxy]) {
      [self forgetProxy:oldProxy];
    }
  }
  for (TiViewProxy *proxy in items) {
    [self rememberProxy:proxy];
  }
  [self replaceValue:items forKey:@"toolbar" notification:NO];
  TiThreadPerformOnMainThread(
      ^{
        if (shouldUpdateNavBar && controller != nil && [controller navigationController] != nil) {
          NSArray *existing = [controller toolbarItems];
          UINavigationController *ourNC = [controller navigationController];
          if (existing != nil) {
            for (id current in existing) {
              if ([current respondsToSelector:@selector(proxy)]) {
                TiViewProxy *p = (TiViewProxy *)[current performSelector:@selector(proxy)];
                [p removeBarButtonView];
              }
            }
          }
          NSMutableArray *array = [[NSMutableArray alloc] initWithArray:@[]];
          for (TiViewProxy *proxy in items) {
            if ([proxy supportsNavBarPositioning]) {
              NSArray<UIBarButtonItem *> *separateItems = [proxy separateBarButtonItemsWithHiddenSharedBackground:NO];
              if (separateItems != nil) {
                [array addObjectsFromArray:separateItems];
                continue;
              }
              UIBarButtonItem *item = [proxy barButtonItem];
#if IS_SDK_IOS_26
              if (@available(iOS 26.0, *)) {
                item.hidesSharedBackground = [TiUtils boolValue:[proxy valueForUndefinedKey:@"hideSharedBackground"] def:NO];
              }
#endif
              [array addObject:item];
            }
          }
          hasToolbar = array != nil && [array count] > 0;
          BOOL translucent = [TiUtils boolValue:@"translucent" properties:properties def:YES];
          BOOL animated = [TiUtils boolValue:@"animated" properties:properties def:hasToolbar];
          TiColor *toolbarColor = [TiUtils colorValue:@"barColor" properties:properties];
          UIColor *barColor = [TiUtils barColorForColor:toolbarColor];
          [controller setToolbarItems:array animated:animated];
          [ourNC setToolbarHidden:!hasToolbar animated:animated];
          [ourNC.toolbar setTranslucent:translucent];
          UIColor *tintColor = [[TiUtils colorValue:@"tintColor" properties:properties] color];
          [ourNC.toolbar setBarTintColor:barColor];
          [ourNC.toolbar setTintColor:tintColor];
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 150000
          if ([TiUtils isIOSVersionOrGreater:@"15.0"]) {
            UIToolbarAppearance *appearance = ourNC.toolbar.standardAppearance;
            [appearance configureWithDefaultBackground];
            appearance.backgroundColor = barColor;
            ourNC.toolbar.scrollEdgeAppearance = appearance;
          }
#endif
          [array release];
        }
      },
      YES);
}

#define SETPROP(m, x)                                   \
  {                                                     \
    id value = [self valueForKey:m];                    \
    if (value != nil) {                                 \
      [self x:(value == [NSNull null]) ? nil : value];  \
    } else {                                            \
      [self replaceValue:nil forKey:m notification:NO]; \
    }                                                   \
  }

#define SETPROPOBJ(m, x)                                                                \
  {                                                                                     \
    id value = [self valueForKey:m];                                                    \
    if (value != nil) {                                                                 \
      if ([value isKindOfClass:[TiComplexValue class]]) {                               \
        TiComplexValue *cv = (TiComplexValue *)value;                                   \
        [self x:(cv.value == [NSNull null]) ? nil : cv.value withObject:cv.properties]; \
      } else {                                                                          \
        [self x:(value == [NSNull null]) ? nil : value withObject:nil];                 \
      }                                                                                 \
    } else {                                                                            \
      [self replaceValue:nil forKey:m notification:NO];                                 \
    }                                                                                   \
  }

- (void)setupWindowDecorations
{
  if ((controller == nil) || ([controller navigationController] == nil)) {
    return;
  }

  // Need to clear title for titleAttributes to apply correctly on iOS 6.
  [[controller navigationItem] setTitle:nil];
  SETPROP(@"titleAttributes", setTitleAttributes);
  SETPROP(@"title", setTitle);
  SETPROP(@"titlePrompt", setTitlePrompt);
  SETPROP(@"largeTitleEnabled", setLargeTitleEnabled);
  SETPROP(@"largeTitleDisplayMode", setLargeTitleDisplayMode);
  SETPROP(@"hidesSearchBarWhenScrolling", setHidesSearchBarWhenScrolling);

  [self updateTitleView];
  SETPROP(@"barColor", setBarColor);
  SETPROP(@"navTintColor", setNavTintColor);
  // Always apply translucency: a previously shown window may have set the shared
  // navigation bar to opaque, and the default is translucent.
  id translucent = [self valueForKey:@"translucent"];
  if (translucent == nil) {
    translucent = [[self tabGroup] valueForUndefinedKey:@"translucent"];
  }
  [[controller navigationController] navigationBar].translucent = [TiUtils boolValue:translucent def:YES];
  SETPROP(@"tabBarHidden", setTabBarHidden);
  SETPROPOBJ(@"toolbar", setToolbar);
  [[controller navigationController] setToolbarHidden:!hasToolbar animated:YES];
  [self updateBarImage];
  [self updateNavButtons];
  [self refreshBackButton];
}

- (void)cleanupWindowDecorations
{
  if ((controller == nil) || ([controller navigationController] == nil)) {
    return;
  }
  NSArray *curValues = [self valueForUndefinedKey:@"leftNavButtons"];
  ENSURE_TYPE_OR_NIL(curValues, NSArray);
  for (TiViewProxy *curProxy in curValues) {
    [curProxy removeBarButtonView];
  }

  NSArray *curValues2 = [self valueForUndefinedKey:@"rightNavButtons"];
  ENSURE_TYPE_OR_NIL(curValues2, NSArray);
  for (TiViewProxy *curProxy in curValues2) {
    [curProxy removeBarButtonView];
  }

  if (barImageView != nil) {
    [barImageView removeFromSuperview];
  }
}

- (void)updateStatusBarView
{
  UIWindow *keyWindow = [[self owningInstance] window];
  if (keyWindow == nil) {
    keyWindow = UIApplication.sharedApplication.keyWindow;
  }
  CGRect frame = keyWindow.windowScene.statusBarManager.statusBarFrame;
  UIView *view = [keyWindow viewWithTag:TI_STATUSBAR_TAG];
  if (view) {
    id top = [[self safeAreaViewProxy] valueForKey:@"top"];
    if (top && [top floatValue] != frame.size.height) {
      // TIMOB-28323: Once fixed by apple, remove it.
      frame = CGRectMake(frame.origin.x, frame.origin.y, frame.size.width, [top floatValue]);
    }
    view.frame = frame;
  }
}

- (TiViewProxy *)safeAreaView
{
  return self.safeAreaViewProxy;
}

- (BOOL)processForSafeArea
{
  [self setValue:@{ @"top" : NUMFLOAT(0.0),
    @"left" : NUMFLOAT(0.0),
    @"bottom" : NUMFLOAT(0.0),
    @"right" : NUMFLOAT(0.0) }
          forKey:@"safeAreaPadding"];

  UIEdgeInsets edgeInsets = UIEdgeInsetsZero;
  UIEdgeInsets safeAreaInset = UIEdgeInsetsZero;

  if (self.isManaged && (self.tab || self.isMasterWindow || self.isDetailWindow)) {
    // Prefer safe area from our own controller hierarchy so tab/nav/split containers are respected.
    safeAreaInset = self.hostingController.view.safeAreaInsets;
  } else {
    safeAreaInset = TiApp.controller.topContainerController.hostingView.safeAreaInsets;
  }

  if (self.tabGroup) {
    edgeInsets = [self tabGroupEdgeInsetsForSafeAreaInset:safeAreaInset];
  } else if (self.tab) {
    edgeInsets = [self navigationGroupEdgeInsetsForSafeAreaInset:safeAreaInset];
  } else {
    edgeInsets = [self defaultEdgeInsetsForSafeAreaInset:safeAreaInset];
  }

  [self setValue:@{ @"top" : NUMFLOAT(edgeInsets.top),
    @"left" : NUMFLOAT(edgeInsets.left),
    @"bottom" : NUMFLOAT(edgeInsets.bottom),
    @"right" : NUMFLOAT(edgeInsets.right) }
          forKey:@"safeAreaPadding"];

  BOOL safeAreaInsetsChanged = !UIEdgeInsetsEqualToEdgeInsets(edgeInsets, oldSafeAreaInsets);
  oldSafeAreaInsets = edgeInsets;

  if (self.shouldExtendSafeArea) {
    return safeAreaInsetsChanged;
  }

  TiViewProxy *safeAreaProxy = [self safeAreaViewProxy];
  id oldTop = [safeAreaProxy valueForKey:@"top"];
  id oldLeft = [safeAreaProxy valueForKey:@"left"];
  id oldRight = [safeAreaProxy valueForKey:@"right"];
  id oldBottom = [safeAreaProxy valueForKey:@"bottom"];

  if (!oldTop || [oldTop floatValue] != edgeInsets.top) {
    [safeAreaProxy setTop:NUMFLOAT(edgeInsets.top)];
  }
  if (!oldBottom || [oldBottom floatValue] != edgeInsets.bottom) {
    [safeAreaProxy setBottom:NUMFLOAT(edgeInsets.bottom)];
  }
  if (!oldLeft || [oldLeft floatValue] != edgeInsets.left) {
    [safeAreaProxy setLeft:NUMFLOAT(edgeInsets.left)];
  }
  if (!oldRight || [oldRight floatValue] != edgeInsets.right) {
    [safeAreaProxy setRight:NUMFLOAT(edgeInsets.right)];
  }

  return safeAreaInsetsChanged;
}

// The horizontal insets used to be skipped in portrait, where phones report none. The vertical tab bar of the
// iPhone Duo is reported as a horizontal inset in portrait too, so the insets are applied as UIKit reports them.
- (UIEdgeInsets)tabGroupEdgeInsetsForSafeAreaInset:(UIEdgeInsets)safeAreaInset
{
  return [self defaultEdgeInsetsForSafeAreaInset:safeAreaInset];
}

- (UIEdgeInsets)navigationGroupEdgeInsetsForSafeAreaInset:(UIEdgeInsets)safeAreaInset
{
  return [self defaultEdgeInsetsForSafeAreaInset:safeAreaInset];
}

- (UIEdgeInsets)defaultEdgeInsetsForSafeAreaInset:(UIEdgeInsets)safeAreaInset
{
  UIEdgeInsets edgeInsets = UIEdgeInsetsZero;
  edgeInsets.left = safeAreaInset.left;
  edgeInsets.right = safeAreaInset.right;
  edgeInsets.bottom = safeAreaInset.bottom;
  edgeInsets.top = safeAreaInset.top;
  return edgeInsets;
}

@end
