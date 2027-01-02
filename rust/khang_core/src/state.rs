use crate::disk_cache;
use bytes::Bytes;
use reqwest::Client;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU16, Ordering};
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tokio::sync::RwLock;

pub const DEFAULT_CHROME_UA: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";
pub const VISIONOS_UA: &str = "com.google.ios.youtube/1.02 (RealityDevice17,1; U; CPU OS 26_5 like Mac OS X)";
pub const CACHE_TTL_MS: i64 = 4 * 60 * 60 * 1000;
pub const VIDEO_ID_CACHE_TTL_MS: i64 = 14 * 24 * 60 * 60 * 1000;
pub const MAX_ASSEMBLED_AUDIO_CACHE: usize = 10;
pub const MAX_ASSEMBLED_AUDIO_BYTES: usize = 48 * 1024 * 1024;

pub fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

pub fn generate_session_token() -> String {
    let mut bytes = [0u8; 32];
    if getrandom::getrandom(&mut bytes).is_err() {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(1);
        for (i, b) in bytes.iter_mut().enumerate() {
            *b = ((nanos >> ((i % 16) * 8)) as u8) ^ (i as u8).wrapping_mul(37);
        }
    }
    let mut hex = String::with_capacity(64);
    for b in bytes {
        hex.push_str(&format!("{:02x}", b));
    }
    hex
}

