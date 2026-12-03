/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */

#import "TiCookieStorage.h"

#if defined(USE_TI_NETWORK) || defined(USE_TI_UIWEBVIEW)

#ifdef USE_TI_UIWEBVIEW
#if __has_feature(modules)
@import WebKit;
#else
#import <WebKit/WebKit.h>
#endif
#endif

/**
 * Time to wait for a WebKit cookie store operation. The operations complete in
 * milliseconds, the timeout only makes sure that a hanging WebKit process can
 * never block the JavaScript thread forever.
 */
static const NSTimeInterval TiCookieStorageTimeout = 5.0;

/**
 * Values of the cookies that were mirrored from the WebView's cookie store into
 * NSHTTPCookieStorage, keyed by cookie key.
 */
static NSMutableDictionary<NSString *, NSString *> *TiCookieStorageMirroredValues = nil;

/**
 * Values of the cookies that were seeded from NSHTTPCookieStorage into the
 * WebView's cookie store, keyed by cookie key.
 */
static NSMutableDictionary<NSString *, NSString *> *TiCookieStorageSeededValues = nil;

@interface TiCookieStorage ()
+ (NSMutableDictionary<NSString *, NSString *> *)stateDictionary:(NSMutableDictionary<NSString *, NSString *> **)dictionary;
+ (NSString *)mirroredValueForKey:(NSString *)key;
+ (void)setMirroredValue:(NSString *)value forKey:(NSString *)key;
+ (void)removeMirroredValueForKey:(NSString *)key;
+ (NSString *)seededValueForKey:(NSString *)key;
+ (void)setSeededValue:(NSString *)value forKey:(NSString *)key;
+ (void)resetState;
+ (void)pruneState;
+ (NSString *)normalizedDomain:(NSString *)domain;
+ (NSArray<NSHTTPCookie *> *)httpCookies;
+ (NSString *)keyForCookie:(NSHTTPCookie *)cookie;
+ (BOOL)domain:(NSString *)domain matchesCookieDomain:(NSString *)cookieDomain;
+ (BOOL)removeMatchingCookies:(BOOL (^)(NSHTTPCookie *cookie))predicate;
+ (void)removeSeededValueForKey:(NSString *)key;
+ (BOOL)webViewOwnsHTTPCookie:(NSHTTPCookie *)cookie key:(NSString *)key;
@end

/**
 * Removes the entries of the given dictionary whose key is not in the given
 * set.
 * @param values The dictionary to prune.
 * @param keys The keys to keep.
 */
static void TiCookieStoragePruneValues(NSMutableDictionary<NSString *, NSString *> *values, NSSet<NSString *> *keys)
{
  for (NSString *key in [values allKeys]) {
    if (![keys containsObject:key]) {
      [values removeObjectForKey:key];
    }
  }
}

@implementation TiCookieStorage

#pragma mark - State

+ (NSMutableDictionary<NSString *, NSString *> *)stateDictionary:(NSMutableDictionary<NSString *, NSString *> **)dictionary
{
  @synchronized(self) {
    if (*dictionary == nil) {
      *dictionary = [[NSMutableDictionary alloc] init];
    }
    return *dictionary;
  }
}

+ (NSString *)valueForKey:(NSString *)key inDictionary:(NSMutableDictionary<NSString *, NSString *> **)dictionary
{
  @synchronized(self) {
    return [[[[self stateDictionary:dictionary] objectForKey:key] retain] autorelease];
  }
}

+ (void)setValue:(NSString *)value forKey:(NSString *)key inDictionary:(NSMutableDictionary<NSString *, NSString *> **)dictionary
{
  @synchronized(self) {
    [[self stateDictionary:dictionary] setObject:value forKey:key];
  }
}

+ (void)removeValueForKey:(NSString *)key inDictionary:(NSMutableDictionary<NSString *, NSString *> **)dictionary
{
  @synchronized(self) {
    [[self stateDictionary:dictionary] removeObjectForKey:key];
  }
}

+ (NSString *)mirroredValueForKey:(NSString *)key
{
  return [self valueForKey:key inDictionary:&TiCookieStorageMirroredValues];
}

+ (void)setMirroredValue:(NSString *)value forKey:(NSString *)key
{
  [self setValue:value forKey:key inDictionary:&TiCookieStorageMirroredValues];
}

+ (void)removeMirroredValueForKey:(NSString *)key
{
  [self removeValueForKey:key inDictionary:&TiCookieStorageMirroredValues];
}

+ (void)removeSeededValueForKey:(NSString *)key
{
  [self removeValueForKey:key inDictionary:&TiCookieStorageSeededValues];
}

