/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */
#if defined(USE_TI_UITABLEVIEW) || defined(USE_TI_UILISTVIEW)

#import "TiTableHeaderFooterWrapper.h"
#import <TitaniumKit/TiUIView.h>
#import <TitaniumKit/TiViewProxy.h>

@implementation TiTableHeaderFooterWrapper

+ (TiTableHeaderFooterWrapper *)wrapperForView:(UIView *)view ofSection:(BOOL)ofSection
{
  if (view == nil) {
    return nil;
  }
  // The table asks for a section view again on every reload.
  UIView *wrapper = view.superview.superview;
  if ([wrapper isKindOfClass:[TiTableHeaderFooterWrapper class]]) {
    ((TiTableHeaderFooterWrapper *)wrapper)->ofSection = ofSection;
    return (TiTableHeaderFooterWrapper *)wrapper;
  }
  return [[[TiTableHeaderFooterWrapper alloc] initWithView:view ofSection:ofSection] autorelease];
}

+ (UIColor *)fullWidthBackgroundColorOfView:(UIView *)view
{
  UIColor *color = view.backgroundColor;
  if (color == nil || view.hidden || view.alpha < 1 || CGColorGetAlpha(color.CGColor) < 1) {
    // A translucent color would be drawn twice where the view is.
    return nil;
  }
  if ([view isKindOfClass:[TiUIView class]]) {
    // A gradient or an image covers the color and ends with the view.
    TiProxy *proxy = [(TiUIView *)view proxy];
    if ([proxy valueForUndefinedKey:@"backgroundGradient"] != nil || [proxy valueForUndefinedKey:@"backgroundImage"] != nil) {
      return nil;
    }
  }
  return color;
}

// What fullWidthBackgroundColorOfView: reads from the layer of a view.
static NSArray<NSString *> *TiTableHeaderFooterBackgroundKeyPaths(void)
{
  return @[ @"backgroundColor", @"opacity", @"hidden" ];
}

+ (void)startObserver:(NSObject *)observer ofBackgroundOfLayer:(CALayer *)layer
{
  for (NSString *keyPath in TiTableHeaderFooterBackgroundKeyPaths()) {
    [layer addObserver:observer forKeyPath:keyPath options:0 context:NULL];
  }
}

+ (void)stopObserver:(NSObject *)observer ofBackgroundOfLayer:(CALayer *)layer
{
  for (NSString *keyPath in TiTableHeaderFooterBackgroundKeyPaths()) {
    [layer removeObserver:observer forKeyPath:keyPath];
  }
}

- (void)dealloc
{
  [self observeBackgroundOfView:nil];
  [super dealloc];
}

// The wrapper takes the background color of the view, also one that is set
// while nothing else changes.
- (void)observeBackgroundOfView:(UIView *)view
{
  CALayer *layer = view.layer;
  if (layer == backgroundLayer) {
    return;
  }
  if (backgroundLayer != nil) {
    [TiTableHeaderFooterWrapper stopObserver:self ofBackgroundOfLayer:backgroundLayer];
    [backgroundLayer release];
  }
  backgroundLayer = [layer retain];
  if (backgroundLayer != nil) {
    [TiTableHeaderFooterWrapper startObserver:self ofBackgroundOfLayer:backgroundLayer];
  }
}

- (void)updateBackground
{
  UIView *view = contentView.subviews.firstObject;
  [self observeBackgroundOfView:view];
  self.backgroundColor = [TiTableHeaderFooterWrapper fullWidthBackgroundColorOfView:view];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
  if (object == backgroundLayer) {
    [self updateBackground];
  }
}

- (id)initWithView:(UIView *)view ofSection:(BOOL)ofSection_
{
  CGRect frame = CGRectMake(0, 0, view.bounds.size.width, view.bounds.size.height);
  if (self = [super initWithFrame:frame]) {
    ofSection = ofSection_;
    // The view is laid out in the bounds of its superview, so it gets one
    // that ends at the safe area.
    contentView = [[UIView alloc] initWithFrame:frame];
    [self addSubview:contentView];
    [contentView release];
    view.frame = frame;
    [contentView addSubview:view];
  }
  return self;
}

- (void)fitHeight
{
  CGRect frame = self.bounds;
  frame.size.height = contentView.subviews.firstObject.bounds.size.height;
  self.frame = frame;
  // A relayout of the view has moved it, so put it back at the top.
  [self setNeedsLayout];
}

- (void)safeAreaInsetsDidChange
{
  [super safeAreaInsetsDidChange];
  [self setNeedsLayout];
}

- (void)layoutSubviews
{
  [super layoutSubviews];

  // The insets of the wrapper itself are zero wherever UIKit has already
  // moved it out of the side safe area, as in the inset-grouped style.
  UIEdgeInsets insets = self.safeAreaInsets;
  CGSize size = self.bounds.size;
  CGFloat width = MAX(0, size.width - insets.left - insets.right);
  BOOL widthChanged = width != contentView.bounds.size.width;

  // A table header or footer view is laid out in a box as tall as the table,
  // as it was without the wrapper.
  CGFloat height = ofSection ? size.height : MAX(size.height, self.superview.bounds.size.height);
  contentView.frame = CGRectMake(insets.left, 0, width, height);
  [self updateBackground];

  for (UIView *view in contentView.subviews) {
    // UIKit stretched the view to the width of the table, so it fills the
    // width here too.
    CGSize oldSize = view.bounds.size;
    view.frame = CGRectMake(0, 0, width, ofSection ? size.height : oldSize.height);
    if (![view isKindOfClass:[TiUIView class]]) {
      continue;
    }
    TiViewProxy *proxy = (TiViewProxy *)[(TiUIView *)view proxy];
    if (ofSection) {
      if (!CGSizeEqualToSize(oldSize, view.bounds.size)) {
        // The table has measured the view at this size already.
        [proxy layoutChildren:NO];
      }
    } else if (widthChanged) {
      // The height of the view can depend on the width it is laid out in.
      // Only a new width counts: a view that is not as wide as the table is
      // stretched above after every relayout, which must not start another.
      [proxy parentSizeWillChange];
    }
  }
}

@end

#endif
