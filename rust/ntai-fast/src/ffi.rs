use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;

use crate::{context, intent, redact, safety};

#[repr(C)]
pub struct NtaiBuf {
    pub ptr: *mut u8,
    pub len: usize,
}

impl NtaiBuf {
    fn empty() -> Self {
        Self {
            ptr: std::ptr::null_mut(),
            len: 0,
        }
    }

    fn from_string(s: String) -> Self {
        if s.is_empty() {
            return Self::empty();
        }
        let mut boxed = s.into_bytes().into_boxed_slice();
        let len = boxed.len();
        let ptr = boxed.as_mut_ptr();
        std::mem::forget(boxed);
        Self { ptr, len }
    }
}

unsafe fn slice_to_str<'a>(ptr: *const u8, len: usize) -> Option<&'a str> {
    if len == 0 {
        return Some("");
    }
    if ptr.is_null() {
        return None;
    }
    let bytes = unsafe { slice::from_raw_parts(ptr, len) };
    std::str::from_utf8(bytes).ok()
}

#[no_mangle]
pub extern "C" fn ntai_abi_version() -> u32 {
    1
}

#[no_mangle]
pub extern "C" fn ntai_free_buf(buf: NtaiBuf) {
    if buf.ptr.is_null() || buf.len == 0 {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
        let slice_ptr = std::ptr::slice_from_raw_parts_mut(buf.ptr, buf.len);
        drop(Box::from_raw(slice_ptr));
    }));
}

#[no_mangle]
/// # Safety
/// Caller must pass valid pointers matching the provided lengths.
pub unsafe extern "C" fn ntai_has_disallowed_chars(ptr: *const u8, len: usize) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(s) = (unsafe { slice_to_str(ptr, len) }) else {
            return -1;
        };
        i32::from(safety::has_disallowed_control_or_format(s))
    }))
    .unwrap_or(-1)
}

#[no_mangle]
/// # Safety
/// Caller must pass valid pointers matching the provided lengths.
pub unsafe extern "C" fn ntai_classify_named_command(
    name_ptr: *const u8,
    name_len: usize,
    tokens_ptr: *const u8,
    tokens_len: usize,
    piped: u8,
    depth: u32,
) -> NtaiBuf {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(name) = (unsafe { slice_to_str(name_ptr, name_len) }) else {
            return NtaiBuf::from_string("could not decode command name".to_string());
        };
        let Some(tok_str) = (unsafe { slice_to_str(tokens_ptr, tokens_len) }) else {
            return NtaiBuf::from_string("could not decode command tokens".to_string());
        };
        let tokens = safety::decode_encoded_tokens(tok_str);
        match safety::classify_named_command(name, &tokens, piped != 0, depth) {
            Some(reason) => NtaiBuf::from_string(reason),
            None => NtaiBuf::empty(),
        }
    }))
    .unwrap_or_else(|_| NtaiBuf::from_string("internal safety classifier panic".to_string()))
}

#[no_mangle]
/// # Safety
/// Caller must pass valid pointers matching the provided lengths.
pub unsafe extern "C" fn ntai_classify_command(cmd_ptr: *const u8, cmd_len: usize) -> NtaiBuf {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(cmd) = (unsafe { slice_to_str(cmd_ptr, cmd_len) }) else {
            return NtaiBuf::from_string("could not decode command string".to_string());
        };
        let reasons = safety::classify_command(cmd);
        NtaiBuf::from_string(reasons.join("\n"))
    }))
    .unwrap_or_else(|_| NtaiBuf::from_string("internal safety classifier panic".to_string()))
}

#[no_mangle]
/// # Safety
/// Caller must pass valid pointers matching the provided lengths.
pub unsafe extern "C" fn ntai_classify_command_batch(batch_ptr: *const u8, batch_len: usize) -> NtaiBuf {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(batch) = (unsafe { slice_to_str(batch_ptr, batch_len) }) else {
            return NtaiBuf::empty();
        };
        NtaiBuf::from_string(safety::classify_command_batch(batch))
    }))
    .unwrap_or_else(|_| NtaiBuf::empty())
}