+ (NSString *)seededValueForKey:(NSString *)key
{
  return [self valueForKey:key inDictionary:&TiCookieStorageSeededValues];
}

+ (void)setSeededValue:(NSString *)value forKey:(NSString *)key
{
  [self setValue:value forKey:key inDictionary:&TiCookieStorageSeededValues];
}

+ (void)resetState
{
  @synchronized(self) {
    [TiCookieStorageMirroredValues removeAllObjects];
    [TiCookieStorageSeededValues removeAllObjects];
  }
}

/**
 * Forgets the cookies that are no longer in the HTTP cookie storage.
 */
+ (void)pruneState
{
  NSMutableSet<NSString *> *keys = [NSMutableSet set];
  for (NSHTTPCookie *cookie in [self httpCookies]) {
    [keys addObject:[self keyForCookie:cookie]];
  }

  @synchronized(self) {
    if (TiCookieStorageMirroredValues != nil) {
      TiCookieStoragePruneValues(TiCookieStorageMirroredValues, keys);
    }
    if (TiCookieStorageSeededValues != nil) {
      TiCookieStoragePruneValues(TiCookieStorageSeededValues, keys);
    }
  }
}

#pragma mark - Cookies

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
  return [NSString stringWithFormat:@"%@|%@|%@", [cookie name], [self normalizedDomain:[cookie domain]], [cookie path] ?: @"/"];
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

  if ([host length] == 0 || [cookieHost length] == 0) {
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
 * @return The unique cookies, sorted by domain, path and name.
 */
+ (NSArray<NSHTTPCookie *> *)uniqueCookies:(NSArray<NSHTTPCookie *> *)cookies
{
  NSMutableDictionary<NSString *, NSHTTPCookie *> *unique = [NSMutableDictionary dictionaryWithCapacity:[cookies count]];

  for (NSHTTPCookie *cookie in cookies) {
    [unique setObject:cookie forKey:[self keyForCookie:cookie]];
  }

  return [[unique allValues] sortedArrayUsingComparator:^NSComparisonResult(NSHTTPCookie *cookie1, NSHTTPCookie *cookie2) {
    NSComparisonResult result = [[cookie1 domain] caseInsensitiveCompare:[cookie2 domain]];
    if (result != NSOrderedSame) {
      return result;
    }
    result = [[cookie1 path] compare:[cookie2 path]];
    if (result != NSOrderedSame) {
      return result;
    }
    return [[cookie1 name] compare:[cookie2 name]];
  }];
}

#pragma mark - WebKit access

/**
 * Starts an operation on the WebView's cookie store and waits until its
 * completion handler has been called.
 *
 * WebKit calls the completion handlers on the main thread, so the main run loop
 * is pumped while waiting when this is called from the main thread. From any
 * other thread a condition is used, because the completion handler is executed
 * by the main thread anyway.
 *
 * @param start Block that starts the operation. It has to call the given
 * completion block once the operation has finished.
 * @return YES if the operation completed, NO if it timed out.
 */
+ (BOOL)waitForWebViewOperation:(void (^)(void (^complete)(void)))start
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

  if (!success) {
    NSLog(@"[WARN] Timed out while waiting for the WebView cookie store");
  }

  return success;
}

/**
 * Runs a compound operation on the WebView's cookie store as a single wait, so
 * that one API call only blocks once.
 * @param operation The operation. It has to call the given completion block
 * once all of its WebKit operations have finished.
 * @return YES if the operation completed, NO if it timed out.
 */
+ (BOOL)performWebViewOperation:(void (^)(void (^complete)(void)))operation
{
#ifdef USE_TI_UIWEBVIEW
  return [self waitForWebViewOperation:operation];
#else
  return YES;
#endif
}

#ifdef USE_TI_UIWEBVIEW

/**
 * The cookie store that is shared by all WebViews of the app.
 * @return The cookie store of the default website data store.
 */
+ (WKHTTPCookieStore *)webViewCookieStore
{
  return [[WKWebsiteDataStore defaultDataStore] httpCookieStore];
}

#endif

/**
 * All cookies of the WebView's cookie store.
 * @return The cookies, an empty array if the app has no web view, or nil if the
 * cookie store did not respond in time.
 */
