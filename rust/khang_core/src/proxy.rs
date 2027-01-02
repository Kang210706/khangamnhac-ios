use crate::disk_cache;
use crate::state::{now_ms, AppState, CacheStats, RelatedTrack, ResolvedStream, TrackInput, DEFAULT_CHROME_UA};
use crate::{lyrics, soundcloud, spotify, youtube};
use axum::body::Body;
use axum::extract::{Path as AxumPath, Query, State};
use axum::http::{header, HeaderMap, Method, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::{any, get, post};
use axum::{Json, Router};
use bytes::Bytes;
use futures_util::stream;
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::collections::HashMap;
use std::net::SocketAddr;
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::io::{AsyncReadExt, AsyncSeekExt};

const CHUNK_WINDOW: u64 = 1024 * 1024; // 1MB bounded anti-throttle window

/// Pure-Rust ISO BMFF segment-index stripper (`styp`, `sidx`, `prft`, `emsg`).
pub fn strip_fmp4_segment_index_boxes(buf: &[u8]) -> Vec<u8> {
    let mut offset = 0usize;
    let mut stripped_any = false;
    let mut keep: Vec<u8> = Vec::with_capacity(buf.len());

    while offset + 8 <= buf.len() {
        let size = u32::from_be_bytes([
            buf[offset],
            buf[offset + 1],
            buf[offset + 2],
            buf[offset + 3],
        ]) as usize;
        if size < 8 || offset + size > buf.len() {
            keep.extend_from_slice(&buf[offset..]);
            break;
        }
        let box_type = &buf[offset + 4..offset + 8];
        if matches!(box_type, b"styp" | b"sidx" | b"prft" | b"emsg") {
            stripped_any = true;
        } else {
            keep.extend_from_slice(&buf[offset..offset + size]);
        }
        offset += size;
    }

    if stripped_any {
        keep
    } else {
        buf.to_vec()
    }
}

fn check_api_token(state: &AppState, headers: &HeaderMap) -> bool {
    let Some(tok) = headers.get("x-khang-token").and_then(|v| v.to_str().ok()) else {
        return false;
    };
    state.verify_token(tok)
}

fn unauthorized() -> Response {
    (StatusCode::UNAUTHORIZED, Json(json!({ "error": "unauthorized" }))).into_response()
}

fn parse_byte_range(headers: &HeaderMap) -> (u64, Option<u64>) {
    let Some(raw) = headers.get(header::RANGE).and_then(|v| v.to_str().ok()) else {
        return (0, None);
    };
    let lower = raw.trim().to_ascii_lowercase();
    let Some(spec) = lower.strip_prefix("bytes=") else {
        return (0, None);
    };
    let first = spec.split(',').next().unwrap_or("").trim();
    let Some((start_s, end_s)) = first.split_once('-') else {
        return (0, None);
    };
    let start = start_s.parse::<u64>().unwrap_or(0);
    let end = if end_s.is_empty() {
        None
    } else {
        end_s.parse::<u64>().ok()
    };
    (start, end)
}

fn cors_headers(content_type: &str) -> HeaderMap {
    let mut h = HeaderMap::new();
    h.insert(header::CONTENT_TYPE, content_type.parse().unwrap());
    h.insert(header::ACCEPT_RANGES, "bytes".parse().unwrap());
    h.insert(header::ACCESS_CONTROL_ALLOW_ORIGIN, "http://127.0.0.1".parse().unwrap());
    h.insert(
        header::ACCESS_CONTROL_EXPOSE_HEADERS,
        "Content-Range, Content-Length, Accept-Ranges, Content-Type"
            .parse()
            .unwrap(),
    );
    h
}

fn serve_bytes_with_range(
    data: Bytes,
    content_type: &str,
    req_headers: &HeaderMap,
    is_head: bool,
) -> Response {
    let total = data.len() as u64;
    if total == 0 {
        return (StatusCode::BAD_GATEWAY, "Empty audio buffer").into_response();
    }
    let has_range = req_headers.contains_key(header::RANGE);
    let (start, req_end) = parse_byte_range(req_headers);
    if start >= total {
        let mut h = cors_headers(content_type);
        h.insert(
            header::CONTENT_RANGE,
            format!("bytes */{}", total).parse().unwrap(),
        );
        return (StatusCode::RANGE_NOT_SATISFIABLE, h).into_response();
    }
    let end = req_end.unwrap_or(total - 1).min(total - 1);
    let slice = data.slice(start as usize..(end as usize + 1));
    let mut h = cors_headers(content_type);
    h.insert(header::CONTENT_LENGTH, slice.len().to_string().parse().unwrap());
    let status = if has_range {
        h.insert(
            header::CONTENT_RANGE,
            format!("bytes {}-{}/{}", start, end, total).parse().unwrap(),
        );
        StatusCode::PARTIAL_CONTENT
    } else {
        StatusCode::OK
    };
    let body = if is_head { Body::empty() } else { Body::from(slice) };
    (status, h, body).into_response()
}

async fn serve_file_with_range(
    file_path: std::path::PathBuf,
    content_type: &str,
    total: u64,
    req_headers: &HeaderMap,
    is_head: bool,
) -> Response {
    let has_range = req_headers.contains_key(header::RANGE);
    let (start, req_end) = parse_byte_range(req_headers);
    if start >= total {
        let mut h = cors_headers(content_type);
        h.insert(
            header::CONTENT_RANGE,
            format!("bytes */{}", total).parse().unwrap(),
        );
        return (StatusCode::RANGE_NOT_SATISFIABLE, h).into_response();
    }
    let end = req_end.unwrap_or(total - 1).min(total - 1);
    let chunk_len = end - start + 1;
    let mut h = cors_headers(content_type);
    h.insert(header::CONTENT_LENGTH, chunk_len.to_string().parse().unwrap());
    let status = if has_range {
        h.insert(
            header::CONTENT_RANGE,
            format!("bytes {}-{}/{}", start, end, total).parse().unwrap(),
        );
        StatusCode::PARTIAL_CONTENT
    } else {
        StatusCode::OK
    };
    if is_head {
        return (status, h, Body::empty()).into_response();
    }
    let Ok(mut file) = tokio::fs::File::open(&file_path).await else {
        return (StatusCode::INTERNAL_SERVER_ERROR, "Failed to open cached file").into_response();
    };
    if file.seek(std::io::SeekFrom::Start(start)).await.is_err() {
        return (StatusCode::INTERNAL_SERVER_ERROR, "Seek failed").into_response();
    }
    let limited = file.take(chunk_len);
    let body_stream = stream::unfold(limited, |mut reader| async move {
        let mut buf = vec![0u8; 64 * 1024];
        match reader.read(&mut buf).await {
            Ok(0) => None,
            Ok(n) => {
                buf.truncate(n);
                Some((Ok::<_, std::io::Error>(Bytes::from(buf)), reader))
            }
            Err(e) => Some((Err(e), reader)),
        }
    });
    (status, h, Body::from_stream(body_stream)).into_response()
}

async fn assemble_sc_hls(state: &Arc<AppState>, stream: &ResolvedStream) -> Option<(Bytes, String)> {
    let segs = stream.hls_segments.as_ref()?;
    let is_mp4 = stream.mime_type.contains("mp4");
    let client = state.client().await;
    let ua = stream
        .headers
        .get("User-Agent")
        .cloned()
        .unwrap_or_else(|| DEFAULT_CHROME_UA.to_string());

    let mut handles = Vec::with_capacity(segs.len());
    let sem = Arc::new(tokio::sync::Semaphore::new(8));
    for (idx, seg_url) in segs.iter().enumerate() {
        let cl = client.clone();
        let url = seg_url.clone();
        let ua_c = ua.clone();
        let sem_c = sem.clone();
        handles.push(tokio::spawn(async move {
            let _permit = sem_c.acquire().await.ok()?;
            for _ in 0..2 {
                let res = cl
                    .get(&url)
                    .header("User-Agent", &ua_c)
                    .header("Referer", "https://soundcloud.com/")
                    .header("Origin", "https://soundcloud.com")
                    .timeout(Duration::from_secs(10))
                    .send()
                    .await;
                if let Ok(r) = res {
                    if r.status().is_success() {
                        if let Ok(b) = r.bytes().await {
                            let processed = if is_mp4 && idx > 0 {
                                strip_fmp4_segment_index_boxes(&b)
                            } else {
                                b.to_vec()
                            };
                            return Some((idx, processed));
                        }
                    }
                }
            }
            None
        }));
    }

    let mut ordered: Vec<Option<Vec<u8>>> = vec![None; segs.len()];
    for h in handles {
        if let Ok(Some((idx, data))) = h.await {
            ordered[idx] = Some(data);
        }
    }
    let mut total_bytes = Vec::new();
    for part in ordered.into_iter().flatten() {
        total_bytes.extend_from_slice(&part);
    }
    if total_bytes.is_empty() {
        return None;
    }
    let content_type = if is_mp4 { "audio/mp4" } else { "audio/mpeg" }.to_string();
    Some((Bytes::from(total_bytes), content_type))
}

async fn forward_upstream_audio(
    state: &Arc<AppState>,
    cached: ResolvedStream,
    req_headers: &HeaderMap,
    is_head: bool,
) -> Response {
    let (start, req_end) = parse_byte_range(req_headers);
    let known_total = cached.content_length;
    let mut current = cached;

    for attempt in 0..2 {
        let capped_end = match known_total {
            Some(total) if total > 0 => {
                let target = req_end.unwrap_or(start + CHUNK_WINDOW - 1);
                target.min(start + CHUNK_WINDOW - 1).min(total - 1)
            }
            _ => req_end
                .unwrap_or(start + CHUNK_WINDOW - 1)
                .min(start + CHUNK_WINDOW - 1),
        };
        if let Some(total) = known_total {
            if start >= total && attempt == 0 {
                let mut h = cors_headers(&current.mime_type);
                h.insert(
                    header::CONTENT_RANGE,
                    format!("bytes */{}", total).parse().unwrap(),
                );
                return (StatusCode::RANGE_NOT_SATISFIABLE, h).into_response();
            }
        }

        let client = state.client().await;
        let mut req = client
            .get(&current.url)
            .header("Range", format!("bytes={}-{}", start, capped_end))
            .timeout(Duration::from_secs(12));
        for (k, v) in &current.headers {
            req = req.header(k.as_str(), v.as_str());
        }
        if !current.headers.contains_key("User-Agent") {
            req = req.header("User-Agent", DEFAULT_CHROME_UA);
        }

        match req.send().await {
            Ok(resp) => {
                let status = resp.status();
                if matches!(status.as_u16(), 403 | 410 | 416) && attempt == 0 {
                    let Some(ref vid) = current.video_id else {
                        return (StatusCode::GONE, "Stream expired").into_response();
                    };
                    if vid.starts_with("sc-") {
                        return (StatusCode::GONE, "SoundCloud stream expired").into_response();
                    }
                    match youtube::resolve_visionos_audio(state, &current.track, vid, current.itag, false).await {
                        Ok(fresh) => {
                            let same_container = fresh.mime_type == current.mime_type
                                && fresh.content_length == current.content_length;
                            if !same_container {
                                return (StatusCode::GONE, "Stream format changed").into_response();
                            }
                            state.stream_cache.write().await.insert(current.track.id.clone(), fresh.clone());
                            current = fresh;
                            continue;
                        }
                        Err(_) => {
                            return (StatusCode::GONE, "Stream refresh failed").into_response();
                        }
                    }
                }

                let ct = resp
                    .headers()
                    .get(header::CONTENT_TYPE)
                    .and_then(|v| v.to_str().ok())
                    .unwrap_or(&current.mime_type)
                    .to_string();
                let mut h = cors_headers(&ct);
                h.insert(header::CACHE_CONTROL, "no-transform".parse().unwrap());
                if let Some(cr) = resp.headers().get(header::CONTENT_RANGE) {
                    h.insert(header::CONTENT_RANGE, cr.clone());
                }
                if let Some(cl) = resp.headers().get(header::CONTENT_LENGTH) {
                    h.insert(header::CONTENT_LENGTH, cl.clone());
                }
                let out_status = if resp.headers().contains_key(header::CONTENT_RANGE) {
                    StatusCode::PARTIAL_CONTENT
                } else {
                    status
                };
                let body = if is_head {
                    Body::empty()
                } else {
                    Body::from_stream(resp.bytes_stream())
                };
                return (out_status, h, body).into_response();
            }
            Err(_) if attempt == 0 => continue,
            Err(e) => {
                return (StatusCode::BAD_GATEWAY, format!("Upstream error: {}", e)).into_response();
            }
        }
    }

    (StatusCode::BAD_GATEWAY, "Proxy exhausted retries").into_response()
}

fn strip_audio_ext(id: &str) -> &str {
    id.strip_suffix(".m4a")
        .or_else(|| id.strip_suffix(".mp3"))
        .or_else(|| id.strip_suffix(".ogg"))
        .or_else(|| id.strip_suffix(".webm"))
        .unwrap_or(id)
}

async fn handle_stream(
    State(state): State<Arc<AppState>>,
    AxumPath(raw_id): AxumPath<String>,
    Query(params): Query<HashMap<String, String>>,
    method: Method,
    req_headers: HeaderMap,
) -> Response {
    let tok = params.get("tok").map(|s| s.as_str()).unwrap_or("");
    if !state.verify_token(tok) {
        return unauthorized();
    }
    if method == Method::OPTIONS {
        return (StatusCode::NO_CONTENT).into_response();
    }
    let is_head = method == Method::HEAD;
    let decoded = urlencoding::decode(&raw_id)
        .map(|s| s.into_owned())
        .unwrap_or(raw_id);
    let track_id = strip_audio_ext(&decoded).to_string();

    // 1. RAM LRU hit (0ms seek, zero 403)
    if let Some((data, ct)) = state.get_assembled_audio(&track_id).await {
        return serve_bytes_with_range(data, &ct, &req_headers, is_head);
    }

    // 2. Disk LRU hit (0ms replay across restarts)
    let cache_dir = state.cache_dir.clone();
    let tid_c = track_id.clone();
    if let Ok(Some((path, ct, len))) =
        tokio::task::spawn_blocking(move || disk_cache::get(&cache_dir, &tid_c)).await
    {
        return serve_file_with_range(path, &ct, len, &req_headers, is_head).await;
    }

    // 3. Resolve on demand
    let cached_opt = state.stream_cache.read().await.get(&track_id).cloned();
    let cached = match cached_opt {
        Some(c) if c.expires_at > now_ms() => c,
        _ => {
            let meta_track = state
                .track_meta_map
                .read()
                .await
                .get(&track_id)
                .cloned()
                .unwrap_or_else(|| TrackInput {
                    id: track_id.clone(),
                    title: track_id.clone(),
                    ..Default::default()
                });
            if youtube::resolve_audio_stream_meta(&state, &meta_track, false)
                .await
                .is_err()
            {
                return (StatusCode::NOT_FOUND, "Stream unavailable").into_response();
            }
            if let Some((data, ct)) = state.get_assembled_audio(&track_id).await {
                return serve_bytes_with_range(data, &ct, &req_headers, is_head);
            }
            let cdir = state.cache_dir.clone();
            let tc = track_id.clone();
            if let Ok(Some((path, ct, len))) =
                tokio::task::spawn_blocking(move || disk_cache::get(&cdir, &tc)).await
            {
                return serve_file_with_range(path, &ct, len, &req_headers, is_head).await;
            }
            match state.stream_cache.read().await.get(&track_id).cloned() {
                Some(c) => c,
                None => return (StatusCode::NOT_FOUND, "Stream missing").into_response(),
            }
        }
    };

    if cached.hls_segments.as_ref().is_some_and(|s| !s.is_empty()) {
        if let Some((data, ct)) = assemble_sc_hls(&state, &cached).await {
            state
                .set_assembled_sc(track_id, data.clone(), ct.clone(), cached.expires_at)
                .await;
            return serve_bytes_with_range(data, &ct, &req_headers, is_head);
        }
        return (StatusCode::BAD_GATEWAY, "Failed to assemble SoundCloud HLS").into_response();
    }

    forward_upstream_audio(&state, cached, &req_headers, is_head).await
}

// ---------- Token-gated JSON API handlers ----------

async fn api_stream_meta(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Query(params): Query<HashMap<String, String>>,
    Json(track): Json<TrackInput>,
) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    if params.get("force").map(|s| s.as_str()) == Some("1") {
        state.invalidate_track(&track.id).await;
    }
    let prefer_direct = params.get("mode").map(|s| s.as_str()) == Some("direct");
    match youtube::resolve_audio_stream_meta(&state, &track, prefer_direct).await {
        Ok(meta) => (StatusCode::OK, Json(meta)).into_response(),
        Err(e) => (StatusCode::BAD_GATEWAY, Json(json!({ "error": e }))).into_response(),
    }
}

