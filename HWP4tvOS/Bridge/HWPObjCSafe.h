/*
 * Swift 에서 잡을 수 없는 Objective-C 예외를 막는 작은 창구.
 *
 * UIAlertAction 의 handler 는 공개 API 로 꺼낼 수 없다. 키-값 조회(KVC)로 꺼내는데,
 * 키가 없으면 NSUndefinedKeyException 이 나고 Swift 는 그것을 잡지 못해 앱이 죽는다.
 * 그래서 @try 로 감싼 이 함수만 Swift 에서 부른다(출처: sojubada/TV-safari
 * BrowserMouseModalNavigator.m — 실기기 1.4.2 에서 확인된 방식).
 */
#ifndef HWP_OBJC_SAFE_H
#define HWP_OBJC_SAFE_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 키가 없거나 예외가 나면 nil.
id _Nullable HWPSafeValueForKey(id object, NSString *key);

NS_ASSUME_NONNULL_END

#endif
