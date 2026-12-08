//! 애플TV 용 staticlib 껍데기.
//!
//! 로직이 없다. 하는 일은 하나뿐이다 — 상류 `rhwp-native-ffi` 의 C ABI 심볼 8개가
//! staticlib 에서 **걷어내지지 않도록 붙잡아** 둔다.
//!
//! 왜 필요한가: `#[no_mangle] pub extern "C"` 함수가 의존 크레이트(rlib)에만 있고
//! 우리 크레이트에서 아무도 참조하지 않으면, 링커가 그 오브젝트를 아예 꺼내지 않아
//! `nm` 에 심볼이 없는 경우가 있다. 아래 `extern` 선언을 참조하는 함수 하나를 두면
//! 그 오브젝트가 반드시 링크된다.
//!
//! CI 가 `nm` 으로 `rhwp_session_open` 존재를 검사하므로, 이 장치가 모자라면 빌드가
//! 빨갛게 터진다. 조용히 넘어가지 않는다.
//!
//! 4단계부터는 여기에 확장 요청 디스패치가 붙는다(설계 4.3.1). 2·3단계에는 이것뿐이다.

use core::ffi::{c_char, c_void};

extern "C" {
    fn rhwp_session_open(
        data: *const u8,
        len: usize,
        password: *const u8,
        pw_len: usize,
    ) -> *mut c_char;
    fn rhwp_session_request(handle: u64, request: *const u8, request_len: usize) -> *mut c_char;
    fn rhwp_session_close(handle: u64) -> *mut c_char;
    fn rhwp_session_capabilities() -> *mut c_char;
    fn rhwp_session_buffer_copy(buffer: u64, dst: *mut u8, cap: usize) -> *mut c_char;
    fn rhwp_session_buffer_release(buffer: u64) -> *mut c_char;
    fn rhwp_native_host_request(
        req: *const u8,
        req_len: usize,
        data: *const u8,
        data_len: usize,
    ) -> *mut c_char;
    fn rhwp_string_free(s: *mut c_char) -> *mut c_char;
}

/// 링커가 상류 C ABI 오브젝트를 꺼내도록 붙잡는 닻. **부르지 않는다.**
///
/// Swift 쪽에서는 쓰지 않는다. 심볼이 남아 있는지는 CI 의 `nm` 검사가 본다.
#[no_mangle]
pub extern "C" fn hwp4tvos_shim_link_anchor(which: u32) -> *const c_void {
    match which {
        0 => rhwp_session_open as *const c_void,
        1 => rhwp_session_request as *const c_void,
        2 => rhwp_session_close as *const c_void,
        3 => rhwp_session_capabilities as *const c_void,
        4 => rhwp_session_buffer_copy as *const c_void,
        5 => rhwp_session_buffer_release as *const c_void,
        6 => rhwp_native_host_request as *const c_void,
        7 => rhwp_string_free as *const c_void,
        _ => core::ptr::null(),
    }
}
