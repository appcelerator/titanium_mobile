/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */

#import "WebFont.h"
#import "TiBase.h"
#import "TiUtils.h"

static NSNumber *SystemFontWeightForName(NSString *name)
{
  static NSDictionary<NSString *, NSNumber *> *weights;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    weights = [@{
      @"ultralight" : @(UIFontWeightUltraLight),
      @"thin" : @(UIFontWeightThin),
      @"light" : @(UIFontWeightLight),
      @"normal" : @(UIFontWeightRegular),
      @"regular" : @(UIFontWeightRegular),
      @"medium" : @(UIFontWeightMedium),
      @"semibold" : @(UIFontWeightSemibold),
      @"bold" : @(UIFontWeightBold),
      @"heavy" : @(UIFontWeightHeavy),
      @"black" : @(UIFontWeightBlack)
    } retain];
  });
  return weights[name.lowercaseString];
}

@implementation WebFont {
  UIFontWeight _additionalSystemWeight;
}

@synthesize family, size, isBoldWeight, isNormalWeight, isThinWeight, isLightWeight, isUltraLightWeight, isItalicStyle, isNormalStyle, isSemiboldWeight, textStyle;

- (void)dealloc
{
  RELEASE_TO_NIL(textStyle);
  RELEASE_TO_NIL(font);
  RELEASE_TO_NIL(family);
  [super dealloc];
}

- (CGFloat)size
{
  if (size < 4) {
    size = 17;
  }
  return size;
}

- (BOOL)isSizeNotSet
{
  return size < 4;
}