async fn api_preload(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Json(track): Json<TrackInput>,
) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    let st = state.clone();
    tokio::spawn(async move {
        let _ = youtube::resolve_audio_stream_meta(&st, &track, false).await;
    });
    (StatusCode::ACCEPTED, Json(json!({ "ok": true }))).into_response()
}

#[derive(Deserialize)]
struct SearchQueryBody {
    query: String,
    #[serde(default)]
    limit: Option<usize>,
}

async fn api_search_tracks(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Json(body): Json<SearchQueryBody>,
) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    let tracks: Vec<RelatedTrack> = youtube::search_yt_tracks(&state, &body.query).await;
    (StatusCode::OK, Json(tracks)).into_response()
}

async fn api_search_soundcloud(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Json(body): Json<SearchQueryBody>,
) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    let tracks = soundcloud::search_tracks(&state, &body.query, body.limit.unwrap_or(18)).await;
    (StatusCode::OK, Json(tracks)).into_response()
}

async fn api_search_albums(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Json(body): Json<SearchQueryBody>,
) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    let albums = youtube::search_albums(&state, &body.query).await;
    (StatusCode::OK, Json(albums)).into_response()
}

async fn api_search_suggestions(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Json(body): Json<SearchQueryBody>,
) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    let list = youtube::get_search_suggestions(&state, &body.query).await;
    (StatusCode::OK, Json(list)).into_response()
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AlbumTracksBody {
    browse_id: String,
}

