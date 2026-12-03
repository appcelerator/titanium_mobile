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
 * This class keeps them in sync for the `Titanium.Network` cookie APIs:
 *
 * - reading merges both stores and collapses duplicates as required by
 *   RFC 6265 section 5.3.11 (same name, domain and path), with the WebView's
 *   copy taking precedence,
 * - adding a cookie stores it in both stores,
 * - removing a cookie removes it from both stores, including stale duplicates.
 *
 * Cookies are never copied between the stores behind the caller's back except
 * in the two directions that keep the previous behavior working:
 *
 * - cookies that `HTTPClient` received are seeded into the WebView's store
 *   before a page is loaded, so a web view gets the session of `HTTPClient`,
 * - cookies that a page set are mirrored into `NSHTTPCookieStorage` after the
 *   page loaded, so `HTTPClient` gets the session of a web view.
 *
 * Both directions remember which cookies they copied. A cookie that is only in
 * `NSHTTPCookieStorage` was received by `HTTPClient`, so it is never removed or
 * overwritten by a page load; a cookie that a page deleted is removed from
 * `NSHTTPCookieStorage` only when that page mirrored it before.
 *
 * All methods are synchronous: WebKit's cookie store completes its operations
 * asynchronously, so they are waited for and a cookie that has just been added
 * or removed is honored by the next navigation.
 */
@interface TiCookieStorage : NSObject

/**
 * Returns the cookies of both stores, without duplicates.
 * @return The cookies, sorted by domain, path and name.
 */
+ (NSArray<NSHTTPCookie *> *)allCookies;

/**
 * Returns the cookies of both stores whose domain matches the given domain,
 * following RFC 6265 section 5.1.3 (a cookie for "example.com" matches
 * "example.com" and "www.example.com"), regardless of their path.
 * @param domain The domain to match. Matching is case-insensitive.
 * @return The cookies.
 */
+ (NSArray<NSHTTPCookie *> *)cookiesForDomain:(NSString *)domain;

/**
 * Returns the cookies of both stores that match the given domain, path and
 * name. The domain matching follows RFC 6265 section 5.1.3, the path and name
 * matching is exact.
 * @param domain The domain to match. Matching is case-insensitive.
 * @param path The path to match. Pass nil to match any path.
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
 * Removes the cookies that have exactly the given domain, path and name from
 * both stores. Unlike `cookiesForDomain:`, the domain is not matched against
 * its sub-domains, so this never touches the cookies of a parent domain.
 * @param domain The domain to match. Matching is case-insensitive.
 * @param path The path to match. Pass nil to match any path.
 * @param name The name to match. Pass nil to match any name.
 */
+ (void)removeCookieForDomain:(NSString *)domain path:(NSString *)path name:(NSString *)name;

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
 * Seeds the cookies of `NSHTTPCookieStorage` that apply to the given URL into
 * the WebView's cookie store, so that a web view sends the cookies that
 * `HTTPClient` has received.
 *
 * A cookie is only seeded when it is new or its value changed, so a cookie that
 * a website deleted is not seeded again.
 * @param url The URL that is about to be loaded.
 */
+ (void)syncCookiesForURL:(NSURL *)url;

/**
 * Mirrors the WebView's cookies into `NSHTTPCookieStorage` after a page loaded,
 * so that `HTTPClient` sends the cookies that the page has received.
 *
 * Cookies that were mirrored before and that the web view no longer has (for
 * example because the website deleted them with an expiry date in the past) are
 * removed from `NSHTTPCookieStorage` again. Cookies that `HTTPClient` received
 * itself are never removed or overwritten.
 * @param domain The domain of the loaded page, used to limit the removal of
 * deleted cookies to the page that was just loaded.
 */
+ (void)syncCookiesFromWebViewForDomain:(NSString *)domain;

@end
