/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */

#ifndef TI_USE_AUTOLAYOUT

#import <Foundation/Foundation.h>

@class TiViewProxy;

/**
 Layout queue utility class.
 */
@interface TiLayoutQueue : NSObject {
}

/**
 Adds view proxy to the layout queue.
 @param newViewProxy The view proxy to add.
 */
+ (void)addViewProxy:(TiViewProxy *)newViewProxy;

/**
 Forces view proxy refresh.
 @param thisProxy The view proxy to layout.
 */
+ (void)layoutProxy:(TiViewProxy *)thisProxy;

/**
 Lays out a single queued view proxy (and its children) right away instead of waiting for the layout timer.
 Use it from within a UIKit layout pass, so the result is part of the frame that is about to be drawn.
 All other queued proxies stay in the queue for the layout timer.
 Does nothing off the main thread, while the queue is being processed, or if the proxy is not queued or its
 window has not opened yet.
 @param proxy The view proxy to layout.
 @return YES if the proxy was laid out.
 */
+ (BOOL)layoutProxyIfPending:(TiViewProxy *)proxy;

+ (void)resetQueue;
@end

#endif