async fn api_album_tracks(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Json(body): Json<AlbumTracksBody>,
) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    let tracks = youtube::get_album_tracks(&state, &body.browse_id).await;
    (StatusCode::OK, Json(tracks)).into_response()
}

#[derive(Deserialize)]
struct RelatedQueueBody {
    track: TrackInput,
    #[serde(default)]
    options: Option<youtube::RelatedQueueOptions>,
}

async fn api_related_queue(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Json(body): Json<RelatedQueueBody>,
) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    let tracks = youtube::get_related_queue(&state, &body.track, body.options).await;
    (StatusCode::OK, Json(tracks)).into_response()
}

async fn api_home_charts(State(state): State<Arc<AppState>>, headers: HeaderMap) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    let charts = youtube::get_home_charts(&state).await;
    (StatusCode::OK, Json(charts)).into_response()
}

async fn api_podcasts(State(state): State<Arc<AppState>>, headers: HeaderMap) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    let pods = youtube::get_podcasts(&state).await;
    (StatusCode::OK, Json(pods)).into_response()
}

#[derive(Deserialize)]
struct TrackBody {
    track: TrackInput,
}

async fn api_track_details(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Json(body): Json<TrackBody>,
) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    let details = youtube::get_track_details(&state, &body.track).await;
    (StatusCode::OK, Json(details)).into_response()
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct LyricsBody {
    title: String,
    artist: String,
    #[serde(default)]
    duration: Option<f64>,
    #[serde(default)]
    track_id: Option<String>,
}

