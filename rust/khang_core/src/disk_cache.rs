use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

pub const MAX_DISK_CACHE_BYTES: u64 = 150 * 1024 * 1024;
const CACHE_SUBDIR: &str = "khang_m4a_cache";

fn cache_dir_from_root(cache_root: &Path) -> PathBuf {
    let dir = cache_root.join(CACHE_SUBDIR);
    let _ = std::fs::create_dir_all(&dir);
    dir
}

pub fn safe_filename(key: &str) -> String {
    key.chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '.' || c == '_' || c == '-' {
                c
            } else {
                '_'
            }
        })
        .collect()
}

fn ext_for_content_type(ct: &str) -> &'static str {
    if ct.contains("mpeg") || ct.contains("mp3") {
        "mp3"
    } else if ct.contains("ogg") || ct.contains("opus") {
        "ogg"
    } else if ct.contains("webm") {
        "webm"
    } else {
        "m4a"
    }
}

fn content_type_for_path(path: &Path) -> &'static str {
    match path.extension().and_then(|e| e.to_str()).unwrap_or("") {
        "mp3" => "audio/mpeg",
        "ogg" => "audio/ogg",
        "webm" => "audio/webm",
        _ => "audio/mp4",
    }
}

fn file_mtime_ms(meta: &std::fs::Metadata) -> u128 {
    meta.modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_millis())
        .unwrap_or(0)
}

pub fn get(cache_root: &Path, key: &str) -> Option<(PathBuf, String, u64)> {
    let dir = cache_dir_from_root(cache_root);
    let base = safe_filename(key);
    for ext in ["m4a", "mp3", "ogg", "webm"] {
        let p = dir.join(format!("{}.{}", base, ext));
        if let Ok(meta) = std::fs::metadata(&p) {
            if meta.is_file() && meta.len() >= 100_000 {
                // Touch file by writing nothing via set_modified when available (best-effort LRU)
                if let Ok(f) = std::fs::OpenOptions::new().write(true).open(&p) {
                    let _ = f.set_modified(SystemTime::now());
                }
                return Some((p.clone(), content_type_for_path(&p).to_string(), meta.len()));
            }
        }
    }
    None
}

pub fn put_returning_path_with_limit(
    cache_root: &Path,
    key: &str,
    bytes: &[u8],
    content_type: &str,
    max_bytes: u64,
) -> Option<PathBuf> {
    if bytes.is_empty() || key.is_empty() {
        return None;
    }
    let dir = cache_dir_from_root(cache_root);
    let base = safe_filename(key);
    let ext = ext_for_content_type(content_type);
    let final_path = dir.join(format!("{}.{}", base, ext));
    let tmp_path = dir.join(format!("{}.{}.tmp", base, std::process::id()));

    if std::fs::write(&tmp_path, bytes).is_ok() {
        if final_path.exists() {
            let _ = std::fs::remove_file(&final_path);
        }
        if std::fs::rename(&tmp_path, &final_path).is_err() {
            let _ = std::fs::remove_file(&tmp_path);
            return None;
        }
        evict_lru(&dir, max_bytes);
        return Some(final_path);
    }
    None
}

pub fn put_returning_path(
    cache_root: &Path,
    key: &str,
    bytes: &[u8],
    content_type: &str,
) -> Option<PathBuf> {
    put_returning_path_with_limit(cache_root, key, bytes, content_type, MAX_DISK_CACHE_BYTES)
}

#[allow(dead_code)]
pub fn put_with_limit(cache_root: &Path, key: &str, bytes: &[u8], content_type: &str, max_bytes: u64) {
    let _ = put_returning_path_with_limit(cache_root, key, bytes, content_type, max_bytes);
}

#[allow(dead_code)]
pub fn put(cache_root: &Path, key: &str, bytes: &[u8], content_type: &str) {
    let _ = put_returning_path(cache_root, key, bytes, content_type);
}

fn evict_lru(dir: &Path, max_bytes: u64) {
    let Ok(rd) = std::fs::read_dir(dir) else { return };
    let mut entries: Vec<(PathBuf, u64, u128)> = Vec::new();
    let mut total: u64 = 0;

    for e in rd.flatten() {
        let p = e.path();
        if p.extension().and_then(|x| x.to_str()) == Some("tmp") {
            let _ = std::fs::remove_file(&p);
            continue;
        }
        if let Ok(meta) = e.metadata() {
            if meta.is_file() {
                let len = meta.len();
                total = total.saturating_add(len);
                entries.push((p, len, file_mtime_ms(&meta)));
            }
        }
    }

    if total <= max_bytes {
        return;
    }
    entries.sort_by_key(|(_, _, ts)| *ts);
    for (p, len, _) in entries {
        if total <= max_bytes {
            break;
        }
        if std::fs::remove_file(&p).is_ok() {
            total = total.saturating_sub(len);
        }
    }
}

pub fn stats(cache_root: &Path) -> (u64, usize) {
    let dir = cache_dir_from_root(cache_root);
    let Ok(rd) = std::fs::read_dir(&dir) else {
        return (0, 0);
    };
    let mut total_bytes: u64 = 0;
    let mut count: usize = 0;
    for e in rd.flatten() {
        let p = e.path();
        if p.extension().and_then(|x| x.to_str()) == Some("tmp") {
            continue;
        }
        if let Ok(meta) = e.metadata() {
            if meta.is_file() {
                total_bytes = total_bytes.saturating_add(meta.len());
                count += 1;
            }
        }
    }
    (total_bytes, count)
}

pub fn clear(cache_root: &Path) {
    let dir = cache_dir_from_root(cache_root);
    if let Ok(rd) = std::fs::read_dir(&dir) {
        for e in rd.flatten() {
            let _ = std::fs::remove_file(e.path());
        }
    }
}

#[allow(dead_code)]
pub fn wait_briefly_for_touch() {
    std::thread::sleep(Duration::from_millis(25));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_disk_lru_eviction() {
        let tmp = std::env::temp_dir().join(format!("khang_disk_lru_test_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp);
        std::fs::create_dir_all(&tmp).unwrap();

        let payload_a = vec![1u8; 150_000];
        let payload_b = vec![2u8; 150_000];
        let payload_c = vec![3u8; 150_000];

        put_with_limit(&tmp, "yt-aaa", &payload_a, "audio/mp4", 350_000);
        std::thread::sleep(Duration::from_millis(40));
        put_with_limit(&tmp, "yt-bbb", &payload_b, "audio/mp4", 350_000);
        std::thread::sleep(Duration::from_millis(40));
        // Access aaa so bbb becomes the oldest
        assert!(get(&tmp, "yt-aaa").is_some());
        std::thread::sleep(Duration::from_millis(40));
        put_with_limit(&tmp, "yt-ccc", &payload_c, "audio/mp4", 350_000);

        let (bytes, count) = stats(&tmp);
        assert!(bytes <= 350_000, "expected <= 350_000 bytes, got {}", bytes);
        assert_eq!(count, 2, "expected 2 remaining files");
        assert!(get(&tmp, "yt-aaa").is_some(), "recently touched aaa must stay");
        assert!(get(&tmp, "yt-ccc").is_some(), "newest ccc must stay");
        assert!(get(&tmp, "yt-bbb").is_none(), "oldest bbb must be evicted");

        let _ = std::fs::remove_dir_all(&tmp);
    }
}