- (UIFont *)font
{
  // TODO: Refactor this function
  if (font == nil) {
    if (textStyle != nil && [textStyle isKindOfClass:[NSString class]] && family != nil) {
      UIFont *tempFont = [UIFont fontWithName:family size:self.size];
      if (tempFont) {
        UIFontMetrics *fontMetrics = [UIFontMetrics metricsForTextStyle:textStyle];
        font = [[fontMetrics scaledFontForFont:tempFont] retain];
      }
    } else if (textStyle != nil && [textStyle isKindOfClass:[NSString class]]) {
      font = [[UIFont preferredFontForTextStyle:textStyle] retain];
    } else {
      if (family != nil) {
        if ([[UIFont familyNames] containsObject:family]) {
          NSArray *fontNames = [[UIFont fontNamesForFamilyName:family] sortedArrayUsingSelector:@selector(compare:)];
          NSString *foundFontName = nil;
          if (isBoldWeight || isSemiboldWeight || isItalicStyle) {
            NSMutableArray *primaryMatches = [[NSMutableArray alloc] init];
            NSString *primaryStyle = nil;
            NSString *secondaryStyle = nil;
            BOOL hasSecondaryStyle = NO;
            if (isBoldWeight || isSemiboldWeight) {
              primaryStyle = (isBoldWeight) ? @"Bold" : @"emiBold" /*Matches both SemiBold and DemiBold*/;
              secondaryStyle = @"Italic";
              if (isItalicStyle) {
                hasSecondaryStyle = YES;
              }
            } else {
              primaryStyle = @"Italic";
              secondaryStyle = @"Bold";
            }
            for (NSString *name in fontNames) {
              if (isItalicStyle && !hasSecondaryStyle) {
                if (([name rangeOfString:primaryStyle].location != NSNotFound) || ([name rangeOfString:@"Oblique"].location != NSNotFound)
                    || ([name rangeOfString:@"It" options:NSBackwardsSearch].location == ([name length] - 2))) {
                  if (([name rangeOfString:secondaryStyle].location == NSNotFound) && ([name rangeOfString:@"Heavy"].location == NSNotFound)) {
                    foundFontName = name;
                  } else {
                    [primaryMatches addObject:name];
                  }
                }
              } else {
                if (([name rangeOfString:primaryStyle].location != NSNotFound) || ([name rangeOfString:@"Heavy"].location != NSNotFound)) {
                  BOOL matchesItalic = ([name rangeOfString:secondaryStyle].location != NSNotFound) || ([name rangeOfString:@"Oblique"].location != NSNotFound)
                      || ([name rangeOfString:@"It" options:NSBackwardsSearch].location == ([name length] - 2));
                  if (matchesItalic == hasSecondaryStyle) {
                    foundFontName = name;
                  } else {
                    [primaryMatches addObject:name];
                  }
                }
              }
              if (foundFontName != nil) {
                break;
              }
            }

            if (foundFontName == nil) {
              if ([primaryMatches count] > 0) {
                foundFontName = [primaryMatches objectAtIndex:0];
              } else if ([fontNames count] > 0) {
                foundFontName = [fontNames objectAtIndex:0];
              }
            }

            [primaryMatches removeAllObjects];
            RELEASE_TO_NIL(primaryMatches);

            if (foundFontName != nil) {
              font = [[UIFont fontWithName:foundFontName size:self.size] retain];
            }

          } else {

            for (NSString *name in fontNames) {
              if (([name rangeOfString:@"Bold"].location == NSNotFound) && ([name rangeOfString:@"Italic"].location == NSNotFound)
                  && ([name rangeOfString:@"Oblique"].location == NSNotFound) && ([name rangeOfString:@"Heavy"].location == NSNotFound)) {
                foundFontName = name;
              }
              if (foundFontName != nil) {
                break;
              }
            }
            if (foundFontName == nil && [fontNames count] > 0) {
              foundFontName = [fontNames objectAtIndex:0];
            }
            if (foundFontName != nil) {
              font = [[UIFont fontWithName:foundFontName size:self.size] retain];
            }
          }
        } else {
          // family points to a fully qualified font name (so we hope)
          font = [[UIFont fontWithName:family size:self.size] retain];
        }
      }
      if (font == nil) {
        // Use UIKit's system font when no named font resolved.
        if (_additionalSystemWeight != UIFontWeightRegular) {
          UIFont *systemFont = [UIFont systemFontOfSize:self.size weight:_additionalSystemWeight];
          if (self.isItalicStyle) {
            UIFontDescriptor *descriptor = systemFont.fontDescriptor;
            UIFontDescriptor *italicDescriptor = [descriptor fontDescriptorWithSymbolicTraits:descriptor.symbolicTraits | UIFontDescriptorTraitItalic];
            if (italicDescriptor != nil) {
              systemFont = [UIFont fontWithDescriptor:italicDescriptor size:self.size];
            }
          }
          font = [systemFont retain];
        } else if (self.isBoldWeight) {
          UIFont *theFont = [UIFont systemFontOfSize:self.size weight:UIFontWeightBold];
          if (self.isItalicStyle) {
            NSString *fontFamily = [theFont familyName];
            NSArray *fontNames = [UIFont fontNamesForFamilyName:fontFamily];
            NSString *foundFontName = nil;
            for (NSString *name in fontNames) {
              if ([name rangeOfString:@"Bold"].location != NSNotFound) {
                if (([name rangeOfString:@"Italic"].location != NSNotFound) || ([name rangeOfString:@"Oblique"].location != NSNotFound)) {
                  foundFontName = name;
                } else if ([name rangeOfString:@"It" options:NSBackwardsSearch].location == ([name length] - 2)) {
                  foundFontName = name;
                }
              }
              if (foundFontName != nil) {
                break;
              }
            }
            if (foundFontName != nil) {
              font = [[UIFont fontWithName:foundFontName size:self.size] retain];
            } else {
              font = [theFont retain];
            }
          } else {
            font = [theFont retain];
          }
        } else if (self.isItalicStyle) {
          font = [[UIFont italicSystemFontOfSize:self.size] retain];
        } else {
          if (self.isSemiboldWeight) {
            font = [[UIFont systemFontOfSize:self.size weight:UIFontWeightSemibold] retain];
          } else if (self.isThinWeight) {
            font = [[UIFont systemFontOfSize:self.size weight:UIFontWeightThin] retain];
          } else if (self.isLightWeight) {
            font = [[UIFont systemFontOfSize:self.size weight:UIFontWeightLight] retain];
          } else if (self.isUltraLightWeight) {
            font = [[UIFont systemFontOfSize:self.size weight:UIFontWeightUltraLight] retain];
          } else {
            font = [[UIFont systemFontOfSize:self.size] retain];
          }
        }
      }
    }
  }
  // WORST-CASE-SCENARIO
  if (font == nil) {
    font = [[UIFont systemFontOfSize:self.size] retain];
  }
  return font;
}

