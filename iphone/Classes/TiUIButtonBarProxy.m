/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */

#import "TiUIButtonBarProxy.h"
#import "TiUIButtonBar.h"
#import <TitaniumKit/TiUtils.h>
#import <TitaniumKit/WebFont.h>

@implementation TiUIButtonBarProxy

NSArray *tabbedKeySequence;

- (NSArray *)keySequence
{
  if (tabbedKeySequence == nil) {
    tabbedKeySequence = [[NSArray alloc] initWithObjects:@"labels", @"style", nil];
  }
  return tabbedKeySequence;
}

- (NSString *)apiName
{
  return @"Ti.UI.ButtonBar";
}

- (TiUIView *)newView
{
  TiUIButtonBar *result = [[TiUIButtonBar alloc] init];
  [result setTabbedBar:NO];
  return result;
}

#if IS_SDK_IOS_26
// A UISegmentedControl draws one capsule around all its segments, so `hideSharedBackground`
// cannot separate them. In a navigation bar or toolbar, use one bar button item per label instead.
- (NSArray<UIBarButtonItem *> *)separateBarButtonItemsWithHiddenSharedBackground:(BOOL)hidden
{
  if (@available(iOS 26.0, *)) {
    if (!hidden && ![TiUtils boolValue:[self valueForUndefinedKey:@"hideSharedBackground"] def:NO]) {
      return nil;
    }
    NSArray *labels = [self valueForUndefinedKey:@"labels"];
    if (![labels isKindOfClass:[NSArray class]] || labels.count == 0) {
      return nil;
    }

    id colorValue = [self valueForUndefinedKey:@"textColor"] ?: [self valueForUndefinedKey:@"tintColor"];
    UIColor *color = [[TiUtils colorValue:colorValue] color];
    UIFont *font = [[TiUtils fontValue:[self valueForUndefinedKey:@"font"] def:nil] font];

    NSMutableArray<UIBarButtonItem *> *items = [NSMutableArray arrayWithCapacity:labels.count];
    NSInteger index = 0;
    for (id entry in labels) {
      NSString *title = [TiUtils stringValue:entry];
      UIImage *image = nil;
      BOOL enabled = YES;
      NSString *accessibilityLabel = nil;

      if ([entry isKindOfClass:[NSDictionary class]]) {
        title = [TiUtils stringValue:@"title" properties:entry];
        image = [TiUtils image:[entry objectForKey:@"image"] proxy:self];
        enabled = [TiUtils boolValue:@"enabled" properties:entry def:YES];
        accessibilityLabel = [TiUtils stringValue:@"accessibilityLabel" properties:entry];
      }

      UIBarButtonItem *item = nil;
      if (image != nil) {
        item = [[UIBarButtonItem alloc] initWithImage:image style:UIBarButtonItemStylePlain target:self action:@selector(separateBarButtonItemClicked:)];
      } else {
        item = [[UIBarButtonItem alloc] initWithTitle:(title ?: @"") style:UIBarButtonItemStylePlain target:self action:@selector(separateBarButtonItemClicked:)];
      }
      item.tag = index++;
      item.enabled = enabled;
      item.hidesSharedBackground = YES;
      if (accessibilityLabel != nil) {
        item.accessibilityLabel = accessibilityLabel;
      }
      if (color != nil) {
        item.tintColor = color;
      }
      if (font != nil) {
        NSDictionary *attributes = @{ NSFontAttributeName : font };
        [item setTitleTextAttributes:attributes forState:UIControlStateNormal];
        [item setTitleTextAttributes:attributes forState:UIControlStateHighlighted];
      }
      [items addObject:item];
      [item release];
    }
    return items;
  }
  return nil;
}

- (void)separateBarButtonItemClicked:(UIBarButtonItem *)sender
{
  if ([self _hasListeners:@"click"]) {
    [self fireEvent:@"click" withObject:@{ @"index" : NUMINTEGER(sender.tag) }];
  }
}
#endif

// On iOS 26 and later, a UISegmentedControl draws its own glass background. Hide the shared
// background of the bar button item, or the bar shows two glass backgrounds.
- (BOOL)hidesSharedBackgroundInBar
{
  return YES;
}

USE_VIEW_FOR_CONTENT_WIDTH
USE_VIEW_FOR_CONTENT_HEIGHT

#ifndef TI_USE_AUTOLAYOUT
- (TiDimension)defaultAutoWidthBehavior:(id)unused
{
  return TiDimensionAutoSize;
}
- (TiDimension)defaultAutoHeightBehavior:(id)unused
{
  return TiDimensionAutoSize;
}
#endif

@end