+ (NSArray<NSHTTPCookie *> *)webViewCookies
{
#ifdef USE_TI_UIWEBVIEW
  NSCondition *resultLock = [[NSCondition alloc] init];
  __block NSArray *cookies = nil;
  __block BOOL abandoned = NO;

  BOOL success = [self waitForWebViewOperation:^(void (^complete)(void)) {
    [[self webViewCookieStore] getAllCookies:^(NSArray<NSHTTPCookie *> *result) {
      [resultLock lock];
      if (!abandoned) {
        cookies = [result retain];
      }
      [resultLock unlock];
      complete();
    }];
  }];

  [resultLock lock];
  if (!success) {
    // The operation may still complete later, do not keep its result then.
    abandoned = YES;
    [cookies release];
    cookies = nil;
  }
  NSArray *output = [cookies autorelease];
  [resultLock unlock];
  [resultLock release];

  return output;
#else
  return @[];
#endif
}

/**
 * Removes the given cookies from the WebView's cookie store.
 * @param cookies The cookies to remove, as returned by the WebKit cookie store.
 * @param complete Called when WebKit has removed all of them.
 */
+ (void)removeWebViewCookies:(NSArray<NSHTTPCookie *> *)cookies complete:(void (^)(void))complete
{
#ifdef USE_TI_UIWEBVIEW
  if ([cookies count] == 0) {
    complete();
    return;
  }

  __block NSUInteger pending = [cookies count];
  WKHTTPCookieStore *store = [self webViewCookieStore];

  for (NSHTTPCookie *cookie in cookies) {
    [store deleteCookie:cookie
        completionHandler:^{
          if (--pending == 0) {
            complete();
          }
        }];
  }
#else
  complete();
#endif
}

/**
 * Stores the given cookies in the WebView's cookie store.
 * @param cookies The cookies to store.
 * @param complete Called when WebKit has stored all of them.
 */
+ (void)addWebViewCookies:(NSArray<NSHTTPCookie *> *)cookies complete:(void (^)(void))complete
{
#ifdef USE_TI_UIWEBVIEW
  if ([cookies count] == 0) {
    complete();
    return;
  }

  __block NSUInteger pending = [cookies count];
  WKHTTPCookieStore *store = [self webViewCookieStore];

  for (NSHTTPCookie *cookie in cookies) {
    [store setCookie:cookie
        completionHandler:^{
          if (--pending == 0) {
            complete();
          }
        }];
  }
#else
  complete();
#endif
}

/**
 * Adds a cookie to the WebView's cookie store, replacing cookies with the same
 * name, domain and path.
 * @param cookie The cookie to add.
 * @return YES when WebKit has stored the cookie.
 */
+ (BOOL)addWebViewCookie:(NSHTTPCookie *)cookie
{
#ifdef USE_TI_UIWEBVIEW
  NSString *key = [self keyForCookie:cookie];

  return [self performWebViewOperation:^(void (^complete)(void)) {
    [[self webViewCookieStore] getAllCookies:^(NSArray<NSHTTPCookie *> *cookies) {
      NSMutableArray<NSHTTPCookie *> *duplicates = [NSMutableArray array];
      for (NSHTTPCookie *existingCookie in cookies) {
        if ([[self keyForCookie:existingCookie] isEqualToString:key]) {
          [duplicates addObject:existingCookie];
        }
      }
      [self removeWebViewCookies:duplicates
                        complete:^{
                          [self addWebViewCookies:@[ cookie ] complete:complete];
                        }];
    }];
  }];
#else
  return YES;
#endif
}

/**
 * Removes the cookies of the WebView's cookie store that match the given
 * predicate.
 * @param predicate The predicate that decides which cookies are removed.
 * @return YES when WebKit has removed all of them.
 */
+ (BOOL)removeWebViewCookiesMatching:(BOOL (^)(NSHTTPCookie *cookie))predicate
{
#ifdef USE_TI_UIWEBVIEW
  return [self performWebViewOperation:^(void (^complete)(void)) {
    [[self webViewCookieStore] getAllCookies:^(NSArray<NSHTTPCookie *> *cookies) {
      NSMutableArray<NSHTTPCookie *> *matches = [NSMutableArray array];
      for (NSHTTPCookie *cookie in cookies) {
        if (predicate(cookie)) {
          [matches addObject:cookie];
        }
      }
      [self removeWebViewCookies:matches complete:complete];
    }];
  }];
#else
  return YES;
#endif
}

#pragma mark - Reading

+ (NSArray<NSHTTPCookie *> *)allCookies
{
  NSMutableArray<NSHTTPCookie *> *cookies = [NSMutableArray arrayWithArray:[self httpCookies]];
  NSArray<NSHTTPCookie *> *webViewCookies = [self webViewCookies];

  if (webViewCookies != nil) {
    [cookies addObjectsFromArray:webViewCookies];
  }

  return [self uniqueCookies:cookies];
}

+ (NSArray<NSHTTPCookie *> *)cookiesForDomain:(NSString *)domain
{
  return [self cookiesForDomain:domain path:nil name:nil];
}