async fn api_lyrics(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Json(body): Json<LyricsBody>,
) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    let recs = lyrics::fetch_lyrics(
        &state,
        &body.title,
        &body.artist,
        body.duration,
        body.track_id.as_deref(),
    )
    .await;
    (StatusCode::OK, Json(recs)).into_response()
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct TranslateLyricsBody {
    lines: Vec<String>,
    #[serde(default)]
    target_lang: Option<String>,
}

async fn api_lyrics_translate(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Json(body): Json<TranslateLyricsBody>,
) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    let lines: Vec<String> = body.lines.into_iter().take(400).collect();
    let target = body.target_lang.as_deref().unwrap_or("vi");
    let res = lyrics::translate_lyrics(&state, lines, target).await;
    (StatusCode::OK, Json(res)).into_response()
}

#[derive(Deserialize)]
struct ImportBody {
    url: String,
}

async fn api_import_playlist(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Json(body): Json<ImportBody>,
) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    let res = spotify::import_universal(&state, &body.url).await;
    (StatusCode::OK, Json(res)).into_response()
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct TestConnectionResult {
    ok: bool,
    latency_ms: u64,
    status: u16,
    message: String,
}

async fn api_network_test(State(state): State<Arc<AppState>>, headers: HeaderMap) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    let client = state.client().await;
    let t0 = Instant::now();
    let port = state.proxy_port();
    let yt_ok = state
        .yt_session
        .read()
        .await
        .as_ref()
        .is_some_and(|s| !s.visitor_data.is_empty());
    let yt_tag = if yt_ok { "YT OK" } else { "YT cold" };
    let res = match client
        .get("https://www.youtube.com/generate_204")
        .timeout(Duration::from_secs(6))
        .send()
        .await
    {
        Ok(r) => {
            let status = r.status().as_u16();
            let ms = t0.elapsed().as_millis() as u64;
            TestConnectionResult {
                ok: (200..400).contains(&status),
                latency_ms: ms,
                status,
                message: format!("HTTP {} ({} ms) • Core :{} • {}", status, ms, port, yt_tag),
            }
        }
        Err(err) => TestConnectionResult {
            ok: false,
            latency_ms: t0.elapsed().as_millis() as u64,
            status: 0,
            message: format!("{} • Core :{} • {}", err, port, yt_tag),
        },
    };
    (StatusCode::OK, Json(res)).into_response()
}

