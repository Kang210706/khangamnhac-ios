use crate::soundcloud::{self, ImportedPlaylistResult};
use crate::state::{AppState, RelatedTrack, DEFAULT_CHROME_UA};
use crate::youtube;
use once_cell::sync::Lazy;
use regex::Regex;
use serde_json::Value;
use std::sync::Arc;
use std::time::Duration;

static RE_SPOTIFY_URI: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)^spotify:playlist:([a-zA-Z0-9]{10,32})").unwrap());
static RE_SPOTIFY_ID: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)open\.spotify\.com/(?:intl-[a-z-]+/)?playlist/([a-zA-Z0-9]{10,32})").unwrap()
});
static RE_NEXT_DATA: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r#"(?is)<script id="__NEXT_DATA__" type="application/json">(.*?)</script>"#).unwrap()
});
static RE_ART_1000: Lazy<Regex> = Lazy::new(|| Regex::new(r"\d+x\d+bb").unwrap());

fn err_result(source: &str, code: &str, msg: &str) -> ImportedPlaylistResult {
    ImportedPlaylistResult {
        ok: false,
        source: Some(source.into()),
        error: Some(code.into()),
        message: Some(msg.into()),
        playlist_id: None,
        name: None,
        cover_url: None,
        tracks: None,
    }
}

