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
 */
@interface TiTableHeaderFooterWrapper : UIView {
  UIView *contentView;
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
 * Gives the wrapper the height of its view. The table reads it when the
 * wrapper is set as its header or footer view again.
 */
- (void)fitHeight;

@end

#endif