#[derive(Deserialize)]
struct BackupBody {
    enabled: bool,
}

async fn api_network_backup(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Json(body): Json<BackupBody>,
) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    state.set_backup_enabled(body.enabled);
    (StatusCode::OK, Json(json!({ "enabled": body.enabled }))).into_response()
}

async fn api_cache_stats(State(state): State<Arc<AppState>>, headers: HeaderMap) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    let stats: CacheStats = state.cache_stats().await;
    (StatusCode::OK, Json(stats)).into_response()
}

async fn api_cache_clear(State(state): State<Arc<AppState>>, headers: HeaderMap) -> Response {
    if !check_api_token(&state, &headers) {
        return unauthorized();
    }
    state.clear_caches().await;
    let stats: CacheStats = state.cache_stats().await;
    (StatusCode::OK, Json(stats)).into_response()
}

pub fn build_router(state: Arc<AppState>) -> Router {
    Router::new()
        .route("/health", get(|| async { "ok" }))
        .route("/stream/:track_id", any(handle_stream))
        .route("/api/stream-meta", post(api_stream_meta))
        .route("/api/preload", post(api_preload))
        .route("/api/search/tracks", post(api_search_tracks))
        .route("/api/search/soundcloud", post(api_search_soundcloud))
        .route("/api/search/albums", post(api_search_albums))
        .route("/api/search/suggestions", post(api_search_suggestions))
        .route("/api/album-tracks", post(api_album_tracks))
        .route("/api/related-queue", post(api_related_queue))
        .route("/api/home-charts", get(api_home_charts))
        .route("/api/podcasts", get(api_podcasts))
        .route("/api/track-details", post(api_track_details))
        .route("/api/lyrics", post(api_lyrics))
        .route("/api/lyrics/translate", post(api_lyrics_translate))
        .route("/api/import-playlist", post(api_import_playlist))
        .route("/api/network/test", get(api_network_test))
        .route("/api/network/backup", post(api_network_backup))
        .route("/api/cache/stats", get(api_cache_stats))
        .route("/api/cache/clear", post(api_cache_clear))
        .with_state(state)
}

