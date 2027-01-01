use crate::state::{now_ms, AppState, RelatedTrack, ResolvedStream, TrackInput, DEFAULT_CHROME_UA};
use once_cell::sync::Lazy;
use regex::Regex;
use serde::Serialize;
use serde_json::Value;
use std::collections::HashMap;
use std::sync::Arc;
use std::time::Duration;

static RE_SC_SCRIPT: Lazy<Regex> =
    Lazy::new(|| Regex::new(r#"src="(https://a-v2\.sndcdn\.com/assets/[^"]+\.js)""#).unwrap());
static RE_SC_CLIENT_ID_1: Lazy<Regex> =
    Lazy::new(|| Regex::new(r#"client_id\s*:\s*"([a-zA-Z0-9]{24,40})""#).unwrap());
static RE_SC_CLIENT_ID_2: Lazy<Regex> =
    Lazy::new(|| Regex::new(r#"client_id=([a-zA-Z0-9]{24,40})"#).unwrap());
static RE_SC_MAP_URI: Lazy<Regex> =
    Lazy::new(|| Regex::new(r#"(?i)#EXT-X-MAP:URI="([^"]+)""#).unwrap());
static RE_ART_SIZE: Lazy<Regex> = Lazy::new(|| Regex::new(r"(?i)-t\d+x\d+\.").unwrap());
static RE_ART_LARGE: Lazy<Regex> = Lazy::new(|| Regex::new(r"(?i)-large\.").unwrap());
static RE_SPLIT_ARTIST: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)[,&•|/]|\s+(?:feat\.?|ft\.?|x|with)\s+").unwrap());

const SC_CLIENT_ID_TTL_MS: i64 = 12 * 60 * 60 * 1000;

fn upgrade_sc_art(raw: Option<&str>) -> String {
    let Some(s) = raw else { return String::new() };
    let s1 = RE_ART_LARGE.replace_all(s, "-t500x500.");
    RE_ART_SIZE.replace_all(&s1, "-t500x500.").to_string()
}

pub async fn get_client_id(state: &Arc<AppState>, force_refresh: bool) -> Option<String> {
    if !force_refresh {
        if let Some((ref id, ts)) = *state.sc_client_id.read().await {
            if now_ms() - ts < SC_CLIENT_ID_TTL_MS {
                return Some(id.clone());
            }
        }
    }
    let client = state.client().await;
    let home = client
        .get("https://soundcloud.com")
        .header("User-Agent", DEFAULT_CHROME_UA)
        .timeout(Duration::from_secs(8))
        .send()
        .await
        .ok()?;
    let html = home.text().await.ok()?;
    let mut urls: Vec<String> = RE_SC_SCRIPT
        .captures_iter(&html)
        .filter_map(|c| c.get(1).map(|m| m.as_str().to_string()))
        .collect();
    urls.reverse();

    for js_url in urls.into_iter().take(8) {
        if let Ok(res) = client
            .get(&js_url)
            .header("User-Agent", DEFAULT_CHROME_UA)
            .timeout(Duration::from_secs(6))
            .send()
            .await
        {
            if let Ok(js) = res.text().await {
                if let Some(cap) = RE_SC_CLIENT_ID_1
                    .captures(&js)
                    .or_else(|| RE_SC_CLIENT_ID_2.captures(&js))
                {
                    if let Some(m) = cap.get(1) {
                        let cid = m.as_str().to_string();
                        *state.sc_client_id.write().await = Some((cid.clone(), now_ms()));
                        return Some(cid);
                    }
                }
            }
        }
    }
    None
}

async fn invalidate_client_id(state: &Arc<AppState>) {
    *state.sc_client_id.write().await = None;
}

fn map_sc_item(item: &Value, album_fallback: &str, strict_snip: bool) -> Option<RelatedTrack> {
    let id = item
        .get("id")?
        .as_u64()
        .or_else(|| item.get("id")?.as_str()?.parse().ok())?;
    let title = item.get("title")?.as_str()?.trim();
    let permalink = item.get("permalink_url")?.as_str()?.trim();
    if title.is_empty() || permalink.is_empty() {
        return None;
    }
    let policy = item.get("policy").and_then(|v| v.as_str()).unwrap_or("");
    if policy == "SNIP"
        || policy == "BLOCK"
        || item.get("streamable").and_then(|v| v.as_bool()) == Some(false)
    {
        return None;
    }
    let dur_ms = item.get("duration").and_then(|v| v.as_u64()).unwrap_or(0);
    let full_dur_ms = item
        .get("full_duration")
        .and_then(|v| v.as_u64())
        .unwrap_or(dur_ms);
    let min_ms = if strict_snip { 35_000 } else { 20_000 };
    if dur_ms < min_ms || (strict_snip && full_dur_ms > dur_ms + 10_000 && dur_ms <= 45_000) {
        return None;
    }
    if strict_snip {
        if let Some(trans) = item.pointer("/media/transcodings").and_then(|v| v.as_array()) {
            if !trans.is_empty()
                && trans
                    .iter()
                    .all(|t| t.get("snipped").and_then(|v| v.as_bool()) == Some(true))
            {
                return None;
            }
        }
    }
    let art_raw = item
        .get("artwork_url")
        .and_then(|v| v.as_str())
        .or_else(|| item.pointer("/user/avatar_url").and_then(|v| v.as_str()));
    let artist = item
        .pointer("/user/username")
        .and_then(|v| v.as_str())
        .unwrap_or("SoundCloud Artist")
        .trim()
        .to_string();
    let plays = item.get("playback_count").and_then(|v| v.as_u64()).unwrap_or(0);
    let likes = item
        .get("likes_count")
        .or_else(|| item.get("favoritings_count"))
        .and_then(|v| v.as_u64())
        .unwrap_or(0);
    let dur_sec = (dur_ms / 1000).max(1);
    Some(RelatedTrack {
        id: format!("sc-{}", id),
        title: title.to_string(),
        artist,
        album: album_fallback.to_string(),
        artwork_url: upgrade_sc_art(art_raw),
        duration: dur_sec,
        genre: None,
        plays: Some(plays + likes * 5),
        source: Some("soundcloud".to_string()),
        permalink_url: Some(permalink.to_string()),
        is_official: Some(false),
        is_art_track: Some(false),
        channel_name: None,
    })
}

pub async fn search_tracks(state: &Arc<AppState>, query: &str, limit: usize) -> Vec<RelatedTrack> {
    let trimmed = query.trim();
    if trimmed.is_empty() {
        return Vec::new();
    }
    let Some(mut client_id) = get_client_id(state, false).await else {
        return Vec::new();
    };
    for attempt in 0..2 {
        let client = state.client().await;
        let url = format!(
            "https://api-v2.soundcloud.com/search/tracks?q={}&client_id={}&limit={}&linked_partitioning=1",
            urlencoding::encode(trimmed),
            urlencoding::encode(&client_id),
            limit
        );
        let Ok(res) = client
            .get(&url)
            .header("User-Agent", DEFAULT_CHROME_UA)
            .header("Accept", "application/json")
            .header("Accept-Language", "vi-VN,vi;q=0.9,en-US;q=0.8")
            .timeout(Duration::from_secs(7))
            .send()
            .await
        else {
            return Vec::new();
        };
        if (res.status().as_u16() == 401 || res.status().as_u16() == 403) && attempt == 0 {
            invalidate_client_id(state).await;
            if let Some(fresh) = get_client_id(state, true).await {
                client_id = fresh;
                continue;
            }
            return Vec::new();
        }
        if !res.status().is_success() {
            return Vec::new();
        }
        let Ok(data) = res.json::<Value>().await else {
            return Vec::new();
        };
        return data
            .get("collection")
            .and_then(|v| v.as_array())
            .map(|arr| {
                arr.iter()
                    .filter_map(|it| map_sc_item(it, "SoundCloud", true))
                    .collect()
            })
            .unwrap_or_default();
    }
    Vec::new()
}

async fn resolve_by_numeric_id(
    state: &Arc<AppState>,
    track: &TrackInput,
    numeric_id: &str,
    client_id: &str,
) -> (u16, Option<ResolvedStream>) {
    let client = state.client().await;
    let url = format!(
        "https://api-v2.soundcloud.com/tracks/{}?client_id={}",
        urlencoding::encode(numeric_id),
        urlencoding::encode(client_id)
    );
    let Ok(res) = client
        .get(&url)
        .header("User-Agent", DEFAULT_CHROME_UA)
        .header("Accept", "application/json")
        .timeout(Duration::from_secs(7))
        .send()
        .await
    else {
        return (500, None);
    };
    let status = res.status().as_u16();
    if !res.status().is_success() {
        return (status, None);
    }
    let Ok(data) = res.json::<Value>().await else {
        return (500, None);
    };
    let got_id = data
        .get("id")
        .map(|v| {
            v.as_u64()
                .map(|n| n.to_string())
                .or_else(|| v.as_str().map(|s| s.to_string()))
                .unwrap_or_default()
        })
        .unwrap_or_default();
    if got_id != numeric_id {
        return (409, None);
    }
    let auth_param = data
        .get("track_authorization")
        .and_then(|v| v.as_str())
        .map(|a| format!("&track_authorization={}", urlencoding::encode(a)))
        .unwrap_or_default();

    let transcodings: Vec<&Value> = data
        .pointer("/media/transcodings")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter(|t| t.get("snipped").and_then(|v| v.as_bool()) != Some(true))
                .collect()
        })
        .unwrap_or_default();

    let mut headers = HashMap::new();
    headers.insert("User-Agent".to_string(), DEFAULT_CHROME_UA.to_string());

    // 1. Prefer progressive direct stream (MP3/Opus)
    for t in &transcodings {
        let proto = t
            .pointer("/format/protocol")
            .and_then(|v| v.as_str())
            .unwrap_or("");
        let Some(t_url) = t.get("url").and_then(|v| v.as_str()) else {
            continue;
        };
        if proto == "progressive" {
            let sep = if t_url.contains('?') { '&' } else { '?' };
            let meta_url = format!(
                "{}{}client_id={}{}",
                t_url,
                sep,
                urlencoding::encode(client_id),
                auth_param
            );
            if let Ok(mr) = client
                .get(&meta_url)
                .header("User-Agent", DEFAULT_CHROME_UA)
                .timeout(Duration::from_secs(6))
                .send()
                .await
            {
                if mr.status().is_success() {
                    if let Ok(mj) = mr.json::<Value>().await {
                        if let Some(stream_url) = mj.get("url").and_then(|v| v.as_str()) {
                            let mime = t
                                .pointer("/format/mime_type")
                                .and_then(|v| v.as_str())
                                .unwrap_or("audio/mpeg");
                            let out_mime = if mime.contains("ogg") {
                                "audio/ogg"
                            } else {
                                "audio/mpeg"
                            };
                            return (
                                200,
                                Some(ResolvedStream {
                                    track: track.clone(),
                                    url: stream_url.to_string(),
                                    m3u8_url: None,
                                    headers,
                                    mime_type: out_mime.to_string(),
                                    expires_at: now_ms() + 50 * 60 * 1000,
                                    content_length: None,
                                    video_id: Some(format!("sc-{}", numeric_id)),
                                    itag: None,
                                    is_art_track: true,
                                    hls_segments: None,
                                }),
                            );
                        }
                    }
                }
            }
        }
    }

    // 2. Prefer HLS MP3 first (no fMP4 sidx bug), then HLS AAC fMP4, then any HLS
    let mut hls_candidates: Vec<&Value> = Vec::new();
    for matcher in [0u8, 1u8, 2u8] {
        for t in &transcodings {
            if t.pointer("/format/protocol").and_then(|v| v.as_str()) != Some("hls") {
                continue;
            }
            let mime = t
                .pointer("/format/mime_type")
                .and_then(|v| v.as_str())
                .unwrap_or("");
            let matches = match matcher {
                0 => mime.contains("mpeg"),
                1 => mime.contains("audio/mp4"),
                _ => !mime.contains("mpeg") && !mime.contains("audio/mp4"),
            };
            if matches {
                hls_candidates.push(*t);
            }
        }
    }

    for t in hls_candidates {
        let Some(t_url) = t.get("url").and_then(|v| v.as_str()) else {
            continue;
        };
        let sep = if t_url.contains('?') { '&' } else { '?' };
        let meta_url = format!(
            "{}{}client_id={}{}",
            t_url,
            sep,
            urlencoding::encode(client_id),
            auth_param
        );
        let Ok(mr) = client
            .get(&meta_url)
            .header("User-Agent", DEFAULT_CHROME_UA)
            .timeout(Duration::from_secs(6))
            .send()
            .await
        else {
            continue;
        };
        if !mr.status().is_success() {
            continue;
        }
        let Ok(mj) = mr.json::<Value>().await else {
            continue;
        };
        let Some(m3u8_url) = mj.get("url").and_then(|v| v.as_str()) else {
            continue;
        };
        let Ok(pr) = client
            .get(m3u8_url)
            .header("User-Agent", DEFAULT_CHROME_UA)
            .timeout(Duration::from_secs(7))
            .send()
            .await
        else {
            continue;
        };
        if !pr.status().is_success() {
            continue;
        }
        let Ok(text) = pr.text().await else {
            continue;
        };
        let mut segments = Vec::new();
        if let Some(cap) = RE_SC_MAP_URI.captures(&text) {
            if let Some(m) = cap.get(1) {
                segments.push(m.as_str().to_string());
            }
        }
        for line in text.lines() {
            let trimmed = line.trim();
            if !trimmed.is_empty()
                && !trimmed.starts_with('#')
                && (trimmed.starts_with("http://") || trimmed.starts_with("https://"))
            {
                segments.push(trimmed.to_string());
            }
        }
        if !segments.is_empty() {
            let is_mp4 = t
                .pointer("/format/mime_type")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .contains("mp4");
            return (
                200,
                Some(ResolvedStream {
                    track: track.clone(),
                    url: m3u8_url.to_string(),
                    m3u8_url: Some(m3u8_url.to_string()),
                    headers,
                    mime_type: if is_mp4 { "audio/mp4" } else { "audio/mpeg" }.to_string(),
                    expires_at: now_ms() + 45 * 60 * 1000,
                    content_length: None,
                    video_id: Some(format!("sc-{}", numeric_id)),
                    itag: None,
                    is_art_track: true,
                    hls_segments: Some(segments),
                }),
            );
        }
    }

    (404, None)
}

pub async fn resolve_stream(
    state: &Arc<AppState>,
    track: &TrackInput,
) -> Result<ResolvedStream, String> {
    let is_explicit = track.id.starts_with("sc-");
    let mut numeric_id = if is_explicit {
        track.id[3..].to_string()
    } else {
        String::new()
    };

    if !is_explicit && numeric_id.is_empty() {
        let primary_artist = RE_SPLIT_ARTIST
            .split(&track.artist)
            .next()
            .unwrap_or(&track.artist)
            .trim();
        let found = search_tracks(state, &format!("{} {}", track.title, primary_artist), 5).await;
        if let Some(first) = found.first() {
            numeric_id = first.id.trim_start_matches("sc-").to_string();
        }
    }

    if !numeric_id.is_empty() {
        if let Some(cid) = get_client_id(state, false).await {
            let (status, stream) = resolve_by_numeric_id(state, track, &numeric_id, &cid).await;
            if let Some(s) = stream {
                return Ok(s);
            }
            if matches!(status, 401 | 403 | 404) {
                invalidate_client_id(state).await;
                if let Some(fresh_cid) = get_client_id(state, true).await {
                    let (_, stream2) =
                        resolve_by_numeric_id(state, track, &numeric_id, &fresh_cid).await;
                    if let Some(s) = stream2 {
                        return Ok(s);
                    }
                }
            }
        }
    }

    Err(format!("SoundCloud stream unavailable for \"{}\"", track.title))
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ImportedPlaylistResult {
    pub ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub source: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub message: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub playlist_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cover_url: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tracks: Option<Vec<RelatedTrack>>,
}

pub async fn import_playlist(state: &Arc<AppState>, raw_url: &str) -> ImportedPlaylistResult {
    let mut target = raw_url.trim().to_string();
    if target.is_empty() {
        return ImportedPlaylistResult {
            ok: false,
            source: Some("soundcloud".into()),
            error: Some("invalid_url".into()),
            message: Some("Vui lòng dán liên kết playlist SoundCloud.".into()),
            playlist_id: None,
            name: None,
            cover_url: None,
            tracks: None,
        };
    }

    let client = state.client().await;
    if target.contains("on.soundcloud.com/") || target.contains("snd.click/") {
        if let Ok(r) = client
            .get(&target)
            .header("User-Agent", DEFAULT_CHROME_UA)
            .timeout(Duration::from_secs(10))
            .send()
            .await
        {
            target = r.url().to_string();
        }
    }

    let mut client_id_opt = get_client_id(state, false).await;
    for attempt in 0..2 {
        let Some(ref cid) = client_id_opt else { break };
        let api_url = format!(
            "https://api-v2.soundcloud.com/resolve?url={}&client_id={}",
            urlencoding::encode(&target),
            urlencoding::encode(cid)
        );
        let Ok(res) = client
            .get(&api_url)
            .header("User-Agent", DEFAULT_CHROME_UA)
            .header("Accept", "application/json")
            .timeout(Duration::from_secs(12))
            .send()
            .await
        else {
            break;
        };
        if (res.status().as_u16() == 401 || res.status().as_u16() == 403) && attempt == 0 {
            invalidate_client_id(state).await;
            client_id_opt = get_client_id(state, true).await;
            continue;
        }
        if !res.status().is_success() {
            break;
        }
        let Ok(data) = res.json::<Value>().await else {
            break;
        };
        let is_pl = data.get("kind").and_then(|v| v.as_str()) == Some("playlist")
            || data.get("tracks").and_then(|v| v.as_array()).is_some();
        if !is_pl {
            break;
        }
        let playlist_id = data
            .get("id")
            .map(|v| v.to_string().trim_matches('"').to_string())
            .unwrap_or_else(|| now_ms().to_string());
        let name = data
            .get("title")
            .and_then(|v| v.as_str())
            .unwrap_or("SoundCloud Playlist")
            .trim()
            .to_string();
        let cover = upgrade_sc_art(
            data.get("artwork_url")
                .and_then(|v| v.as_str())
                .or_else(|| data.pointer("/user/avatar_url").and_then(|v| v.as_str())),
        );
        let raw_tracks = data
            .get("tracks")
            .and_then(|v| v.as_array())
            .cloned()
            .unwrap_or_default();

        let missing_ids: Vec<String> = raw_tracks
            .iter()
            .filter_map(|t| {
                if t.get("title").is_some() && t.get("permalink_url").is_some() {
                    return None;
                }
                t.get("id")
                    .map(|id| id.to_string().trim_matches('"').to_string())
            })
            .collect();

        let mut hydrated: HashMap<String, Value> = HashMap::new();
        for chunk in missing_ids.chunks(50) {
            let ids_csv = chunk.join(",");
            let b_url = format!(
                "https://api-v2.soundcloud.com/tracks?ids={}&client_id={}",
                urlencoding::encode(&ids_csv),
                urlencoding::encode(cid)
            );
            if let Ok(br) = client
                .get(&b_url)
                .header("User-Agent", DEFAULT_CHROME_UA)
                .timeout(Duration::from_secs(10))
                .send()
                .await
            {
                if let Ok(arr) = br.json::<Vec<Value>>().await {
                    for tr in arr {
                        if let Some(tid) = tr
                            .get("id")
                            .map(|v| v.to_string().trim_matches('"').to_string())
                        {
                            hydrated.insert(tid, tr);
                        }
                    }
                }
            }
        }

        let mut tracks = Vec::new();
        for item in &raw_tracks {
            let full = if item.get("title").is_some() && item.get("permalink_url").is_some() {
                Some(item)
            } else {
                item.get("id")
                    .map(|v| v.to_string().trim_matches('"').to_string())
                    .and_then(|id| hydrated.get(&id))
            };
            if let Some(f) = full {
                if let Some(mapped) = map_sc_item(f, &name, false) {
                    tracks.push(mapped);
                }
            }
        }
        if !tracks.is_empty() {
            let final_cover = if cover.is_empty() {
                tracks[0].artwork_url.clone()
            } else {
                cover
            };
            return ImportedPlaylistResult {
                ok: true,
                source: Some("soundcloud".into()),
                error: None,
                message: None,
                playlist_id: Some(playlist_id),
                name: Some(name),
                cover_url: Some(final_cover),
                tracks: Some(tracks),
            };
        }
        break;
    }

    ImportedPlaylistResult {
        ok: false,
        source: Some("soundcloud".into()),
        error: Some("not_found".into()),
        message: Some(
            "Không thể đọc playlist SoundCloud. Hãy kiểm tra link và đảm bảo playlist công khai."
                .into(),
        ),
        playlist_id: None,
        name: None,
        cover_url: None,
        tracks: None,
    }
}
