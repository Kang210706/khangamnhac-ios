mod disk_cache;
mod lyrics;
mod m4a_muxer;
mod proxy;
mod soundcloud;
mod spotify;
mod state;
mod youtube;

use once_cell::sync::OnceCell;
use state::AppState;
use std::ffi::CStr;
use std::os::raw::c_char;
use std::path::PathBuf;
use std::sync::Arc;
use tokio::runtime::Runtime;

struct CoreHandle {
    runtime: Runtime,
    state: Arc<AppState>,
}

static CORE: OnceCell<CoreHandle> = OnceCell::new();

fn c_str_to_path(ptr: *const c_char, fallback_name: &str) -> PathBuf {
    if ptr.is_null() {
        return std::env::temp_dir().join(fallback_name);
    }
    let s = unsafe { CStr::from_ptr(ptr) }.to_string_lossy();
    let trimmed = s.trim();
    if trimmed.is_empty() {
        std::env::temp_dir().join(fallback_name)
    } else {
        PathBuf::from(trimmed)
    }
}

/// Starts the embedded pure-Rust Khang Core loopback server once.
/// Returns the bound `127.0.0.1` port (> 0 on success, 0 on failure).
#[no_mangle]
pub extern "C" fn khang_core_start(
    data_dir: *const c_char,
    cache_dir: *const c_char,
) -> u16 {
    if let Some(existing) = CORE.get() {
        return existing.state.proxy_port();
    }

    let data_path = c_str_to_path(data_dir, "khang_core_data");
    let cache_path = c_str_to_path(cache_dir, "khang_core_cache");

    let rt = match tokio::runtime::Builder::new_multi_thread()
        .worker_threads(3)
        .thread_name("khang-core")
        .enable_all()
        .build()
    {
        Ok(r) => r,
        Err(_) => return 0,
    };

    let app_state = Arc::new(AppState::new(data_path, cache_path));
    let port = rt.block_on(proxy::start_proxy_server(app_state.clone()));

    let warm_state = app_state.clone();
    rt.spawn(async move {
        let _ = tokio::join!(
            youtube::ensure_yt_session(&warm_state, false),
            soundcloud::get_client_id(&warm_state, false),
        );
    });

    let _ = CORE.set(CoreHandle {
        runtime: rt,
        state: app_state,
    });

    CORE.get().map(|h| h.state.proxy_port()).unwrap_or(port)
}

#[no_mangle]
pub extern "C" fn khang_core_port() -> u16 {
    CORE.get().map(|h| h.state.proxy_port()).unwrap_or(0)
}

/// Copies the NUL-terminated 256-bit session token into `buf`.
/// Returns token byte length (excluding NUL), or 0 if not started or buffer too small.
#[no_mangle]
pub extern "C" fn khang_core_token(buf: *mut c_char, buf_len: usize) -> usize {
    let Some(handle) = CORE.get() else {
        return 0;
    };
    let tok = handle.state.auth_token.as_bytes();
    if buf.is_null() || buf_len <= tok.len() {
        return 0;
    }
    unsafe {
        std::ptr::copy_nonoverlapping(tok.as_ptr(), buf as *mut u8, tok.len());
        *buf.add(tok.len()) = 0;
    }
    tok.len()
}

/// Clears runtime/disk caches cleanly on demand (safe to invoke from shutdown hooks).
#[no_mangle]
pub extern "C" fn khang_core_stop() {
    if let Some(handle) = CORE.get() {
        let st = handle.state.clone();
        let _ = handle.runtime.block_on(async move {
            st.stream_cache.write().await.clear();
            st.assembled_audio_cache.write().await.clear();
        });
    }
}