pub async fn start_proxy_server(state: Arc<AppState>) -> u16 {
    let app = build_router(state.clone());
    let listener = tokio::net::TcpListener::bind(SocketAddr::from(([127, 0, 0, 1], 0)))
        .await
        .expect("Failed to bind local Khang Core loopback server");
    let port = listener.local_addr().map(|a| a.port()).unwrap_or(0);
    state.proxy_port.store(port, std::sync::atomic::Ordering::Relaxed);

    tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    port
}

#[cfg(test)]
mod tests {
    use super::*;

    fn make_box(box_type: &[u8; 4], payload: &[u8]) -> Vec<u8> {
        let len = (8 + payload.len()) as u32;
        let mut v = Vec::with_capacity(len as usize);
        v.extend_from_slice(&len.to_be_bytes());
        v.extend_from_slice(box_type);
        v.extend_from_slice(payload);
        v
    }

    #[test]
    fn test_strip_fmp4_removes_sidx_preserves_media_boxes() {
        let mut input = Vec::new();
        input.extend(make_box(b"styp", b"dash"));
        input.extend(make_box(b"sidx", &[0u8; 24]));
        input.extend(make_box(b"prft", &[1u8; 8]));
        input.extend(make_box(b"emsg", b"msg"));
        input.extend(make_box(b"moof", b"header"));
        input.extend(make_box(b"mdat", b"audio_payload"));

        let stripped = strip_fmp4_segment_index_boxes(&input);
        assert!(!stripped
            .windows(4)
            .any(|w| w == b"styp" || w == b"sidx" || w == b"prft" || w == b"emsg"));
        assert!(stripped.windows(4).any(|w| w == b"moof"));
        assert!(stripped.windows(4).any(|w| w == b"mdat"));
        assert!(stripped.windows(13).any(|w| w == b"audio_payload"));
    }

