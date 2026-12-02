/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */

#import <Foundation/Foundation.h>

/**
 * Single entry point for the cookies that are used by Titanium's network layer.
 *
 * iOS keeps cookies in two independent stores:
 *
 * - `NSHTTPCookieStorage` - used by `NSURLSession`, and therefore by
 *   <Titanium.Network.HTTPClient>.
 * - `WKHTTPCookieStore` - used by `WKWebView`, and therefore by
 *   <Titanium.UI.WebView>.
 *
 * Both stores are read, written and cleared together so that the
 * `Titanium.Network` cookie APIs control the cookies that are actually sent by
 * HTTPClient and by a WebView. Reading merges both stores and collapses
 * duplicates that violate RFC 6265 section 5.3.11 (same name, domain and path),
 * with the WebView's copy taking precedence because it is the store the web
 * content itself updates.
 *
 * All methods are synchronous: operations on the WebKit cookie store block
 * until WebKit has completed them, so a cookie that has just been added or
 * removed is honored by the next navigation.
 */
@interface TiCookieStorage : NSObject

/**
 * Returns the cookies of both stores, without duplicates.
 * @return The cookies.
 */
+ (NSArray<NSHTTPCookie *> *)allCookies;

/**
 * Returns the cookies of both stores whose domain matches the given domain,
 * following RFC 6265 section 5.1.3 (a cookie for "example.com" matches
 * "example.com" and "www.example.com").
 * @param domain The domain to match. Matching is case-insensitive.
 * @return The cookies.
 */
+ (NSArray<NSHTTPCookie *> *)cookiesForDomain:(NSString *)domain;

/**
 * Returns the cookies of both stores that match the given domain, path and
 * name. Matching is exact for the path and the name, and follows RFC 6265
 * section 5.1.3 for the domain.
 * @param domain The domain to match. Matching is case-insensitive.
 * @param path The path to match. Defaults to "/" when empty.
 * @param name The name to match. Pass nil to match any name.
 * @return The cookies.
 */
+ (NSArray<NSHTTPCookie *> *)cookiesForDomain:(NSString *)domain path:(NSString *)path name:(NSString *)name;

/**
 * Adds a cookie to both stores, evicting cookies that have the same name,
 * domain and path first as required by RFC 6265 section 5.3.11.
 * @param cookie The cookie to add.
 */
+ (void)addCookie:(NSHTTPCookie *)cookie;

/**
 * Removes the cookies that have the same name, domain and path as the given
 * cookie from both stores.
 * @param cookie The cookie to remove.
 */
+ (void)removeCookie:(NSHTTPCookie *)cookie;

/**
 * Removes all cookies whose domain matches the given domain from both stores.
 * @param domain The domain to match. Matching is case-insensitive.
 */
+ (void)removeCookiesForDomain:(NSString *)domain;

/**
 * Removes all cookies from both stores.
 */
+ (void)removeAllCookies;

/**
 * Mirrors the WebView's cookies of the given domain into `NSHTTPCookieStorage`
 * so that HTTPClient sends the cookies a web view has received.
 *
 * Cookies that no longer exist in the WebView's cookie store are removed from
 * `NSHTTPCookieStorage` as well. Without that, a cookie deleted by a website
 * (for example with an expiry date in the past) would keep being sent by
 * HTTPClient and would reappear in `Titanium.Network.getHTTPCookies` results.
 *
 * @param domain The domain of the loaded page. Needed to know which cookies of
 * the HTTP cookie storage belong to the page that has just been loaded.
 */
+ (void)syncCookiesForDomain:(NSString *)domain;

@end
