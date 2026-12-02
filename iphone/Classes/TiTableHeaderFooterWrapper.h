/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */
#if defined(USE_TI_UITABLEVIEW) || defined(USE_TI_UILISTVIEW)

#import <UIKit/UIKit.h>

/**
 * Keeps a header or footer view of a table between the left and right safe
 * area (the notch in landscape, a vertical bar).
 *
 * UIKit stretches these views across the whole table and only insets the
 * content of cells, so the table gets this wrapper and the view sits inside.
 * The wrapper takes the background color of the view, so the color still
 * runs from edge to edge like the background of a row.
 */
@interface TiTableHeaderFooterWrapper : UIView {
  UIView *contentView;
  CALayer *backgroundLayer;
  BOOL ofSection;
}

/**
 * Returns the wrapper of a view, a new one when the view has none.
 * @param view The header or footer view.
 * @param ofSection YES for the header or footer of a section, whose height
 * comes from the table. NO for the header or footer of the table, which takes
 * the height of the view.
 */
+ (TiTableHeaderFooterWrapper *)wrapperForView:(UIView *)view ofSection:(BOOL)ofSection;

/**
 * Returns the background color of a header or footer view that the full width
 * around the view is filled with, nil when it has none that can be used.
 * @param view The header or footer view.
 */
+ (UIColor *)fullWidthBackgroundColorOfView:(UIView *)view;

/**
 * Tells an observer when the result of fullWidthBackgroundColorOfView: can
 * have changed, so a color that is set later reaches the full width too.
 * The observer gets observeValueForKeyPath:ofObject:change:context: with the
 * layer of the view as the object.
 * @param observer The observer. It keeps the layer and stops with it.
 * @param layer The layer of the header or footer view.
 */
+ (void)startObserver:(NSObject *)observer ofBackgroundOfLayer:(CALayer *)layer;

/**
 * Ends what startObserver:ofBackgroundOfLayer: started.
 */
+ (void)stopObserver:(NSObject *)observer ofBackgroundOfLayer:(CALayer *)layer;

/**
 * Gives the wrapper the height of its view. The table reads it when the
 * wrapper is set as its header or footer view again.
 */
- (void)fitHeight;

@end

#endif