+ (NSArray<NSHTTPCookie *> *)cookiesForDomain:(NSString *)domain path:(NSString *)path name:(NSString *)name
{
  NSMutableArray<NSHTTPCookie *> *matches = [NSMutableArray array];

  for (NSHTTPCookie *cookie in [self allCookies]) {
    if (![self domain:domain matchesCookieDomain:[cookie domain]]) {
      continue;
    }
    if (name != nil && ![[cookie name] isEqualToString:name]) {
      continue;
    }
    if (path != nil && ![[cookie path] isEqualToString:path]) {
      continue;
    }
    [matches addObject:cookie];
  }

  return matches;
}

#pragma mark - Adding

+ (void)addCookie:(NSHTTPCookie *)cookie
{
  if (cookie == nil) {
    return;
  }

  NSString *key = [self keyForCookie:cookie];
  NSHTTPCookieStorage *storage = [NSHTTPCookieStorage sharedHTTPCookieStorage];

  [storage setCookie:cookie];
  [self removeMirroredValueForKey:key];
  [self setSeededValue:[cookie value] forKey:key];
  [self addWebViewCookie:cookie];
}

#pragma mark - Removing

+ (void)removeCookie:(NSHTTPCookie *)cookie
{
  if (cookie == nil) {
    return;
  }

  NSString *key = [self keyForCookie:cookie];
  [self removeMatchingCookies:^BOOL(NSHTTPCookie *candidate) {
    return [[self keyForCookie:candidate] isEqualToString:key];
  }];
  [self removeMirroredValueForKey:key];
}

+ (void)removeCookieForDomain:(NSString *)domain path:(NSString *)path name:(NSString *)name
{
  NSString *cookieDomain = [self normalizedDomain:domain];

  [self removeMatchingCookies:^BOOL(NSHTTPCookie *candidate) {
    if (![[self normalizedDomain:[candidate domain]] isEqualToString:cookieDomain]) {
      return NO;
    }
    if (name != nil && ![[candidate name] isEqualToString:name]) {
      return NO;
    }
    return path == nil || [[candidate path] isEqualToString:path];
  }];
}

+ (void)removeCookiesForDomain:(NSString *)domain
{
  [self removeMatchingCookies:^BOOL(NSHTTPCookie *candidate) {
    return [self domain:domain matchesCookieDomain:[candidate domain]];
  }];
}

+ (void)removeAllCookies
{
  [self removeMatchingCookies:^BOOL(NSHTTPCookie *candidate) {
    return YES;
  }];
  [self resetState];
}

/**
 * Removes every cookie of both stores that matches the given predicate.
 * @param predicate The predicate that decides which cookies are removed.
 * @return YES if the cookies were removed from both stores, NO if the WebView's
 * cookie store did not respond and nothing was removed.
 */
+ (BOOL)removeMatchingCookies:(BOOL (^)(NSHTTPCookie *cookie))predicate
{
  if (![self removeWebViewCookiesMatching:predicate]) {
    return NO;
  }

  NSHTTPCookieStorage *storage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
  for (NSHTTPCookie *cookie in [[[self httpCookies] copy] autorelease]) {
    if (predicate(cookie)) {
      [storage deleteCookie:cookie];
    }
  }

  [self pruneState];

  return YES;
}

#pragma mark - Synchronization

+ (void)syncCookiesForURL:(NSURL *)url
{
#ifdef USE_TI_UIWEBVIEW
  if (url == nil) {
    return;
  }

  NSArray<NSHTTPCookie *> *cookies = [[NSHTTPCookieStorage sharedHTTPCookieStorage] cookiesForURL:url];
  if ([cookies count] == 0) {
    return;
  }

  [self performWebViewOperation:^(void (^complete)(void)) {
    [[self webViewCookieStore] getAllCookies:^(NSArray<NSHTTPCookie *> *webViewCookies) {
      NSMutableDictionary<NSString *, NSHTTPCookie *> *webViewCookiesByKey = [NSMutableDictionary dictionaryWithCapacity:[webViewCookies count]];
      NSMutableArray<NSHTTPCookie *> *cookiesToSeed = [NSMutableArray array];

      for (NSHTTPCookie *webViewCookie in webViewCookies) {
        [webViewCookiesByKey setObject:webViewCookie forKey:[self keyForCookie:webViewCookie]];
      }

      for (NSHTTPCookie *cookie in cookies) {
        NSString *key = [self keyForCookie:cookie];
        NSHTTPCookie *webViewCookie = [webViewCookiesByKey objectForKey:key];

        // The web view already has the cookie. Adopt it instead of overwriting
        // it, it is the value the page is using.
        if (webViewCookie != nil) {
          if ([[webViewCookie value] isEqualToString:[cookie value]]) {
            [self setMirroredValue:[cookie value] forKey:key];
          } else {
            [self setSeededValue:[cookie value] forKey:key];
          }
          continue;
        }

        // Seeded before and HTTPClient did not change it since.
        if ([[self seededValueForKey:key] isEqualToString:[cookie value]]) {
          continue;
        }

        // Mirrored before and deleted by the website since.
        if ([[self mirroredValueForKey:key] isEqualToString:[cookie value]]) {
          continue;
        }

        [cookiesToSeed addObject:cookie];
      }

      [self addWebViewCookies:cookiesToSeed
                     complete:^{
                       for (NSHTTPCookie *cookie in cookiesToSeed) {
                         [self setSeededValue:[cookie value] forKey:[self keyForCookie:cookie]];
                       }
                       complete();
                     }];
    }];
  }];
#else
  (void)url;
#endif
}

