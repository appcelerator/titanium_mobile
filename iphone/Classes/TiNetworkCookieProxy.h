/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */

#import <TitaniumKit/TiProxy.h>

@interface TiNetworkCookieProxy : TiProxy {
  NSMutableDictionary *_cookieDict;
}

@property (nonatomic) BOOL isHTTPOnly;
- (id)initWithCookie:(NSHTTPCookie *)cookie andPageContext:(id<TiEvaluator>)context;
- (NSHTTPCookie *)newCookie;

/**
 * Creates a cookie proxy for each of the given cookies.
 * @param cookies The cookies to wrap.
 * @param context The evaluation context of the proxies.
 * @return The cookie proxies.
 */
+ (NSArray *)proxiesForCookies:(NSArray<NSHTTPCookie *> *)cookies pageContext:(id<TiEvaluator>)context;
@end
