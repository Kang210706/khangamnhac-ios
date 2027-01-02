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

fn ensure_listener_alive(rt: &Runtime, state: &Arc<AppState>) -> u16 {
    let cur_port = state.proxy_port();
    if cur_port > 0 {
        let addr = std::net::SocketAddr::from(([127, 0, 0, 1], cur_port));
        if std::net::TcpStream::connect_timeout(&addr, std::time::Duration::from_millis(80)).is_ok()
        {
            return cur_port;
        }
    }
    rt.block_on(proxy::start_proxy_server(state.clone()))
}

/// Probes the local loopback proxy socket and rebinds on a fresh port if iOS background
/// suspension reclaimed the listening socket. Returns active port (> 0), or 0 if not started.
#[no_mangle]
pub extern "C" fn khang_core_ensure_alive() -> u16 {
    let Some(handle) = CORE.get() else {
        return 0;
    };
    ensure_listener_alive(&handle.runtime, &handle.state)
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_ensure_listener_alive_rebinds_dead_port() {
        let tmp = std::env::temp_dir().join(format!("khang_alive_test_{}", std::process::id()));
        let rt = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .build()
            .unwrap();
        let state = Arc::new(AppState::new(tmp.join("data"), tmp.join("cache")));
        // Simulate dead port (nothing listening on ephemeral port we pick via bind+drop).
        let dead_port = {
            let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
            l.local_addr().unwrap().port()
        };
        state.proxy_port.store(dead_port, std::sync::atomic::Ordering::Relaxed);

        let rebound = ensure_listener_alive(&rt, &state);
        assert!(rebound > 0);
        // Same call while alive keeps the same port.
        let again = ensure_listener_alive(&rt, &state);
        assert_eq!(again, rebound);

        let addr = std::net::SocketAddr::from(([127, 0, 0, 1], rebound));
        assert!(std::net::TcpStream::connect_timeout(&addr, std::time::Duration::from_millis(200)).is_ok());
        let _ = std::fs::remove_dir_all(&tmp);
    }
}