- (BOOL)updateWithDict:(NSDictionary *)fontDict inherits:(WebFont *)inheritedFont;
{
  BOOL didChange = NO;

  NSString *theStyle = [TiUtils stringValue:[fontDict objectForKey:@"textStyle"]];
  if (theStyle == nil && inheritedFont != NULL) {
    theStyle = inheritedFont.textStyle;
  }
  if (![theStyle isEqualToString:textStyle]) {
    textStyle = [theStyle retain];
    didChange = YES;
  }

  float multiplier = 1.0; // Default is px.

  id sizeObject = [fontDict objectForKey:@"fontSize"];
  if ([sizeObject isKindOfClass:[NSString class]]) {
    sizeObject = [sizeObject lowercaseString];
    if ([sizeObject hasSuffix:@"px"]) {
      sizeObject = [sizeObject substringToIndex:[sizeObject length] - 2];
    }
    // TODO: Mod multipler with different suffixes (in, cm, etc)
  }

  if ([sizeObject respondsToSelector:@selector(floatValue)]) {
    float fontSize = multiplier * [sizeObject floatValue];
    if (fontSize != self.size) {
      didChange = YES;
      self.size = fontSize;
    }
  } else if ((inheritedFont != NULL) && (sizeObject == nil)) {
    float fontSize = inheritedFont.size;
    if (self.size != fontSize) {
      didChange = YES;
      self.size = fontSize;
    }
  }

  id familyObject = [fontDict objectForKey:@"fontFamily"];
  if ([familyObject isKindOfClass:[NSString class]]) {
    // Expedient fix for compatibility with Android.  Apparently this is OK.
    if ([familyObject isEqual:@"monospace"] || [familyObject isEqual:@"monospaced"]) {
      self.family = @"Courier";
    } else {
      self.family = familyObject;
    }
    didChange = YES;
  } else if (inheritedFont != nil && inheritedFont.family != nil) {
    self.family = inheritedFont.family;
    didChange = YES;
  }

  NSString *fontWeightObject = [fontDict objectForKey:@"fontWeight"];
  if ([fontWeightObject isKindOfClass:[NSString class]]) {
    NSNumber *weightValue = SystemFontWeightForName(fontWeightObject);
    if (weightValue != nil) {
      UIFontWeight weight = weightValue.doubleValue;
      UIFontWeight additionalSystemWeight = (weight == UIFontWeightMedium || weight == UIFontWeightHeavy || weight == UIFontWeightBlack) ? weight : UIFontWeightRegular;
      didChange |= _additionalSystemWeight != additionalSystemWeight || self.isBoldWeight != (weight == UIFontWeightBold)
          || self.isNormalWeight != (weight == UIFontWeightRegular) || self.isSemiboldWeight != (weight == UIFontWeightSemibold)
          || self.isThinWeight != (weight == UIFontWeightThin) || self.isLightWeight != (weight == UIFontWeightLight)
          || self.isUltraLightWeight != (weight == UIFontWeightUltraLight);
      _additionalSystemWeight = additionalSystemWeight;
      self.isBoldWeight = weight == UIFontWeightBold;
      self.isNormalWeight = weight == UIFontWeightRegular;
      self.isSemiboldWeight = weight == UIFontWeightSemibold;
      self.isThinWeight = weight == UIFontWeightThin;
      self.isLightWeight = weight == UIFontWeightLight;
      self.isUltraLightWeight = weight == UIFontWeightUltraLight;
    }
  } else if ((inheritedFont != NULL) && (fontWeightObject == nil)) {
    didChange |= _additionalSystemWeight != inheritedFont->_additionalSystemWeight;
    _additionalSystemWeight = inheritedFont->_additionalSystemWeight;
    BOOL isBoldBool = inheritedFont.isBoldWeight;
    if (self.isBoldWeight != isBoldBool) {
      didChange = YES;
      self.isBoldWeight = isBoldBool;
    }
    BOOL isNormalBool = inheritedFont.isNormalWeight;
    if (self.isNormalWeight != isNormalBool) {
      didChange = YES;
      self.isNormalWeight = isNormalBool;
    }
    BOOL isSemiboldBool = inheritedFont.isSemiboldWeight;
    if (self.isSemiboldWeight != isSemiboldBool) {
      didChange = YES;
      self.isSemiboldWeight = isSemiboldBool;
    }
  }

  NSString *fontStyleObject = [fontDict objectForKey:@"fontStyle"];
  if ([fontStyleObject isKindOfClass:[NSString class]]) {
    fontStyleObject = [fontStyleObject lowercaseString];
    if ([fontStyleObject isEqualToString:@"italic"]) {
      didChange |= !(self.isItalicStyle) || (self.isNormalStyle);
      self.isItalicStyle = YES;
      self.isNormalStyle = NO;
    } else if ([fontStyleObject isEqualToString:@"normal"]) {
      didChange |= (self.isItalicStyle) || !(self.isNormalStyle);
      self.isItalicStyle = NO;
      self.isNormalStyle = YES;
    }
  } else if ((inheritedFont != NULL) && (fontStyleObject == nil)) {
    BOOL isItalic = inheritedFont.isItalicStyle;
    if (self.isItalicStyle != isItalic) {
      didChange = YES;
      self.isItalicStyle = isItalic;
    }
    BOOL isNormal = inheritedFont.isNormalStyle;
    if (self.isNormalStyle != isNormal) {
      didChange = YES;
      self.isNormalStyle = isNormal;
    }
  }

  return didChange;
}

+ (WebFont *)defaultBoldFont
{
  WebFont *result = [[self alloc] init];
  result.size = 17;
  result.isBoldWeight = YES;
  return [result autorelease];
}

+ (WebFont *)defaultItalicFont
{
  WebFont *result = [[self alloc] init];
  result.size = 17;
  result.isItalicStyle = YES;
  return [result autorelease];
}

+ (WebFont *)defaultFont
{
  WebFont *result = [[self alloc] init];
  result.size = 17;
  return [result autorelease];
}

+ (WebFont *)fontWithName:(NSString *)name
{
  WebFont *result = [[[self alloc] init] autorelease];
  result.family = [[name copy] autorelease];
  result.size = 17;
  return result;
}

@end