+ (void)syncCookiesFromWebViewForDomain:(NSString *)domain
{
  NSArray<NSHTTPCookie *> *webViewCookies = [self webViewCookies];
  if (webViewCookies == nil) {
    // The state of the WebView's cookie store is unknown, do not touch the HTTP
    // cookie storage in that case.
    return;
  }

  NSHTTPCookieStorage *storage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
  NSMutableDictionary<NSString *, NSHTTPCookie *> *webViewCookiesByKey = [NSMutableDictionary dictionaryWithCapacity:[webViewCookies count]];
  NSMutableDictionary<NSString *, NSHTTPCookie *> *httpCookiesByKey = [NSMutableDictionary dictionary];

  for (NSHTTPCookie *cookie in webViewCookies) {
    [webViewCookiesByKey setObject:cookie forKey:[self keyForCookie:cookie]];
  }
  for (NSHTTPCookie *cookie in [self httpCookies]) {
    [httpCookiesByKey setObject:cookie forKey:[self keyForCookie:cookie]];
  }

  // Remove the cookies the web view owned and that the page has deleted.
  if ([domain length] > 0) {
    for (NSHTTPCookie *cookie in [[[self httpCookies] copy] autorelease]) {
      if (![self domain:domain matchesCookieDomain:[cookie domain]]) {
        continue;
      }

      NSString *key = [self keyForCookie:cookie];
      if ([webViewCookiesByKey objectForKey:key] != nil) {
        continue;
      }
      if (![self webViewOwnsHTTPCookie:cookie key:key]) {
        continue;
      }

      [storage deleteCookie:cookie];
      [self removeMirroredValueForKey:key];
      [self removeSeededValueForKey:key];
    }
  }

  // Mirror the web view's cookies, so that HTTPClient follows the values the
  // page is using.
  for (NSHTTPCookie *cookie in webViewCookies) {
    NSString *key = [self keyForCookie:cookie];
    NSHTTPCookie *httpCookie = [httpCookiesByKey objectForKey:key];

    if (httpCookie != nil && ![self webViewOwnsHTTPCookie:httpCookie key:key]) {
      if ([[httpCookie value] isEqualToString:[cookie value]]) {
        // Both stores agree, adopt the cookie so a later deletion propagates.
        [self setMirroredValue:[cookie value] forKey:key];
        continue;
      }
      if ([self mirroredValueForKey:key] != nil) {
        // HTTPClient changed the cookie, it is not ours anymore.
        [self removeMirroredValueForKey:key];
      }
      continue;
    }

    [storage setCookie:cookie];
    [self setMirroredValue:[cookie value] forKey:key];
    if ([self seededValueForKey:key] != nil) {
      [self setSeededValue:[cookie value] forKey:key];
    }
  }
}

/**
 * Checks whether the web view owns the given HTTP cookie. A cookie is owned by
 * the web view when it was mirrored from it, or when it was seeded into it and
 * HTTPClient has not changed it since.
 * @param cookie The HTTP cookie.
 * @param key The key of the cookie.
 * @return YES if the web view owns the cookie.
 */
+ (BOOL)webViewOwnsHTTPCookie:(NSHTTPCookie *)cookie key:(NSString *)key
{
  NSString *mirroredValue = [self mirroredValueForKey:key];
  if (mirroredValue != nil && [mirroredValue isEqualToString:[cookie value]]) {
    return YES;
  }

  NSString *seededValue = [self seededValueForKey:key];
  if (seededValue != nil && [seededValue isEqualToString:[cookie value]]) {
    return YES;
  }

  return NO;
}

@end

#endif
