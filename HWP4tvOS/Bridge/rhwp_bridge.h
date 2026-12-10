/*
 * rhwp 네이티브 세션 ABI — C 선언.
 *
 * 상류 vendor/rhwp/bindings/Native (크레이트 rhwp-native-ffi) 가 내놓는 심볼 8개다.
 * 선언을 손으로 적지 말고 상류 session.rs 와 대조해 두었다(2026-12-09, v0.9.1).
 *
 * Xcode 16 은 브리징 헤더의 암시적 int 를 오류로 본다 → stdint.h·sys/types.h 를 포함한다.
 *
 * 규약 두 가지를 어기면 바로 깨진다.
 *  1. 돌려받은 char* 는 모두 rhwp_string_free 로 풀어야 한다.
 *  2. 세션은 **스레드에 묶인다**(상류 capabilities 의 "threadAffine":true).
 *     핸들을 만든 스레드에서만 쓸 수 있고, 다른 스레드에서 쓰면
 *     "unknown, closed, or wrong-thread handle" 로 거부된다.
 *     → Swift 쪽은 전용 스레드 하나(RhwpEngineThread)에서만 부른다.
 */
#ifndef RHWP_BRIDGE_H
#define RHWP_BRIDGE_H

#include <stdint.h>
#include <stddef.h>
#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

char *rhwp_session_open(const uint8_t *data, size_t len,
                        const uint8_t *password, size_t pw_len);
char *rhwp_session_request(uint64_t handle, const uint8_t *request, size_t request_len);
char *rhwp_session_close(uint64_t handle);
char *rhwp_session_capabilities(void);
char *rhwp_session_buffer_copy(uint64_t buffer, uint8_t *dst, size_t cap);
char *rhwp_session_buffer_release(uint64_t buffer);
char *rhwp_native_host_request(const uint8_t *req, size_t req_len,
                               const uint8_t *data, size_t data_len);
char *rhwp_string_free(char *s);

#ifdef __cplusplus
}
#endif

/* Swift 가 잡을 수 없는 ObjC 예외 막이(UIAlertAction handler 꺼내기). */
#ifdef __OBJC__
#import "HWPObjCSafe.h"
#endif

#endif /* RHWP_BRIDGE_H */