pub fn build_http_client() -> Client {
    Client::builder()
        .connect_timeout(Duration::from_secs(8))
        .pool_idle_timeout(Duration::from_secs(90))
        .pool_max_idle_per_host(16)
        .tcp_keepalive(Duration::from_secs(30))
        .redirect(reqwest::redirect::Policy::limited(8))
        .user_agent(DEFAULT_CHROME_UA)
        .build()
        .unwrap_or_else(|_| Client::new())
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct TrackInput {
    pub id: String,
    pub title: String,
    pub artist: String,
    #[serde(default)]
    pub album: Option<String>,
    #[serde(default)]
    pub duration: Option<f64>,
    #[serde(default)]
    pub genre: Option<String>,
    #[serde(default)]
    pub source: Option<String>,
    #[serde(default)]
    pub permalink_url: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StreamMetadata {
    pub stream_url: String,
    pub upstream_url: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub m3u8_url: Option<String>,
    pub headers: HashMap<String, String>,
    pub mime_type: String,
    pub expires_at: i64,
    #[serde(default)]
    pub source: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub local_file_path: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RelatedTrack {
    pub id: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub artwork_url: String,
    pub duration: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub genre: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub plays: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub source: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub permalink_url: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub is_official: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub is_art_track: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub channel_name: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TrackDetailsResult {
    pub artist_name: String,
    pub artist_banner: String,
    pub subscriber_count: String,
    pub publish_date: String,
    pub view_count: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub like_count: Option<u64>,
    pub description: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ResolvedStream {
    pub track: TrackInput,
    pub url: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub m3u8_url: Option<String>,
    pub headers: HashMap<String, String>,
    pub mime_type: String,
    pub expires_at: i64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub content_length: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub video_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub itag: Option<u32>,
    #[serde(default)]
    pub is_art_track: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub hls_segments: Option<Vec<String>>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VideoIdCacheEntry {
    pub video_id: String,
    pub is_art_track: bool,
    pub updated_at: i64,
}

#[derive(Debug, Clone)]
pub struct YtSession {
    pub visitor_data: String,
    pub yt_api_key: String,
    pub ytm_api_key: String,
    pub ytm_client_version: String,
    pub signature_timestamp: u64,
    pub fetched_at_ms: i64,
}

#[derive(Debug, Clone)]
pub struct AssembledAudio {
    pub data: Bytes,
    pub content_type: String,
    pub expires_at: i64,
    pub last_used: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PodcastPlaylist {
    pub id: String,
    pub name: String,
    pub description: String,
    pub owner: String,
    pub artwork_url: String,
    #[serde(rename = "type")]
    pub kind: String,
    pub category: String,
    pub tracks: Vec<RelatedTrack>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HomeChartsResult {
    pub vn_tracks: Vec<RelatedTrack>,
    pub us_tracks: Vec<RelatedTrack>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CacheStats {
    pub ram_bytes: u64,
    pub ram_tracks: usize,
    pub disk_bytes: u64,
    pub disk_tracks: usize,
}

pub struct AppState {
    pub data_dir: PathBuf,
    pub cache_dir: PathBuf,
    pub auth_token: String,
    pub http: RwLock<Client>,
    pub proxy_port: AtomicU16,
    pub backup_stream_enabled: AtomicBool,
    pub stream_cache: RwLock<HashMap<String, ResolvedStream>>,
    pub assembled_audio_cache: RwLock<HashMap<String, AssembledAudio>>,
    pub in_flight_streams: RwLock<HashMap<String, std::sync::Arc<tokio::sync::Notify>>>,
    pub video_id_cache: RwLock<HashMap<String, VideoIdCacheEntry>>,
    pub track_meta_map: RwLock<HashMap<String, TrackInput>>,
    pub track_details_cache: RwLock<HashMap<String, TrackDetailsResult>>,
    pub lyrics_cache: RwLock<HashMap<String, Vec<crate::lyrics::LrcRecord>>>,
    pub home_charts_cache: RwLock<Option<(i64, HomeChartsResult)>>,
    pub podcast_cache: RwLock<Option<(i64, Vec<PodcastPlaylist>)>>,
    pub sc_client_id: RwLock<Option<(String, i64)>>,
    pub yt_session: RwLock<Option<YtSession>>,
}

impl AppState {
    pub fn new(data_dir: PathBuf, cache_dir: PathBuf) -> Self {
        let _ = std::fs::create_dir_all(&data_dir);
        let _ = std::fs::create_dir_all(&cache_dir);
        let video_id_cache = load_video_id_cache(&data_dir);
        let auth_token = generate_session_token();
        Self {
            data_dir,
            cache_dir,
            auth_token,
            http: RwLock::new(build_http_client()),
            proxy_port: AtomicU16::new(0),
            backup_stream_enabled: AtomicBool::new(true),
            stream_cache: RwLock::new(HashMap::new()),
            assembled_audio_cache: RwLock::new(HashMap::new()),
            in_flight_streams: RwLock::new(HashMap::new()),
            video_id_cache: RwLock::new(video_id_cache),
            track_meta_map: RwLock::new(HashMap::new()),
            track_details_cache: RwLock::new(HashMap::new()),
            lyrics_cache: RwLock::new(HashMap::new()),
            home_charts_cache: RwLock::new(None),
            podcast_cache: RwLock::new(None),
            sc_client_id: RwLock::new(None),
            yt_session: RwLock::new(None),
        }
    }

    pub async fn client(&self) -> Client {
        self.http.read().await.clone()
    }

    pub fn backup_enabled(&self) -> bool {
        self.backup_stream_enabled.load(Ordering::Relaxed)
    }

    pub fn set_backup_enabled(&self, enabled: bool) {
        self.backup_stream_enabled.store(enabled, Ordering::Relaxed);
    }

    pub fn proxy_port(&self) -> u16 {
        self.proxy_port.load(Ordering::Relaxed)
    }

    pub fn stream_url_for(&self, track_id: &str) -> String {
        let port = self.proxy_port();
        let encoded = urlencoding::encode(track_id);
        format!(
            "http://127.0.0.1:{}/stream/{}.m4a?tok={}",
            port, encoded, self.auth_token
        )
    }

    pub fn verify_token(&self, candidate: &str) -> bool {
        let a = self.auth_token.as_bytes();
        let b = candidate.as_bytes();
        if a.len() != b.len() {
            return false;
        }
        let mut diff: u8 = 0;
        for (x, y) in a.iter().zip(b.iter()) {
            diff |= x ^ y;
        }
        diff == 0
    }

    pub async fn cache_stats(&self) -> CacheStats {
        let (ram_bytes, ram_tracks) = {
            let map = self.assembled_audio_cache.read().await;
            let bytes: u64 = map.values().map(|v| v.data.len() as u64).sum();
            (bytes, map.len())
        };
        let cache_dir = self.cache_dir.clone();
        let (disk_bytes, disk_tracks) =
            tokio::task::spawn_blocking(move || disk_cache::stats(&cache_dir))
                .await
                .unwrap_or((0, 0));
        CacheStats {
            ram_bytes,
            ram_tracks,
            disk_bytes,
            disk_tracks,
        }
    }

    pub async fn clear_caches(&self) {
        self.stream_cache.write().await.clear();
        self.assembled_audio_cache.write().await.clear();
        self.lyrics_cache.write().await.clear();
        self.video_id_cache.write().await.clear();
        let vid_path = self.data_dir.join("video-id-cache.json");
        let cache_dir = self.cache_dir.clone();
        let _ = tokio::task::spawn_blocking(move || {
            let _ = std::fs::remove_file(vid_path);
            disk_cache::clear(&cache_dir);
        })
        .await;
    }

    pub async fn invalidate_track(&self, track_id: &str) {
        self.stream_cache.write().await.remove(track_id);
        self.assembled_audio_cache.write().await.remove(track_id);
        let dir = self.cache_dir.clone();
        let key = track_id.to_string();
        let _ = tokio::task::spawn_blocking(move || {
            let base = disk_cache::safe_filename(&key);
            let sub = dir.join("khang_m4a_cache");
            for ext in ["m4a", "mp3", "ogg", "webm"] {
                let _ = std::fs::remove_file(sub.join(format!("{}.{}", base, ext)));
            }
        })
        .await;
    }

    pub async fn set_assembled_audio(
        &self,
        key: String,
        data: Bytes,
        content_type: String,
        expires_at: i64,
    ) -> Option<String> {
        let data_for_disk = data.clone();
        let key_for_disk = key.clone();
        let ct_for_disk = content_type.clone();
        let cache_dir = self.cache_dir.clone();

        {
            let mut cache = self.assembled_audio_cache.write().await;
            cache.insert(
                key,
                AssembledAudio {
                    data,
                    content_type,
                    expires_at,
                    last_used: now_ms(),
                },
            );
            loop {
                let total_bytes: usize = cache.values().map(|v| v.data.len()).sum();
                if cache.len() <= MAX_ASSEMBLED_AUDIO_CACHE
                    && total_bytes <= MAX_ASSEMBLED_AUDIO_BYTES
                {
                    break;
                }
                if cache.len() <= 1 {
                    break;
                }
                if let Some(oldest_key) = cache
                    .iter()
                    .min_by_key(|(_, v)| v.last_used)
                    .map(|(k, _)| k.clone())
                {
                    cache.remove(&oldest_key);
                } else {
                    break;
                }
            }
        }

        tokio::task::spawn_blocking(move || {
            disk_cache::put_returning_path(&cache_dir, &key_for_disk, &data_for_disk, &ct_for_disk)
                .map(|p| p.to_string_lossy().into_owned())
        })
        .await
        .ok()
        .flatten()
    }

    pub async fn get_assembled_audio(&self, key: &str) -> Option<(Bytes, String)> {
        let mut cache = self.assembled_audio_cache.write().await;
        if let Some(entry) = cache.get_mut(key) {
            if entry.expires_at > now_ms() {
                entry.last_used = now_ms();
                return Some((entry.data.clone(), entry.content_type.clone()));
            } else {
                cache.remove(key);
            }
        }
        None
    }

    pub async fn set_assembled_sc(
        &self,
        track_id: String,
        data: Bytes,
        content_type: String,
        expires_at: i64,
    ) {
        self.set_assembled_audio(track_id, data, content_type, expires_at)
            .await;
    }

    pub async fn save_video_id_cache(&self) {
        let map = self.video_id_cache.read().await.clone();
        let path = self.data_dir.join("video-id-cache.json");
        tokio::task::spawn_blocking(move || {
            if let Ok(json) = serde_json::to_string(&map) {
                let _ = std::fs::write(path, json);
            }
        });
    }
}

fn load_video_id_cache(data_dir: &PathBuf) -> HashMap<String, VideoIdCacheEntry> {
    let path = data_dir.join("video-id-cache.json");
    let Ok(raw) = std::fs::read_to_string(path) else {
        return HashMap::new();
    };
    let parsed: HashMap<String, serde_json::Value> =
        serde_json::from_str(&raw).unwrap_or_default();
    let now = now_ms();
    let mut out = HashMap::new();
    for (k, v) in parsed {
        let vid = v.get("videoId").and_then(|x| x.as_str()).unwrap_or("");
        let upd = v.get("updatedAt").and_then(|x| x.as_i64()).unwrap_or(0);
        let is_art = v
            .get("isArtTrack")
            .and_then(|x| x.as_bool())
            .unwrap_or(false);
        if !vid.is_empty() && now - upd < VIDEO_ID_CACHE_TTL_MS {
            out.insert(
                k,
                VideoIdCacheEntry {
                    video_id: vid.to_string(),
                    is_art_track: is_art,
                    updated_at: upd,
                },
            );
        }
    }
    out
}

pub fn parse_expire_from_url(raw_url: &str) -> i64 {
    if let Ok(parsed) = url::Url::parse(raw_url) {
        for (k, v) in parsed.query_pairs() {
            if k == "expire" {
                if let Ok(sec) = v.parse::<i64>() {
                    if sec > 0 {
                        return sec * 1000 - 60_000;
                    }
                }
            }
        }
    }
    now_ms() + CACHE_TTL_MS
}

pub fn parse_clen_from_url(raw_url: &str) -> Option<u64> {
    let parsed = url::Url::parse(raw_url).ok()?;
    for (k, v) in parsed.query_pairs() {
        if k == "clen" {
            if let Ok(len) = v.parse::<u64>() {
                if len > 0 {
                    return Some(len);
                }
            }
        }
    }
    None
}
