/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */

#import "TiCookieStorage.h"

#if __has_feature(modules)
@import WebKit;
#else
#import <WebKit/WebKit.h>
#endif

/**
 * Time to wait for a WebKit cookie store operation. The operations complete in
 * milliseconds, the timeout only makes sure that a hanging WebKit process can
 * never block the JavaScript thread forever.
 */
static const NSTimeInterval TiCookieStorageTimeout = 5.0;

/**
 * Runs the given operation on the WebView's cookie store and waits until its
 * completion handler has been called.
 *
 * WebKit calls the completion handlers on the main thread, so the main run loop
 * is pumped while waiting when this is called from the main thread. From any
 * other thread the condition is used for waiting, because the completion
 * handler is executed by the main thread anyway.
 *
 * @param start The block that starts the operation. It has to call the given
 * completion block once the operation has finished.
 * @return YES if the operation completed, NO if it timed out.
 */
static BOOL TiCookieStorageWait(void (^start)(void (^complete)(void)))
{
  NSCondition *condition = [[NSCondition alloc] init];
  __block BOOL finished = NO;

  // Start the operation before locking, a synchronously called completion
  // handler would deadlock on the non-recursive lock otherwise.
  start(^{
    [condition lock];
    finished = YES;
    [condition signal];
    [condition unlock];
  });

  BOOL success = NO;
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:TiCookieStorageTimeout];

  [condition lock];
  while (!finished) {
    if ([NSThread isMainThread]) {
      [condition unlock];
      [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
      [condition lock];
    } else if (![condition waitUntilDate:deadline]) {
      break;
    }
    if (!finished && [deadline timeIntervalSinceNow] <= 0) {
      break;
    }
  }
  success = finished;
  [condition unlock];
  [condition release];

  return success;
}

@implementation TiCookieStorage

#pragma mark - Stores

/**
 * The cookie store that is shared by all WebViews of the app.
 * @return The cookie store of the default website data store.
 */
+ (WKHTTPCookieStore *)webViewCookieStore
{
  return [[WKWebsiteDataStore defaultDataStore] httpCookieStore];
}

/**
 * All cookies of the WebView's cookie store.
 * @return The cookies, or an empty array if the store did not respond in time.
 */
+ (NSArray<NSHTTPCookie *> *)webViewCookies
{
  __block NSArray *cookies = nil;

  TiCookieStorageWait(^(void (^complete)(void)) {
    [[self webViewCookieStore] getAllCookies:^(NSArray<NSHTTPCookie *> *result) {
      cookies = [result retain];
      complete();
    }];
  });

  return [cookies autorelease];
}

/**
 * All cookies of the HTTP cookie storage used by HTTPClient.
 * @return The cookies.
 */
+ (NSArray<NSHTTPCookie *> *)httpCookies
{
  return [[NSHTTPCookieStorage sharedHTTPCookieStorage] cookies];
}

/**
 * A key that identifies a cookie as defined in RFC 6265 section 5.3.11.
 * @param cookie The cookie.
 * @return The key, made of the name, domain and path of the cookie.
 */
+ (NSString *)keyForCookie:(NSHTTPCookie *)cookie
{
  return [NSString stringWithFormat:@"%@|%@|%@", [cookie name], [self normalizedDomain:[cookie domain]], [cookie path]];
}

/**
 * Normalizes a cookie domain for comparisons.
 * @param domain The domain.
 * @return The domain in lower case and without a leading dot.
 */
+ (NSString *)normalizedDomain:(NSString *)domain
{
  NSString *normalized = [domain lowercaseString];
  if ([normalized hasPrefix:@"."]) {
    normalized = [normalized substringFromIndex:1];
  }
  return normalized;
}

/**
 * Checks whether a domain matches a cookie domain following the domain matching
 * rules of RFC 6265 section 5.1.3.
 * @param domain The domain of the request or of the loaded page.
 * @param cookieDomain The domain of the cookie.
 * @return YES if the cookie applies to the domain.
 */
+ (BOOL)domain:(NSString *)domain matchesCookieDomain:(NSString *)cookieDomain
{
  NSString *host = [self normalizedDomain:domain];
  NSString *cookieHost = [self normalizedDomain:cookieDomain];

  if (host.length == 0 || cookieHost.length == 0) {
    return NO;
  }
  if ([host isEqualToString:cookieHost]) {
    return YES;
  }

  return [host hasSuffix:[@"." stringByAppendingString:cookieHost]];
}

/**
 * Removes duplicate cookies, keeping the last cookie for each name, domain and
 * path as required by RFC 6265 section 5.3.11.
 * @param cookies The cookies to filter.
 * @return The unique cookies.
 */
+ (NSArray<NSHTTPCookie *> *)uniqueCookies:(NSArray<NSHTTPCookie *> *)cookies
{
  NSMutableDictionary<NSString *, NSHTTPCookie *> *unique = [NSMutableDictionary dictionaryWithCapacity:[cookies count]];

  for (NSHTTPCookie *cookie in cookies) {
    [unique setObject:cookie forKey:[self keyForCookie:cookie]];
  }

  return [unique allValues];
}

#pragma mark - Reading

+ (NSArray<NSHTTPCookie *> *)allCookies
{
  NSMutableArray<NSHTTPCookie *> *cookies = [NSMutableArray arrayWithArray:[self httpCookies]];
  [cookies addObjectsFromArray:[self webViewCookies] ?: @[]];

  return [self uniqueCookies:cookies];
}

