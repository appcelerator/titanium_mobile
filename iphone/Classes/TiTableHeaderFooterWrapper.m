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