    #[tokio::test]
    async fn test_token_auth_rejects_unauthorized_and_accepts_valid() {
        let tmp = std::env::temp_dir().join(format!("khang_auth_test_{}", std::process::id()));
        let state = Arc::new(AppState::new(tmp.join("data"), tmp.join("cache")));
        let port = start_proxy_server(state.clone()).await;
        let client = reqwest::Client::new();

        // /health is public
        let h = client
            .get(format!("http://127.0.0.1:{}/health", port))
            .send()
            .await
            .unwrap();
        assert_eq!(h.status(), 200);

        // /api/cache/stats without token -> 401
        let unauth_api = client
            .get(format!("http://127.0.0.1:{}/api/cache/stats", port))
            .send()
            .await
            .unwrap();
        assert_eq!(unauth_api.status(), 401);

        // /stream without token -> 401
        let unauth_stream = client
            .get(format!("http://127.0.0.1:{}/stream/yt-abc.m4a", port))
            .send()
            .await
            .unwrap();
        assert_eq!(unauth_stream.status(), 401);

        // /api/cache/stats with valid token -> 200
        let auth_api = client
            .get(format!("http://127.0.0.1:{}/api/cache/stats", port))
            .header("X-Khang-Token", &state.auth_token)
            .send()
            .await
            .unwrap();
        assert_eq!(auth_api.status(), 200);

        let _ = std::fs::remove_dir_all(&tmp);
    }
}