+ (NSArray<NSHTTPCookie *> *)cookiesForDomain:(NSString *)domain
{
  return [self cookiesForDomain:domain path:nil name:nil];
}

+ (NSArray<NSHTTPCookie *> *)cookiesForDomain:(NSString *)domain path:(NSString *)path name:(NSString *)name
{
  NSArray<NSHTTPCookie *> *cookies = [self allCookies];

  if (path == nil || [path isEqualToString:@""]) {
    path = @"/";
  }

  NSMutableArray<NSHTTPCookie *> *matches = [NSMutableArray array];
  for (NSHTTPCookie *cookie in cookies) {
    if (![self domain:domain matchesCookieDomain:[cookie domain]]) {
      continue;
    }
    if (name != nil && ![[cookie name] isEqualToString:name]) {
      continue;
    }
    if (![[cookie path] isEqualToString:path]) {
      continue;
    }
    [matches addObject:cookie];
  }

  return matches;
}

#pragma mark - Writing

+ (void)addCookie:(NSHTTPCookie *)cookie
{
  if (cookie == nil) {
    return;
  }

  // RFC 6265 section 5.3.11: a new cookie evicts a cookie with the same name,
  // domain and path instead of being stored next to it.
  [self removeCookie:cookie];

  [[NSHTTPCookieStorage sharedHTTPCookieStorage] setCookie:cookie];
  TiCookieStorageWait(^(void (^complete)(void)) {
    [[self webViewCookieStore] setCookie:cookie
                       completionHandler:^{
                         complete();
                       }];
  });
}

#pragma mark - Removing

+ (void)removeCookie:(NSHTTPCookie *)cookie
{
  NSString *key = [self keyForCookie:cookie];
  NSHTTPCookieStorage *storage = [NSHTTPCookieStorage sharedHTTPCookieStorage];

  for (NSHTTPCookie *storedCookie in [[[self httpCookies] copy] autorelease]) {
    if ([[self keyForCookie:storedCookie] isEqualToString:key]) {
      [storage deleteCookie:storedCookie];
    }
  }

  NSMutableArray<NSHTTPCookie *> *webViewCookies = [NSMutableArray array];
  for (NSHTTPCookie *storedCookie in [self webViewCookies]) {
    if ([[self keyForCookie:storedCookie] isEqualToString:key]) {
      [webViewCookies addObject:storedCookie];
    }
  }
  [self removeWebViewCookies:webViewCookies];
}

+ (void)removeCookiesForDomain:(NSString *)domain
{
  NSHTTPCookieStorage *storage = [NSHTTPCookieStorage sharedHTTPCookieStorage];

  for (NSHTTPCookie *cookie in [[[self httpCookies] copy] autorelease]) {
    if ([self domain:domain matchesCookieDomain:[cookie domain]]) {
      [storage deleteCookie:cookie];
    }
  }

  NSMutableArray<NSHTTPCookie *> *webViewCookies = [NSMutableArray array];
  for (NSHTTPCookie *cookie in [self webViewCookies]) {
    if ([self domain:domain matchesCookieDomain:[cookie domain]]) {
      [webViewCookies addObject:cookie];
    }
  }
  [self removeWebViewCookies:webViewCookies];
}

+ (void)removeAllCookies
{
  NSHTTPCookieStorage *storage = [NSHTTPCookieStorage sharedHTTPCookieStorage];

  for (NSHTTPCookie *cookie in [[[self httpCookies] copy] autorelease]) {
    [storage deleteCookie:cookie];
  }

  [self removeWebViewCookies:[self webViewCookies]];
}

/**
 * Removes the given cookies from the WebView's cookie store and waits until
 * WebKit has processed all of them.
 * @param cookies The cookies to remove, as returned by the WebKit cookie store.
 */
+ (void)removeWebViewCookies:(NSArray<NSHTTPCookie *> *)cookies
{
  if ([cookies count] == 0) {
    return;
  }

  TiCookieStorageWait(^(void (^complete)(void)) {
    __block NSUInteger pending = [cookies count];

    for (NSHTTPCookie *cookie in cookies) {
      [[self webViewCookieStore] deleteCookie:cookie
                            completionHandler:^{
                              if (--pending == 0) {
                                complete();
                              }
                            }];
    }
  });
}

#pragma mark - Synchronization

+ (void)syncCookiesForDomain:(NSString *)domain
{
  if ([domain length] == 0) {
    return;
  }

  NSHTTPCookieStorage *storage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
  NSMutableDictionary<NSString *, NSHTTPCookie *> *webViewCookies = [NSMutableDictionary dictionary];

  for (NSHTTPCookie *cookie in [self webViewCookies]) {
    if ([self domain:domain matchesCookieDomain:[cookie domain]]) {
      [webViewCookies setObject:cookie forKey:[self keyForCookie:cookie]];
    }
  }

  // Drop the cookies of this domain that the web view no longer has, so that a
  // cookie deleted by a website is not resurrected here.
  for (NSHTTPCookie *cookie in [[[self httpCookies] copy] autorelease]) {
    if (![self domain:domain matchesCookieDomain:[cookie domain]]) {
      continue;
    }
    if (![webViewCookies objectForKey:[self keyForCookie:cookie]]) {
      [storage deleteCookie:cookie];
    }
  }

  // Store the web view's cookies so that HTTPClient sends them too.
  for (NSHTTPCookie *cookie in [webViewCookies allValues]) {
    [storage setCookie:cookie];
  }
}

@end
