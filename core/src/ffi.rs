//! Граница с Swift и JavaScript: обычный C ABI, без генераторов кода.
//!
//! Ответ — буфер: четыре байта длины (little-endian), затем JSON в UTF-8.
//! Его освобождает вызывающий через `shtil_dealloc(ptr, длина + 4)`.

use crate::Browser;

fn give(bytes: Vec<u8>) -> *mut u8 {
    Box::into_raw(bytes.into_boxed_slice()).cast()
}

#[unsafe(no_mangle)]
pub extern "C" fn shtil_alloc(len: usize) -> *mut u8 {
    give(vec![0; len])
}

/// # Safety
/// `ptr` получен из `shtil_alloc(len)` или из ответа `shtil_call` и ещё не освобождён.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn shtil_dealloc(ptr: *mut u8, len: usize) {
    if !ptr.is_null() {
        drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(ptr, len)) });
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn shtil_new() -> *mut Browser {
    Box::into_raw(Box::new(Browser::new()))
}

/// # Safety
/// `browser` получен из `shtil_new` и ещё не освобождён.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn shtil_free(browser: *mut Browser) {
    if !browser.is_null() {
        drop(unsafe { Box::from_raw(browser) });
    }
}

/// # Safety
/// `browser` получен из `shtil_new`, `ptr` указывает на `len` байт. Вызывать из одного потока.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn shtil_call(browser: *mut Browser, ptr: *const u8, len: usize) -> *mut u8 {
    let request = unsafe { std::slice::from_raw_parts(ptr, len) };
    reply(&unsafe { &mut *browser }.call(request))
}

/// Превращает списки фильтров (текст в UTF-8) в JSON для WebKit. Состояния не трогает.
/// Ответ — не один JSON, а строки: сводка, затем по списку правил на строку.
///
/// # Safety
/// `ptr` указывает на `len` байт. Можно вызывать из любого потока.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn shtil_compile(ptr: *const u8, len: usize, limit: usize) -> *mut u8 {
    let text = String::from_utf8_lossy(unsafe { std::slice::from_raw_parts(ptr, len) });
    reply(&crate::blocker::compile(&text, limit))
}

fn reply(text: &str) -> *mut u8 {
    let mut out = Vec::with_capacity(text.len() + 4);
    out.extend_from_slice(&(text.len() as u32).to_le_bytes());
    out.extend_from_slice(text.as_bytes());
    give(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trip() {
        let request = r#"{"now":1,"do":"view"}"#.as_bytes();
        unsafe {
            let browser = shtil_new();
            let input = shtil_alloc(request.len());
            input.copy_from_nonoverlapping(request.as_ptr(), request.len());
            let reply = shtil_call(browser, input, request.len());
            shtil_dealloc(input, request.len());
            let len = u32::from_le_bytes(*reply.cast::<[u8; 4]>()) as usize;
            let json = std::slice::from_raw_parts(reply.add(4), len);
            let value: serde_json::Value = serde_json::from_slice(json).unwrap();
            assert_eq!(value["ok"], true);
            shtil_dealloc(reply, len + 4);
            shtil_free(browser);
        }
    }
}