#[no_mangle]
/// # Safety
/// Caller must pass valid pointers matching the provided lengths.
pub unsafe extern "C" fn ntai_redact_secrets(text_ptr: *const u8, text_len: usize) -> NtaiBuf {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(text) = (unsafe { slice_to_str(text_ptr, text_len) }) else {
            return NtaiBuf::empty();
        };
        NtaiBuf::from_string(redact::redact_secrets(text))
    }))
    .unwrap_or_else(|_| NtaiBuf::empty())
}

#[no_mangle]
/// # Safety
/// Caller must pass valid pointers matching the provided lengths.
pub unsafe extern "C" fn ntai_redact_batch(batch_ptr: *const u8, batch_len: usize) -> NtaiBuf {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(batch) = (unsafe { slice_to_str(batch_ptr, batch_len) }) else {
            return NtaiBuf::empty();
        };
        NtaiBuf::from_string(redact::redact_batch(batch))
    }))
    .unwrap_or_else(|_| NtaiBuf::empty())
}

#[no_mangle]
/// # Safety
/// Caller must pass valid pointers matching the provided lengths.
pub unsafe extern "C" fn ntai_clean_command(resp_ptr: *const u8, resp_len: usize) -> NtaiBuf {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(resp) = (unsafe { slice_to_str(resp_ptr, resp_len) }) else {
            return NtaiBuf::empty();
        };
        NtaiBuf::from_string(intent::clean_command(resp))
    }))
    .unwrap_or_else(|_| NtaiBuf::empty())
}

#[no_mangle]
/// # Safety
/// Caller must pass valid pointers matching the provided lengths.
pub unsafe extern "C" fn ntai_detect_intent(query_ptr: *const u8, query_len: usize) -> NtaiBuf {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(q) = (unsafe { slice_to_str(query_ptr, query_len) }) else {
            return NtaiBuf::empty();
        };
        let res = intent::detect_intent(q);
        NtaiBuf::from_string(intent::format_intent(&res))
    }))
    .unwrap_or_else(|_| NtaiBuf::empty())
}

#[no_mangle]
/// # Safety
/// Caller must pass valid pointers matching the provided lengths.
pub unsafe extern "C" fn ntai_score_history_batch(
    query_ptr: *const u8,
    query_len: usize,
    current_path_type_ptr: *const u8,
    current_path_type_len: usize,
    entries_ptr: *const u8,
    entries_len: usize,
    out_scores: *mut f64,
    out_capacity: usize,
) -> i64 {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(query) = (unsafe { slice_to_str(query_ptr, query_len) }) else {
            return -1;
        };
        let Some(path_type) =
            (unsafe { slice_to_str(current_path_type_ptr, current_path_type_len) })
        else {
            return -1;
        };
        let Some(entries) = (unsafe { slice_to_str(entries_ptr, entries_len) }) else {
            return -1;
        };
        let scores = context::score_history_batch_encoded(query, path_type, entries);
        if scores.is_empty() {
            return 0;
        }
        if out_scores.is_null() || out_capacity < scores.len() {
            return -1;
        }
        let dest = unsafe { slice::from_raw_parts_mut(out_scores, scores.len()) };
        dest.copy_from_slice(&scores);
        scores.len() as i64
    }))
    .unwrap_or(-1)
}


#[no_mangle]
/// # Safety
/// Caller must pass valid pointers matching the provided lengths.
pub unsafe extern "C" fn ntai_detect_intent_batch(
    batch_ptr: *const u8,
    batch_len: usize,
) -> NtaiBuf {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(batch) = (unsafe { slice_to_str(batch_ptr, batch_len) }) else {
            return NtaiBuf::empty();
        };
        NtaiBuf::from_string(intent::detect_intent_batch(batch))
    }))
    .unwrap_or_else(|_| NtaiBuf::empty())
}