pub async fn import_spotify_playlist(
    state: &Arc<AppState>,
    raw_url: &str,
) -> ImportedPlaylistResult {
    let input = raw_url.trim();
    if input.is_empty() {
        return err_result("spotify", "invalid_url", "Vui lòng dán liên kết playlist Spotify.");
    }

    let client = state.client().await;
    let mut target = input.to_string();
    if let Some(cap) = RE_SPOTIFY_URI.captures(input) {
        target = format!("https://open.spotify.com/playlist/{}", &cap[1]);
    } else if input.contains("spotify.link/")
        || input.contains("spotify.app.link/")
        || input.contains("spoti.fi/")
    {
        if let Ok(r) = client
            .get(input)
            .header("User-Agent", DEFAULT_CHROME_UA)
            .timeout(Duration::from_secs(10))
            .send()
            .await
        {
            target = r.url().to_string();
        }
    }

    let Some(cap) = RE_SPOTIFY_ID.captures(&target) else {
        return err_result(
            "spotify",
            "invalid_url",
            "Liên kết không phải playlist Spotify hợp lệ (open.spotify.com/playlist/...).",
        );
    };
    let playlist_id = cap[1].to_string();
    let embed_url = format!("https://open.spotify.com/embed/playlist/{}", playlist_id);

    let res = match client
        .get(&embed_url)
        .header("User-Agent", DEFAULT_CHROME_UA)
        .header("Accept-Language", "vi-VN,vi;q=0.9,en-US;q=0.8")
        .timeout(Duration::from_secs(15))
        .send()
        .await
    {
        Ok(r) => r,
        Err(_) => {
            return err_result("spotify", "network_error", "Không thể kết nối tới Spotify.");
        }
    };
    if matches!(res.status().as_u16(), 403 | 404) {
        return err_result(
            "spotify",
            "private_or_not_found",
            "Không tìm thấy playlist hoặc playlist đang ở chế độ riêng tư.",
        );
    }
    let Ok(html) = res.text().await else {
        return err_result("spotify", "network_error", "Không đọc được dữ liệu Spotify.");
    };
    let Some(nd_cap) = RE_NEXT_DATA.captures(&html) else {
        return err_result(
            "spotify",
            "private_or_not_found",
            "Không đọc được danh sách bài hát. Hãy đảm bảo playlist công khai.",
        );
    };
    let Ok(next_data) = serde_json::from_str::<Value>(&nd_cap[1]) else {
        return err_result("spotify", "parse_error", "Dữ liệu playlist Spotify không hợp lệ.");
    };
    let Some(entity) = next_data.pointer("/props/pageProps/state/data/entity") else {
        return err_result("spotify", "empty_or_private", "Playlist trống hoặc riêng tư.");
    };
    let raw_tracks = entity
        .get("trackList")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();
    if raw_tracks.is_empty() {
        return err_result("spotify", "empty_or_private", "Playlist trống hoặc riêng tư.");
    }

    let name = entity
        .get("name")
        .or_else(|| entity.get("title"))
        .and_then(|v| v.as_str())
        .unwrap_or("Spotify Playlist")
        .trim()
        .to_string();
    let cover_url = entity
        .pointer("/visualIdentity/image/0/url")
        .or_else(|| entity.pointer("/coverArt/sources/0/url"))
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();

    let sem = Arc::new(tokio::sync::Semaphore::new(6));
    let mut handles = Vec::new();
    for (idx, item) in raw_tracks.into_iter().enumerate() {
        let title = item.get("title").and_then(|v| v.as_str()).unwrap_or("").trim().to_string();
        if title.is_empty() {
            continue;
        }
        let artist = item
            .get("subtitle")
            .and_then(|v| v.as_str())
            .unwrap_or("Unknown Artist")
            .replace('\u{00A0}', " ")
            .trim()
            .to_string();
        let dur_sec = item
            .get("duration")
            .and_then(|v| v.as_u64())
            .map(|ms| (ms / 1000).max(1))
            .unwrap_or(210);
        let raw_uri = item
            .get("uri")
            .or_else(|| item.get("uid"))
            .and_then(|v| v.as_str())
            .map(|s| s.to_string())
            .unwrap_or_else(|| format!("{}-{}", playlist_id, idx));
        let clean_uid = raw_uri.rsplit(':').next().unwrap_or(&raw_uri).to_string();
        let cl = client.clone();
        let sem_c = sem.clone();

        handles.push(tokio::spawn(async move {
            let _p = sem_c.acquire().await.ok();
            let mut artwork_url = String::new();
            let mut album = title.clone();
            let primary_artist = artist.split(',').next().unwrap_or(&artist).trim();

            let q = format!("{} {}", title, primary_artist);
            let url = format!(
                "https://itunes.apple.com/search?term={}&entity=song&limit=3&country=VN",
                urlencoding::encode(&q)
            );
            if let Ok(r) = cl.get(&url).timeout(Duration::from_secs(4)).send().await {
                if let Ok(j) = r.json::<Value>().await {
                    if let Some(first) = j.get("results").and_then(|v| v.as_array()).and_then(|a| a.first()) {
                        if let Some(art) = first.get("artworkUrl100").and_then(|v| v.as_str()) {
                            artwork_url = RE_ART_1000.replace_all(art, "1000x1000bb").to_string();
                        }
                        if let Some(alb) = first.get("collectionName").and_then(|v| v.as_str()) {
                            if !alb.trim().is_empty() {
                                album = alb.trim().to_string();
                            }
                        }
                    }
                }
            }
            RelatedTrack {
                id: format!("sp-{}", clean_uid),
                title,
                artist,
                album,
                artwork_url,
                duration: dur_sec,
                genre: None,
                plays: None,
                source: Some("itunes".into()),
                permalink_url: None,
                is_official: None,
                is_art_track: None,
                channel_name: None,
            }
        }));
    }

    let mut tracks = Vec::new();
    for h in handles {
        if let Ok(t) = h.await {
            tracks.push(t);
        }
    }

    ImportedPlaylistResult {
        ok: true,
        source: Some("spotify".into()),
        error: None,
        message: None,
        playlist_id: Some(playlist_id),
        name: Some(name),
        cover_url: Some(cover_url),
        tracks: Some(tracks),
    }
}

pub async fn import_universal(state: &Arc<AppState>, raw_url: &str) -> ImportedPlaylistResult {
    let input = raw_url.trim();
    let lower = input.to_lowercase();
    if input.is_empty() {
        return err_result(
            "spotify",
            "invalid_url",
            "Vui lòng dán liên kết playlist Spotify, YouTube, YouTube Music hoặc SoundCloud.",
        );
    }
    if lower.starts_with("spotify:playlist:")
        || lower.contains("open.spotify.com")
        || lower.contains("spotify.link")
        || lower.contains("spotify.app.link")
        || lower.contains("spoti.fi")
    {
        return import_spotify_playlist(state, input).await;
    }
    if lower.contains("youtube.com") || lower.contains("music.youtube.com") || lower.contains("youtu.be") {
        return youtube::import_youtube_playlist(state, input).await;
    }
    if lower.contains("soundcloud.com") || lower.contains("on.soundcloud.com") || lower.contains("snd.click") {
        return soundcloud::import_playlist(state, input).await;
    }
    err_result(
        "spotify",
        "invalid_url",
        "Chỉ hỗ trợ liên kết playlist từ Spotify, YouTube, YouTube Music hoặc SoundCloud.",
    )
}
