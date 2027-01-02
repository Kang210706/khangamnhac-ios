use crate::disk_cache;
use crate::soundcloud;
use crate::state::{
    now_ms, parse_clen_from_url, parse_expire_from_url, AppState, HomeChartsResult,
    PodcastPlaylist, RelatedTrack, ResolvedStream, StreamMetadata, TrackDetailsResult, TrackInput,
    VideoIdCacheEntry, YtSession, DEFAULT_CHROME_UA, VISIONOS_UA,
};
use bytes::Bytes;
use once_cell::sync::Lazy;
use regex::Regex;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::sync::Arc;
use std::time::Duration;
use unicode_normalization::UnicodeNormalization;

static RE_VISITOR_DATA_JSON: Lazy<Regex> =
    Lazy::new(|| Regex::new(r#""visitorData"\s*:\s*"([^"]{20,})""#).unwrap());
static RE_VISITOR_DATA_SW: Lazy<Regex> =
    Lazy::new(|| Regex::new(r#""(Cgt[a-zA-Z0-9_%=-]{20,})""#).unwrap());
static RE_API_KEY: Lazy<Regex> =
    Lazy::new(|| Regex::new(r#""INNERTUBE_API_KEY"\s*:\s*"([^"]+)""#).unwrap());
static RE_YTM_CLIENT_VER: Lazy<Regex> =
    Lazy::new(|| Regex::new(r#""INNERTUBE_CLIENT_VERSION"\s*:\s*"([^"]+)""#).unwrap());
static RE_MPLY: Lazy<Regex> =
    Lazy::new(|| Regex::new(r#"(MPLYt_[A-Za-z0-9_-]+)"#).unwrap());
static RE_URI_ATTR: Lazy<Regex> =
    Lazy::new(|| Regex::new(r#"URI="([^"]+)""#).unwrap());
static RE_YT_INITIAL_DATA: Lazy<Regex> =
    Lazy::new(|| Regex::new(r#"var ytInitialData\s*=\s*(\{.*?\});</script>"#).unwrap());
static RE_STS: Lazy<Regex> =
    Lazy::new(|| Regex::new(r#"signatureTimestamp\s*:\s*(\d{5})\b"#).unwrap());
static RE_PLAYS_NUM: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)([\d.,]+)\s*(tỷ|tr|triệu|nghìn|b|m|k|n)?").unwrap());
static RE_PARENS_STRIP: Lazy<Regex> = Lazy::new(|| Regex::new(r"\(.*?\)|\[.*?\]").unwrap());
static RE_ARTIST_SPLIT: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)[,&•|/]|\s+(?:feat\.?|ft\.?|x|with|cùng với|vs\.?)\s+").unwrap());
static RE_ART_SIZE: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)=(?:w\d+-h\d+|s\d+)[^/?#]*").unwrap());
static RE_TOPIC_SUFFIX: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)\s*-\s*topic$").unwrap());
static RE_OFFICIAL_SUFFIX: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)\s+(?:official|tv|music)$").unwrap());
static RE_MV_TAIL: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)\s*[|•]\s*.*$").unwrap());
static RE_FEAT_TAIL: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)\s+(?:feat\.?|ft\.?|cùng với)\s+.*$").unwrap());

const YT_SESSION_TTL_MS: i64 = 6 * 60 * 60 * 1000;
const FALLBACK_STS: u64 = 20802;
const FALLBACK_YTM_VER: &str = "1.20260401.01.00";
const FALLBACK_YT_WEB_VER: &str = "2.20250414.01.00";
const TRENDING_VPOP_PLAYLIST_ID: &str = "PL4fGSI1pDJn4bRKr6tjRWaGlqRg_zY_is";

const VARIANT_KEYWORDS: &[&str] = &[
    "1 hour",
    "1 giờ",
    "sped up",
    "speed up",
    "speedup",
    "slowed",
    "nightcore",
    "karaoke",
    "mashup",
    "cover",
    "remix",
    "8d audio",
    "8d",
    "beat chuẩn",
    "instrumental",
    "nonstop",
    "tuyển tập",
    "những bản hits",
    "nhạc chill tiktok",
    "reaction",
    "teaser",
    "trailer",
    "bass boosted",
    "chipmunk",
    "pitched",
    "lofi",
    "lo-fi",
];


const LIVE_KEYWORDS: &[&str] = &["live", "concert", "stage", "fancam", "acoustic session"];

pub const KNOWN_VN_ASCII_ARTISTS: &[&str] = &[
    "low g", "wren evans", "tlinh", "hieuthuhai", "osad", "gill", "mono", "mck",
    "rpt mck", "obito", "wxrdie", "grey d", "justatee", "rhymastic", "binz",
    "soobin", "soobin hoang son", "amee", "erik", "min", "da lab", "masew",
    "shiki", "marzuz", "changg", "hngle", "mad'l", "zane.h", "karik", "suboi",
    "b ray", "andree", "rhyder", "captain boy", "negav", "hurrykng", "manbo",
    "wean", "sivan", "lil zpoet", "dangrangto", "touliver", "2pillz", "chillies",
    "orange", "lyly", "vu.", "hoang thuy linh", "bich phuong", "noo phuoc thinh",
    "son tung m-tp", "quang hung masterd", "lou hoang", "duc phuc", "jack",
    "my tam", "den", "den vau", "phan manh quynh", "ha anh tuan", "phuong ly",
    "tang duy tan", "bao anh", "quoc thien",
];

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TasteSeed {
    #[serde(default)]
    pub title: Option<String>,
    pub artist: String,
}

#[derive(Debug, Clone, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct RelatedQueueOptions {
    #[allow(dead_code)]
    #[serde(default)]
    pub taste_seeds: Option<Vec<TasteSeed>>,
    #[serde(default)]
    pub exclude_ids: Option<Vec<String>>,
    #[serde(default)]
    pub exclude_titles: Option<Vec<String>>,
    #[serde(default)]
    pub target_size: Option<usize>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct YtAlbumSearchItem {
    pub id: String,
    pub browse_id: String,
    pub name: String,
    pub artist: String,
    pub artwork_url: String,
    pub track_count: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub release_year: Option<String>,
}

#[derive(Debug, Clone)]
pub struct SearchCandidate {
    pub id: String,
    pub video_id: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub artwork_url: String,
    pub duration: u64,
    pub plays: u64,
    pub channel_name: String,
    pub is_official: bool,
    pub is_art_track: bool,
    pub is_ytm_song: bool,
    pub source_rank: usize,
}

pub fn remove_vn_diacritics(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for ch in input.nfd() {
        let code = ch as u32;
        if (0x0300..=0x036f).contains(&code) {
            continue;
        }
        match ch {
            'đ' => out.push('d'),
            'Đ' => out.push('D'),
            _ => out.push(ch),
        }
    }
    out
}

pub fn normalize_str(input: &str) -> String {
    let lower = input.to_lowercase();
    let stripped = RE_PARENS_STRIP.replace_all(&lower, "");
    let ascii = remove_vn_diacritics(&stripped);
    ascii
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() || c.is_whitespace() { c } else { ' ' })
        .collect::<String>()
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

pub fn compact_str(input: &str) -> String {
    normalize_str(input).replace(' ', "")
}

pub fn extract_core_title(raw_title: &str, artist_hint: &str) -> String {
    let t = RE_MV_TAIL.replace(raw_title, "");
    let t = RE_FEAT_TAIL.replace(&t, "");
    let t = RE_PARENS_STRIP.replace_all(&t, "");
    let mut s = t.trim().to_string();
    if let Some((left, right)) = s.split_once(" - ") {
        let l_norm = compact_str(left);
        let r_norm = compact_str(right);
        let a_norm = compact_str(artist_hint);
        if !a_norm.is_empty() && (l_norm.contains(&a_norm) || a_norm.contains(&l_norm)) {
            s = right.trim().to_string();
        } else if !a_norm.is_empty() && (r_norm.contains(&a_norm) || a_norm.contains(&r_norm)) {
            s = left.trim().to_string();
        } else {
            s = right.trim().to_string();
        }
    }
    s
}

pub fn has_vietnamese_chars(text: &str) -> bool {
    text.chars().any(|c| {
        matches!(
            c.to_lowercase().next().unwrap_or(c),
            'à' | 'á' | 'ạ' | 'ả' | 'ã' | 'â' | 'ầ' | 'ấ' | 'ậ' | 'ẩ' | 'ẫ'
                | 'ă' | 'ằ' | 'ắ' | 'ặ' | 'ẳ' | 'ẵ' | 'è' | 'é' | 'ẹ' | 'ẻ' | 'ẽ'
                | 'ê' | 'ề' | 'ế' | 'ệ' | 'ể' | 'ễ' | 'ì' | 'í' | 'ị' | 'ỉ' | 'ĩ'
                | 'ò' | 'ó' | 'ọ' | 'ỏ' | 'õ' | 'ô' | 'ồ' | 'ố' | 'ộ' | 'ổ' | 'ỗ'
                | 'ơ' | 'ờ' | 'ớ' | 'ợ' | 'ở' | 'ỡ' | 'ù' | 'ú' | 'ụ' | 'ủ' | 'ũ'
                | 'ư' | 'ừ' | 'ứ' | 'ự' | 'ử' | 'ữ' | 'ỳ' | 'ý' | 'ỵ' | 'ỷ' | 'ỹ' | 'đ'
        )
    })
}

pub fn detect_language(title: &str, artist: &str, genre: Option<&str>) -> &'static str {
    let combined = format!("{} {}", title, artist);
    if has_vietnamese_chars(&combined) {
        return "vi";
    }
    if combined.chars().any(|c| ('\u{AC00}'..='\u{D7AF}').contains(&c)) {
        return "ko";
    }
    if combined.chars().any(|c| ('\u{3040}'..='\u{30FF}').contains(&c)) {
        return "ja";
    }
    if combined.chars().any(|c| ('\u{4E00}'..='\u{9FFF}').contains(&c)) {
        return "zh";
    }
    if let Some(g) = genre {
        let gl = g.to_lowercase();
        if gl.contains("v-pop") || gl.contains("v-rap") || gl.contains("viet") {
            return "vi";
        }
        if gl.contains("k-pop") {
            return "ko";
        }
        if gl.contains("j-pop") {
            return "ja";
        }
        if gl.contains("c-pop") || gl.contains("mandopop") {
            return "zh";
        }
    }
    let al = artist.to_lowercase();
    if RE_ARTIST_SPLIT
        .split(&al)
        .any(|p| KNOWN_VN_ASCII_ARTISTS.contains(&p.trim()))
    {
        return "vi";
    }
    "en"
}

fn primary_artist_of(artist: &str) -> String {
    RE_ARTIST_SPLIT
        .split(artist)
        .next()
        .unwrap_or(artist)
        .trim()
        .to_string()
}

fn clean_channel_name(raw: &str) -> String {
    let s = RE_TOPIC_SUFFIX.replace(raw, "");
    let s = RE_OFFICIAL_SUFFIX.replace(&s, "");
    s.trim().to_string()
}

fn upgrade_thumb_url(raw: &str) -> String {
    if raw.is_empty() {
        return String::new();
    }
    if raw.contains("googleusercontent.com") || raw.contains("ggpht.com") {
        if RE_ART_SIZE.is_match(raw) {
            return RE_ART_SIZE.replace_all(raw, "=w1000-h1000-l90-rj").to_string();
        }
        return format!("{}=w1000-h1000-l90-rj", raw);
    }
    if raw.contains("i.ytimg.com") {
        let base = raw.split('?').next().unwrap_or(raw).replace("/vi_webp/", "/vi/");
        for variant in ["/hqdefault.", "/mqdefault.", "/sddefault.", "/default.", "/hq720."] {
            if let Some(pos) = base.find(variant) {
                return format!("{}/maxresdefault.jpg", &base[..pos]);
            }
        }
        return base;
    }
    if raw.contains("sndcdn.com") {
        return raw
            .replace("-large.", "-t500x500.")
            .replace("-t200x200.", "-t500x500.")
            .replace("-t300x300.", "-t500x500.");
    }
    raw.to_string()
}

fn parse_duration_text(text: &str) -> u64 {
    let parts: Vec<u64> = text
        .trim()
        .split(':')
        .filter_map(|p| p.trim().parse::<u64>().ok())
        .collect();
    match parts.len() {
        3 => parts[0] * 3600 + parts[1] * 60 + parts[2],
        2 => parts[0] * 60 + parts[1],
        1 => parts[0],
        _ => 0,
    }
}

pub fn parse_view_count_text(raw: &str) -> u64 {
    let lower = raw.to_lowercase();
    let Some(cap) = RE_PLAYS_NUM.captures(&lower) else {
        return 0;
    };
    let mut num_str = cap.get(1).map(|m| m.as_str()).unwrap_or("").to_string();
    let unit = cap.get(2).map(|m| m.as_str()).unwrap_or("");
    if !unit.is_empty() {
        num_str = num_str.replace(',', ".");
    } else {
        num_str = num_str.replace(['.', ','], "");
    }
    let val = num_str.parse::<f64>().unwrap_or(0.0);
    let mult = match unit {
        "tỷ" | "b" => 1_000_000_000.0,
        "tr" | "triệu" | "m" => 1_000_000.0,
        "nghìn" | "k" | "n" => 1_000.0,
        _ => 1.0,
    };
    (val * mult).round() as u64
}

fn json_text(v: Option<&Value>) -> String {
    let Some(val) = v else { return String::new() };
    if let Some(s) = val.as_str() {
        return s.to_string();
    }
    if let Some(s) = val.get("simpleText").and_then(|x| x.as_str()) {
        return s.to_string();
    }
    if let Some(runs) = val.get("runs").and_then(|x| x.as_array()) {
        return runs
            .iter()
            .filter_map(|r| r.get("text").and_then(|t| t.as_str()))
            .collect::<String>();
    }
    if let Some(s) = val.get("content").and_then(|x| x.as_str()) {
        return s.to_string();
    }
    String::new()
}

fn pick_best_thumb(arr: Option<&Value>) -> String {
    let Some(list) = arr.and_then(|v| v.as_array()) else {
        return String::new();
    };
    let best = list
        .iter()
        .max_by_key(|t| t.get("width").and_then(|w| w.as_u64()).unwrap_or(0))
        .and_then(|t| t.get("url").and_then(|u| u.as_str()))
        .unwrap_or("");
    upgrade_thumb_url(best)
}

fn is_variant_title(title_lower: &str, query_lower: &str) -> bool {
    VARIANT_KEYWORDS
        .iter()
        .any(|kw| title_lower.contains(kw) && !query_lower.contains(kw))
}

fn is_live_title(title_lower: &str, query_lower: &str) -> bool {
    LIVE_KEYWORDS
        .iter()
        .any(|kw| title_lower.contains(kw) && !query_lower.contains(kw))
}

pub fn rank_search_candidates(mut candidates: Vec<SearchCandidate>, query: &str) -> Vec<RelatedTrack> {
    let query_lower = query.to_lowercase();
    let q_norm = normalize_str(query);
    let q_compact = q_norm.replace(' ', "");
    let q_tokens: Vec<&str> = q_norm.split_whitespace().collect();

    let tier_and_score = |c: &SearchCandidate| -> (u8, i64) {
        let title_lower = c.title.to_lowercase();
        let is_var = is_variant_title(&title_lower, &query_lower);
        let tier: u8 = if is_var {
            3
        } else if c.is_official {
            1
        } else {
            2
        };

        let core_title = extract_core_title(&c.title, &c.artist);
        let c_core_norm = normalize_str(&core_title);
        let c_core_compact = c_core_norm.replace(' ', "");
        let full_norm = normalize_str(&format!("{} {} {}", c.title, c.artist, c.channel_name));
        let full_compact = full_norm.replace(' ', "");

        let mut score: f64 = 0.0;
        if !q_compact.is_empty() {
            if c_core_compact == q_compact {
                score += 120.0;
            } else if c_core_compact.contains(&q_compact) || full_compact.contains(&q_compact) {
                score += 92.0;
            } else if !q_tokens.is_empty() {
                let matched = q_tokens
                    .iter()
                    .filter(|t| full_norm.contains(**t) || full_compact.contains(**t))
                    .count();
                score += (matched as f64 / q_tokens.len() as f64) * 85.0;
            }
        }

        // Exact numeric codes (e.g., "072019", "3107")
        for tok in &q_tokens {
            if tok.len() >= 2 && tok.chars().all(|ch| ch.is_ascii_digit()) {
                if full_norm.contains(tok) {
                    score += 110.0;
                } else {
                    score -= 100.0;
                }
            }
        }

        // Preserve native YouTube VN top ranking
        let rank_bonus = (20i64 - c.source_rank as i64).max(0) as f64 * 5.0;
        score += rank_bonus;

        // Strong logarithmic popularity weight (112M beats 22M cleanly)
        if c.plays > 0 {
            score += ((c.plays as f64 + 1.0).log10() * 9.0).min(85.0);
        }

        // Studio / Official MV preferred over Live Concert inside Tier 1 unless user asked for "live"
        if tier == 1 {
            if c.is_ytm_song {
                score += 24.0;
            }
            if title_lower.contains("official music video") || title_lower.contains("official mv") {
                score += 18.0;
            }
            if is_live_title(&title_lower, &query_lower) {
                score -= 38.0;
            }
        }

        (tier, score.round() as i64)
    };

    candidates.sort_by(|a, b| {
        let (ta, sa) = tier_and_score(a);
        let (tb, sb) = tier_and_score(b);
        ta.cmp(&tb).then_with(|| sb.cmp(&sa))
    });

    // Deduplicate identical videoId or exact (coreTitle, primaryArtist), keeping best ranked entry
    let mut seen_ids = HashSet::new();
    let mut seen_keys = HashSet::new();
    let mut out = Vec::new();
    for c in candidates {
        if !seen_ids.insert(c.video_id.clone()) {
            continue;
        }
        let core_key = compact_str(&extract_core_title(&c.title, &c.artist));
        let artist_key = compact_str(&primary_artist_of(&c.artist));
        let is_live_flag = is_live_title(&c.title.to_lowercase(), &query_lower);
        let dedup_key = format!("{}::{}::{}", core_key, artist_key, is_live_flag);
        if !core_key.is_empty() && !artist_key.is_empty() && !seen_keys.insert(dedup_key) {
            continue;
        }
        out.push(RelatedTrack {
            id: c.id,
            title: c.title,
            artist: c.artist,
            album: c.album,
            artwork_url: c.artwork_url,
            duration: c.duration.max(1),
            genre: None,
            plays: if c.plays > 0 { Some(c.plays) } else { None },
            source: Some("youtube".to_string()),
            permalink_url: None,
            is_official: Some(c.is_official),
            is_art_track: Some(c.is_art_track),
            channel_name: if c.channel_name.is_empty() {
                None
            } else {
                Some(c.channel_name)
            },
        });
    }
    out
}

pub async fn ensure_yt_session(state: &Arc<AppState>, force_refresh: bool) -> YtSession {
    if !force_refresh {
        if let Some(ref s) = *state.yt_session.read().await {
            if now_ms() - s.fetched_at_ms < YT_SESSION_TTL_MS
                && !s.visitor_data.is_empty()
                && !s.yt_api_key.is_empty()
                && !s.ytm_api_key.is_empty()
            {
                return s.clone();
            }
        }
    }

    let client = state.client().await;
    // Fetch embed page (yt_api_key + visitorData) and music.youtube.com (ytm_api_key + clientVersion) in parallel.
    // Deliberately skip downloading the 1.93MB base.js on startup; FALLBACK_STS (20802001) + HLS avoids stalls.
    let embed_fut = async {
        client
            .get("https://www.youtube.com/embed/dQw4w9WgXcQ")
            .header("User-Agent", DEFAULT_CHROME_UA)
            .timeout(Duration::from_secs(6))
            .send()
            .await
            .ok()?
            .text()
            .await
            .ok()
    };
    let ytm_fut = async {
        client
            .get("https://music.youtube.com/")
            .header("User-Agent", DEFAULT_CHROME_UA)
            .timeout(Duration::from_secs(6))
            .send()
            .await
            .ok()?
            .text()
            .await
            .ok()
    };

    let (embed_html_opt, ytm_html_opt) = tokio::join!(embed_fut, ytm_fut);

    let mut visitor_data = String::new();
    let mut yt_api_key = String::new();
    let mut ytm_api_key = String::new();
    let mut ytm_client_version = FALLBACK_YTM_VER.to_string();
    let mut sts = FALLBACK_STS;

    if let Some(html) = embed_html_opt {
        if let Some(cap) = RE_VISITOR_DATA_JSON.captures(&html) {
            visitor_data = cap.get(1).map(|m| m.as_str().to_string()).unwrap_or_default();
        }
        if let Some(cap) = RE_API_KEY.captures(&html) {
            yt_api_key = cap.get(1).map(|m| m.as_str().to_string()).unwrap_or_default();
        }
        if let Some(cap) = RE_STS.captures(&html) {
            if let Ok(n) = cap.get(1).map(|m| m.as_str()).unwrap_or("").parse::<u64>() {
                sts = n;
            }
        }
    }

    if let Some(html) = ytm_html_opt {
        if let Some(cap) = RE_API_KEY.captures(&html) {
            ytm_api_key = cap.get(1).map(|m| m.as_str().to_string()).unwrap_or_default();
        }
        if let Some(cap) = RE_YTM_CLIENT_VER.captures(&html) {
            if let Some(v) = cap.get(1).map(|m| m.as_str()) {
                if !v.is_empty() {
                    ytm_client_version = v.to_string();
                }
            }
        }
        if visitor_data.is_empty() {
            if let Some(cap) = RE_VISITOR_DATA_JSON.captures(&html) {
                visitor_data = cap.get(1).map(|m| m.as_str().to_string()).unwrap_or_default();
            }
        }
    }

    if visitor_data.is_empty() {
        if let Ok(res) = client
            .get("https://www.youtube.com/sw.js_data")
            .header("User-Agent", DEFAULT_CHROME_UA)
            .timeout(Duration::from_secs(5))
            .send()
            .await
        {
            if let Ok(text) = res.text().await {
                if let Some(cap) = RE_VISITOR_DATA_SW.captures(&text) {
                    visitor_data = cap.get(1).map(|m| m.as_str().to_string()).unwrap_or_default();
                }
            }
        }
    }

    if visitor_data.is_empty() {
        if let Ok(res) = client
            .get("https://m.youtube.com/")
            .header(
                "User-Agent",
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_3 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Mobile/15E148 Safari/604.1",
            )
            .timeout(Duration::from_secs(5))
            .send()
            .await
        {
            if let Ok(text) = res.text().await {
                if let Some(cap) = RE_VISITOR_DATA_JSON.captures(&text) {
                    visitor_data = cap.get(1).map(|m| m.as_str().to_string()).unwrap_or_default();
                }
            }
        }
    }

    if visitor_data.is_empty() {
        let vid_endpoint = if yt_api_key.is_empty() {
            "https://www.youtube.com/youtubei/v1/visitor_id?prettyPrint=false".to_string()
        } else {
            format!(
                "https://www.youtube.com/youtubei/v1/visitor_id?key={}&prettyPrint=false",
                urlencoding::encode(&yt_api_key)
            )
        };
        let vid_body = json!({
            "context": {
                "client": {
                    "clientName": "WEB",
                    "clientVersion": FALLBACK_YT_WEB_VER,
                    "hl": "en",
                    "gl": "US"
                }
            }
        });
        if let Ok(res) = client
            .post(&vid_endpoint)
            .header("Content-Type", "application/json")
            .header("User-Agent", DEFAULT_CHROME_UA)
            .timeout(Duration::from_secs(5))
            .json(&vid_body)
            .send()
            .await
        {
            if let Ok(val) = res.json::<Value>().await {
                if let Some(vd) = val
                    .pointer("/responseContext/visitorData")
                    .and_then(|v| v.as_str())
                {
                    if vd.len() >= 20 {
                        visitor_data = vd.to_string();
                    }
                }
            }
        }
    }

    let session = YtSession {
        visitor_data,
        yt_api_key,
        ytm_api_key,
        ytm_client_version,
        signature_timestamp: sts,
        fetched_at_ms: now_ms(),
    };
    *state.yt_session.write().await = Some(session.clone());
    session
}

async fn call_visionos_player(
    state: &Arc<AppState>,
    video_id: &str,
    force_refresh_session: bool,
) -> Result<Value, String> {
    let session = ensure_yt_session(state, force_refresh_session).await;
    let client = state.client().await;
    let body = json!({
        "context": {
            "client": {
                "clientName": "VISIONOS",
                "clientVersion": "1.02",
                "deviceMake": "Apple",
                "deviceModel": "RealityDevice17,1",
                "osName": "visionOS",
                "osVersion": "26.5.23O471",
                "hl": "en",
                "timeZone": "UTC",
                "utcOffsetMinutes": 0
            }
        },
        "videoId": video_id,
        "playbackContext": {
            "contentPlaybackContext": {
                "html5Preference": "HTML5_PREF_WANTS",
                "signatureTimestamp": session.signature_timestamp
            }
        },
        "contentCheckOk": true,
        "racyCheckOk": true
    });

    let endpoint = if session.yt_api_key.is_empty() {
        "https://www.youtube.com/youtubei/v1/player?prettyPrint=false".to_string()
    } else {
        format!(
            "https://www.youtube.com/youtubei/v1/player?key={}&prettyPrint=false",
            urlencoding::encode(&session.yt_api_key)
        )
    };

    let mut req = client
        .post(&endpoint)
        .header("Content-Type", "application/json")
        .header("User-Agent", VISIONOS_UA)
        .header("X-Youtube-Client-Name", "101")
        .header("X-Youtube-Client-Version", "1.02")
        .header("Origin", "https://www.youtube.com")
        .timeout(Duration::from_secs(8));

    if !session.visitor_data.is_empty() {
        req = req.header("X-Goog-Visitor-Id", &session.visitor_data);
    }

    let res = req.json(&body).send().await.map_err(|e| e.to_string())?;
    if !res.status().is_success() {
        return Err(format!("VISIONOS player HTTP {}", res.status()));
    }
    res.json::<Value>().await.map_err(|e| e.to_string())
}

async fn download_visionos_hls_m4a(
    state: &Arc<AppState>,
    hls_manifest_url: &str,
) -> Result<(Vec<u8>, f64, u32, String), String> {
    let client = state.client().await;
    let master = client
        .get(hls_manifest_url)
        .header("User-Agent", VISIONOS_UA)
        .timeout(Duration::from_secs(7))
        .send()
        .await
        .map_err(|e| format!("HLS master req: {}", e))?
        .text()
        .await
        .map_err(|e| format!("HLS master text: {}", e))?;

    let audio_lines: Vec<&str> = master
        .lines()
        .filter(|l| l.contains("TYPE=AUDIO") && l.contains("URI=\""))
        .collect();
    if audio_lines.is_empty() {
        return Err("No TYPE=AUDIO entries in HLS master".to_string());
    }
    let chosen_line = audio_lines
        .iter()
        .copied()
        .find(|l| l.contains("/itag/234/"))
        .or_else(|| audio_lines.iter().copied().find(|l| l.contains("/itag/233/")))
        .unwrap_or_else(|| audio_lines[audio_lines.len() - 1]);
    let chosen_itag = if chosen_line.contains("/itag/234/") {
        234u32
    } else {
        233u32
    };
    let sub_uri = RE_URI_ATTR
        .captures(chosen_line)
        .and_then(|c| c.get(1))
        .map(|m| m.as_str().to_string())
        .ok_or_else(|| "Missing URI in HLS audio line".to_string())?;

    let sub_text = client
        .get(&sub_uri)
        .header("User-Agent", VISIONOS_UA)
        .timeout(Duration::from_secs(7))
        .send()
        .await
        .map_err(|e| format!("HLS sub req: {}", e))?
        .text()
        .await
        .map_err(|e| format!("HLS sub text: {}", e))?;

    let seg_urls: Vec<String> = sub_text
        .lines()
        .map(|l| l.trim())
        .filter(|l| l.starts_with("http://") || l.starts_with("https://"))
        .map(|s| s.to_string())
        .collect();
    if seg_urls.is_empty() {
        return Err("HLS audio sub-playlist has zero segments".to_string());
    }

    let sem = Arc::new(tokio::sync::Semaphore::new(12));
    let mut handles = Vec::with_capacity(seg_urls.len());
    for (idx, seg_url) in seg_urls.iter().cloned().enumerate() {
        let cl = client.clone();
        let sem_c = sem.clone();
        handles.push(tokio::spawn(async move {
            let _permit = sem_c.acquire().await.ok()?;
            for attempt in 0..3 {
                if attempt > 0 {
                    let delay_ms = if attempt == 1 { 120 } else { 300 };
                    tokio::time::sleep(Duration::from_millis(delay_ms)).await;
                }
                if let Ok(r) = cl
                    .get(&seg_url)
                    .header("User-Agent", VISIONOS_UA)
                    .timeout(Duration::from_secs(8))
                    .send()
                    .await
                {
                    if r.status().is_success() {
                        if let Ok(b) = r.bytes().await {
                            if !b.is_empty() {
                                return Some((idx, b.to_vec()));
                            }
                        }
                    }
                }
            }
            None
        }));
    }

    let total_segs = seg_urls.len();
    let mut ordered: Vec<Option<Vec<u8>>> = vec![None; total_segs];
    let mut ok_count = 0usize;
    for h in handles {
        if let Ok(Some((idx, data))) = h.await {
            ordered[idx] = Some(data);
            ok_count += 1;
        }
    }
    if ok_count * 100 < total_segs * 95 {
        return Err(format!("HLS incomplete segments: {}/{}", ok_count, total_segs));
    }
    let seg_vecs: Vec<Vec<u8>> = ordered.into_iter().flatten().collect();
    let (m4a, dur) = crate::m4a_muxer::mux_adts_segments_to_m4a(&seg_vecs)?;
    Ok((m4a, dur, chosen_itag, sub_uri))
}

async fn download_adaptive_audio_to_bytes(
    state: &Arc<AppState>,
    url: &str,
    ua: &str,
    content_length: u64,
) -> Option<Vec<u8>> {
    if content_length == 0 || content_length > 40 * 1024 * 1024 {
        return None;
    }
    const CHUNK: u64 = 1024 * 1024;
    let mut ranges = Vec::new();
    let mut start = 0u64;
    while start < content_length {
        let end = (start + CHUNK - 1).min(content_length - 1);
        ranges.push((start, end));
        start = end + 1;
    }
    let client = state.client().await;
    let sem = Arc::new(tokio::sync::Semaphore::new(4));
    let mut handles = Vec::with_capacity(ranges.len());
    for (idx, (rs, re)) in ranges.into_iter().enumerate() {
        let cl = client.clone();
        let u = url.to_string();
        let ua_c = ua.to_string();
        let sem_c = sem.clone();
        handles.push(tokio::spawn(async move {
            let _permit = sem_c.acquire().await.ok()?;
            for attempt in 0..3 {
                if attempt > 0 {
                    let delay_ms = if attempt == 1 { 120 } else { 300 };
                    tokio::time::sleep(Duration::from_millis(delay_ms)).await;
                }
                if let Ok(r) = cl
                    .get(&u)
                    .header("User-Agent", &ua_c)
                    .header("Range", format!("bytes={}-{}", rs, re))
                    .timeout(Duration::from_secs(10))
                    .send()
                    .await
                {
                    if r.status().is_success() || r.status().as_u16() == 206 {
                        if let Ok(b) = r.bytes().await {
                            let expected = (re - rs + 1) as usize;
                            if b.len() == expected {
                                return Some((idx, b.to_vec()));
                            }
                        }
                    }
                }
            }
            None
        }));
    }
    let total_chunks = handles.len();
    let mut ordered: Vec<Option<Vec<u8>>> = vec![None; total_chunks];
    for h in handles {
        if let Ok(Some((idx, data))) = h.await {
            ordered[idx] = Some(data);
        }
    }
    let mut out = Vec::with_capacity(content_length as usize);
    for part in ordered {
        out.extend_from_slice(&part?);
    }
    if out.len() as u64 == content_length {
        Some(out)
    } else {
        None
    }
}

pub async fn resolve_visionos_audio(
    state: &Arc<AppState>,
    track: &TrackInput,
    video_id: &str,
    preferred_itag: Option<u32>,
    prefer_direct_adaptive: bool,
) -> Result<ResolvedStream, String> {
    let mut last_err = String::new();
    for attempt in 0..2 {
        let data = match call_visionos_player(state, video_id, attempt > 0).await {
            Ok(d) => d,
            Err(e) => {
                last_err = e;
                continue;
            }
        };
        let status = data
            .pointer("/playabilityStatus/status")
            .and_then(|v| v.as_str())
            .unwrap_or("");
        if status != "OK" {
            last_err = format!(
                "playability {}: {}",
                status,
                data.pointer("/playabilityStatus/reason")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
            );
            continue;
        }
        let author = data
            .pointer("/videoDetails/author")
            .and_then(|v| v.as_str())
            .unwrap_or("");
        let is_art = RE_TOPIC_SUFFIX.is_match(author)
            || data
                .pointer("/videoDetails/shortDescription")
                .and_then(|v| v.as_str())
                .is_some_and(|d| d.contains("Provided to YouTube by") && d.contains("Auto-generated by YouTube"));

        let hls_url_opt = data
            .pointer("/streamingData/hlsManifestUrl")
            .and_then(|v| v.as_str())
            .filter(|s| !s.is_empty())
            .map(|s| s.to_string());

        // PRIMARY: VISIONOS HLS itag 234 -> Pure-Rust multi-chunk Apple-compliant M4A
        if !prefer_direct_adaptive {
            if let Some(ref hls_url) = hls_url_opt {
                match download_visionos_hls_m4a(state, hls_url).await {
                    Ok((m4a_bytes, _dur_s, hls_itag, sub_uri)) => {
                        let content_len = m4a_bytes.len() as u64;
                        let expires_at = parse_expire_from_url(&sub_uri);
                        let _ = state
                            .set_assembled_audio(
                                track.id.clone(),
                                Bytes::from(m4a_bytes),
                                "audio/mp4".to_string(),
                                expires_at,
                            )
                            .await;
                        let mut headers = HashMap::new();
                        headers.insert("User-Agent".to_string(), VISIONOS_UA.to_string());
                        return Ok(ResolvedStream {
                            track: track.clone(),
                            url: sub_uri,
                            m3u8_url: Some(hls_url.clone()),
                            headers,
                            mime_type: "audio/mp4".to_string(),
                            expires_at,
                            content_length: Some(content_len),
                            video_id: Some(video_id.to_string()),
                            itag: Some(hls_itag),
                            is_art_track: is_art,
                            hls_segments: None,
                        });
                    }
                    Err(hls_err) => {
                        last_err = hls_err;
                    }
                }
            }
        }

        // TIER 2: Google native VISIONOS adaptiveFormats (itag 140/139 M4A downloaded directly to disk)
        let af = data
            .pointer("/streamingData/adaptiveFormats")
            .and_then(|v| v.as_array())
            .cloned()
            .unwrap_or_default();

        let pick = |target_itag: u32| {
            af.iter().find(|f| {
                f.get("itag").and_then(|v| v.as_u64()) == Some(target_itag as u64)
                    && f.get("url").and_then(|v| v.as_str()).is_some_and(|u| !u.is_empty())
            })
        };

        let chosen = if let Some(pref) = preferred_itag {
            pick(pref).or_else(|| pick(140)).or_else(|| pick(139)).or_else(|| pick(251))
        } else {
            pick(140).or_else(|| pick(139)).or_else(|| pick(251))
        }
        .or_else(|| {
            af.iter().find(|f| {
                f.get("mimeType")
                    .and_then(|v| v.as_str())
                    .is_some_and(|m| m.starts_with("audio/"))
                    && f.get("url").and_then(|v| v.as_str()).is_some_and(|u| !u.is_empty())
            })
        });

        if let Some(fmt) = chosen {
            let url = fmt.get("url").and_then(|v| v.as_str()).unwrap().to_string();
            let itag = fmt.get("itag").and_then(|v| v.as_u64()).map(|n| n as u32);
            let mime_raw = fmt.get("mimeType").and_then(|v| v.as_str()).unwrap_or("audio/mp4");
            let mime = if mime_raw.contains("webm") {
                "audio/webm"
            } else if mime_raw.contains("ogg") || mime_raw.contains("opus") {
                "audio/ogg"
            } else {
                "audio/mp4"
            };
            let content_length = fmt
                .get("contentLength")
                .and_then(|v| v.as_str().and_then(|s| s.parse::<u64>().ok()).or_else(|| v.as_u64()))
                .or_else(|| parse_clen_from_url(&url));
            let expires_at = parse_expire_from_url(&url);

            if mime == "audio/mp4" {
                if let Some(clen) = content_length {
                    if let Some(raw_m4a) =
                        download_adaptive_audio_to_bytes(state, &url, VISIONOS_UA, clen).await
                    {
                        let _ = state
                            .set_assembled_audio(
                                track.id.clone(),
                                Bytes::from(raw_m4a),
                                "audio/mp4".to_string(),
                                expires_at,
                            )
                            .await;
                    }
                }
            }

            let mut headers = HashMap::new();
            headers.insert("User-Agent".to_string(), VISIONOS_UA.to_string());

            return Ok(ResolvedStream {
                track: track.clone(),
                url,
                m3u8_url: hls_url_opt,
                headers,
                mime_type: mime.to_string(),
                expires_at,
                content_length,
                video_id: Some(video_id.to_string()),
                itag,
                is_art_track: is_art,
                hls_segments: None,
            });
        }
        if last_err.is_empty() {
            last_err = "VISIONOS returned no audio format".to_string();
        }
    }
    Err(last_err)
}

async fn yt_music_search_raw(state: &Arc<AppState>, query: &str, params: &str) -> Result<Value, String> {
    let session = ensure_yt_session(state, false).await;
    let client = state.client().await;
    let ver = if session.ytm_client_version.is_empty() {
        FALLBACK_YTM_VER
    } else {
        &session.ytm_client_version
    };
    let mut client_obj = json!({
        "clientName": "WEB_REMIX",
        "clientVersion": ver,
        "hl": "vi",
        "gl": "VN"
    });
    if !session.visitor_data.is_empty() {
        client_obj["visitorData"] = json!(session.visitor_data);
    }
    let body = json!({
        "context": { "client": client_obj },
        "query": query,
        "params": params
    });
    let endpoint = if session.ytm_api_key.is_empty() {
        "https://music.youtube.com/youtubei/v1/search?prettyPrint=false".to_string()
    } else {
        format!(
            "https://music.youtube.com/youtubei/v1/search?key={}&prettyPrint=false",
            urlencoding::encode(&session.ytm_api_key)
        )
    };
    let mut req = client
        .post(&endpoint)
        .header("Content-Type", "application/json")
        .header("User-Agent", DEFAULT_CHROME_UA)
        .header("Origin", "https://music.youtube.com")
        .header("Referer", "https://music.youtube.com/")
        .header("X-YouTube-Client-Name", "67")
        .header("X-YouTube-Client-Version", ver)
        .timeout(Duration::from_secs(6));
    if !session.visitor_data.is_empty() {
        req = req.header("X-Goog-Visitor-Id", &session.visitor_data);
    }
    let res = req.json(&body).send().await.map_err(|e| e.to_string())?;
    if !res.status().is_success() {
        return Err(format!("YTM search HTTP {}", res.status()));
    }
    let text = res.text().await.map_err(|e| e.to_string())?;
    if !text.trim_start().starts_with('{') {
        return Err("YTM search returned non-JSON".to_string());
    }
    serde_json::from_str::<Value>(&text).map_err(|e| e.to_string())
}

async fn yt_web_search_html_fallback(state: &Arc<AppState>, query: &str) -> Result<Value, String> {
    let client = state.client().await;
    let url = format!(
        "https://www.youtube.com/results?search_query={}&hl=vi&gl=VN",
        urlencoding::encode(query)
    );
    let res = client
        .get(&url)
        .header("User-Agent", DEFAULT_CHROME_UA)
        .header("Accept-Language", "vi-VN,vi;q=0.9,en;q=0.8")
        .timeout(Duration::from_secs(6))
        .send()
        .await
        .map_err(|e| e.to_string())?;
    if !res.status().is_success() {
        return Err(format!("YT results HTML HTTP {}", res.status()));
    }
    let html = res.text().await.map_err(|e| e.to_string())?;
    let cap = RE_YT_INITIAL_DATA
        .captures(&html)
        .ok_or_else(|| "ytInitialData not found".to_string())?;
    let json_str = cap.get(1).map(|m| m.as_str()).unwrap_or("");
    serde_json::from_str::<Value>(json_str).map_err(|e| e.to_string())
}

async fn yt_web_search_raw(state: &Arc<AppState>, query: &str, params: Option<&str>) -> Result<Value, String> {
    let session = ensure_yt_session(state, false).await;
    let client = state.client().await;
    let mut client_obj = json!({
        "clientName": "WEB",
        "clientVersion": FALLBACK_YT_WEB_VER,
        "hl": "vi",
        "gl": "VN"
    });
    if !session.visitor_data.is_empty() {
        client_obj["visitorData"] = json!(session.visitor_data);
    }
    let mut body = json!({
        "context": { "client": client_obj },
        "query": query
    });
    if let Some(p) = params {
        body["params"] = json!(p);
    }
    let endpoint = if session.yt_api_key.is_empty() {
        "https://www.youtube.com/youtubei/v1/search?prettyPrint=false".to_string()
    } else {
        format!(
            "https://www.youtube.com/youtubei/v1/search?key={}&prettyPrint=false",
            urlencoding::encode(&session.yt_api_key)
        )
    };
    let mut req = client
        .post(&endpoint)
        .header("Content-Type", "application/json")
        .header("User-Agent", DEFAULT_CHROME_UA)
        .header("Origin", "https://www.youtube.com")
        .header("Referer", "https://www.youtube.com/")
        .header("X-YouTube-Client-Name", "1")
        .header("X-YouTube-Client-Version", FALLBACK_YT_WEB_VER)
        .timeout(Duration::from_secs(6));
    if !session.visitor_data.is_empty() {
        req = req.header("X-Goog-Visitor-Id", &session.visitor_data);
    }
    if let Ok(res) = req.json(&body).send().await {
        if res.status().is_success() {
            if let Ok(text) = res.text().await {
                if text.trim_start().starts_with('{') {
                    if let Ok(val) = serde_json::from_str::<Value>(&text) {
                        return Ok(val);
                    }
                }
            }
        }
    }
    yt_web_search_html_fallback(state, query).await
}

fn collect_objects_by_key<'a>(val: &'a Value, target_key: &str, out: &mut Vec<&'a Value>) {
    match val {
        Value::Object(map) => {
            if let Some(v) = map.get(target_key) {
                out.push(v);
            }
            for (_, v) in map {
                collect_objects_by_key(v, target_key, out);
            }
        }
        Value::Array(arr) => {
            for item in arr {
                collect_objects_by_key(item, target_key, out);
            }
        }
        _ => {}
    }
}

fn parse_ytm_song_items(root: &Value, limit: usize) -> Vec<SearchCandidate> {
    let mut items = Vec::new();
    collect_objects_by_key(root, "musicResponsiveListItemRenderer", &mut items);
    let mut out = Vec::new();

    for (idx, item) in items.into_iter().take(limit).enumerate() {
        let vid = item
            .pointer("/playlistItemData/videoId")
            .or_else(|| item.pointer("/overlay/musicItemThumbnailOverlayRenderer/content/musicPlayButtonRenderer/playNavigationEndpoint/watchEndpoint/videoId"))
            .and_then(|v| v.as_str())
            .unwrap_or("");
        if vid.is_empty() {
            continue;
        }
        let flex = item
            .get("flexColumns")
            .and_then(|v| v.as_array())
            .cloned()
            .unwrap_or_default();
        let title = flex
            .first()
            .and_then(|c| c.pointer("/musicResponsiveListItemFlexColumnRenderer/text"))
            .map(|t| json_text(Some(t)))
            .unwrap_or_default();
        if title.is_empty() {
            continue;
        }

        let subtitle_runs = flex
            .get(1)
            .and_then(|c| c.pointer("/musicResponsiveListItemFlexColumnRenderer/text/runs"))
            .and_then(|v| v.as_array())
            .cloned()
            .unwrap_or_default();

        let mut artists = Vec::new();
        let mut album = String::new();
        let mut duration = 0u64;
        let mut plays = 0u64;

        for run in &subtitle_runs {
            let text = run.get("text").and_then(|v| v.as_str()).unwrap_or("").trim();
            if text.is_empty() || text == "•" || text == "Bài hát" || text == "Song" {
                continue;
            }
            let page_type = run
                .pointer("/navigationEndpoint/browseEndpoint/browseEndpointContextSupportedConfigs/browseEndpointContextMusicConfig/pageType")
                .and_then(|v| v.as_str())
                .unwrap_or("");
            if page_type.contains("ARTIST") {
                artists.push(text.to_string());
            } else if page_type.contains("ALBUM") {
                album = text.to_string();
            } else if text.contains(':') && text.chars().all(|c| c.is_ascii_digit() || c == ':') {
                duration = parse_duration_text(text);
            } else if text.to_lowercase().contains("lượt phát")
                || text.to_lowercase().contains("plays")
                || text.to_lowercase().contains("lượt nghe")
                || text.to_lowercase().contains("lượt xem")
                || text.to_lowercase().contains("views")
            {
                plays = parse_view_count_text(text);
            } else if artists.is_empty() {
                artists.push(text.to_string());
            }
        }

        // Fallback plays in col 2 (e.g. "112 Tr lượt phát")
        if plays == 0 {
            if let Some(col2) = flex.get(2) {
                let t2 = json_text(col2.pointer("/musicResponsiveListItemFlexColumnRenderer/text"));
                if !t2.is_empty() {
                    plays = parse_view_count_text(&t2);
                }
            }
        }

        let artist_str = if artists.is_empty() {
            "Unknown Artist".to_string()
        } else {
            artists.join(", ")
        };
        let thumb = pick_best_thumb(
            item.pointer("/thumbnail/musicThumbnailRenderer/thumbnail/thumbnails"),
        );

        out.push(SearchCandidate {
            id: format!("yt-{}", vid),
            video_id: vid.to_string(),
            title,
            artist: artist_str.clone(),
            album: if album.is_empty() { "Single".to_string() } else { album },
            artwork_url: thumb,
            duration: if duration > 0 { duration } else { 210 },
            plays: if plays > 0 { plays } else { 250_000 },
            channel_name: artist_str,
            is_official: true,
            is_art_track: true,
            is_ytm_song: true,
            source_rank: idx,
        });
    }
    out
}

fn has_official_artist_badge(video_renderer: &Value, channel_name: &str) -> bool {
    if RE_TOPIC_SUFFIX.is_match(channel_name)
        || channel_name.to_lowercase().ends_with("vevo")
    {
        return true;
    }
    if let Some(badges) = video_renderer.get("ownerBadges").and_then(|v| v.as_array()) {
        for b in badges {
            let style = b
                .pointer("/metadataBadgeRenderer/style")
                .and_then(|v| v.as_str())
                .unwrap_or("");
            let tooltip = b
                .pointer("/metadataBadgeRenderer/tooltip")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_lowercase();
            let icon = b
                .pointer("/metadataBadgeRenderer/icon/iconType")
                .and_then(|v| v.as_str())
                .unwrap_or("");
            if style.contains("VERIFIED_ARTIST")
                || icon.contains("OFFICIAL_ARTIST")
                || tooltip.contains("official artist")
                || tooltip.contains("nghệ sĩ chính thức")
            {
                return true;
            }
        }
    }
    false
}

fn parse_yt_video_items(root: &Value, limit: usize, allow_long: bool) -> Vec<SearchCandidate> {
    let mut renderers = Vec::new();
    collect_objects_by_key(root, "videoRenderer", &mut renderers);
    let mut out = Vec::new();

    for (idx, v) in renderers.into_iter().take(limit).enumerate() {
        let vid = v.get("videoId").and_then(|x| x.as_str()).unwrap_or("");
        if vid.is_empty() {
            continue;
        }
        let title = json_text(v.get("title"));
        if title.is_empty() {
            continue;
        }
        let dur_text = json_text(v.get("lengthText"));
        let dur = parse_duration_text(&dur_text);
        if dur > 0 && dur < 30 {
            continue;
        }
        if !allow_long && dur > 600 {
            continue;
        }
        let raw_channel = json_text(v.get("ownerText"));
        let is_art_track = RE_TOPIC_SUFFIX.is_match(&raw_channel);
        let is_official = has_official_artist_badge(v, &raw_channel);
        let artist = clean_channel_name(&raw_channel);
        let views_text = json_text(v.get("shortViewCountText"))
            .chars()
            .collect::<String>();
        let views = if !views_text.is_empty() {
            parse_view_count_text(&views_text)
        } else {
            parse_view_count_text(&json_text(v.get("viewCountText")))
        };
        let thumb = pick_best_thumb(v.pointer("/thumbnail/thumbnails"));
        let final_thumb = if thumb.is_empty() {
            format!("https://i.ytimg.com/vi/{}/hqdefault.jpg", vid)
        } else {
            thumb
        };

        out.push(SearchCandidate {
            id: format!("yt-{}", vid),
            video_id: vid.to_string(),
            title: title.clone(),
            artist: if artist.is_empty() { "YouTube".to_string() } else { artist },
            album: title,
            artwork_url: final_thumb,
            duration: if dur > 0 { dur } else { 210 },
            plays: views,
            channel_name: raw_channel,
            is_official,
            is_art_track,
            is_ytm_song: false,
            source_rank: idx,
        });
    }
    out
}

pub async fn search_yt_tracks(state: &Arc<AppState>, query: &str) -> Vec<RelatedTrack> {
    let trimmed = query.trim();
    if trimmed.is_empty() {
        return Vec::new();
    }
    let ql = trimmed.to_lowercase();
    let allow_long = ql.contains("1 hour") || ql.contains("1 giờ") || ql.contains("nonstop") || ql.contains("mix");

    let (ytm_res, yt_res) = tokio::join!(
        yt_music_search_raw(state, trimmed, "EgWKAQIIAWoMEAMQBBAJEAoQBRAV"),
        yt_web_search_raw(state, trimmed, Some("EgIQAQ%3D%3D"))
    );

    let mut candidates = Vec::new();
    if let Ok(ytm_json) = ytm_res {
        candidates.extend(parse_ytm_song_items(&ytm_json, 18));
    }
    if let Ok(yt_json) = yt_res {
        candidates.extend(parse_yt_video_items(&yt_json, 18, allow_long));
    }

    rank_search_candidates(candidates, trimmed)
}

fn track_meta_cache_key(track: &TrackInput) -> String {
    let prefix = if track.id.starts_with("sc-") || track.source.as_deref() == Some("soundcloud") {
        "sc"
    } else {
        "yt"
    };
    format!("{}::{}::{}", prefix, normalize_str(&track.title), normalize_str(&track.artist))
}

pub async fn find_audio_video_id(state: &Arc<AppState>, track: &TrackInput) -> Result<(String, bool), String> {
    if track.id.starts_with("yt-") {
        let vid = track.id[3..].to_string();
        let is_art = state
            .video_id_cache
            .read()
            .await
            .get(&track.id)
            .map(|e| e.is_art_track)
            .unwrap_or(false);
        return Ok((vid, is_art));
    }

    let mk = track_meta_cache_key(track);
    {
        let cache = state.video_id_cache.read().await;
        let now = now_ms();
        for key in [track.id.as_str(), mk.as_str()] {
            if let Some(entry) = cache.get(key) {
                if now - entry.updated_at < crate::state::VIDEO_ID_CACHE_TTL_MS {
                    return Ok((entry.video_id.clone(), entry.is_art_track));
                }
            }
        }
    }

    let primary_artist = primary_artist_of(&track.artist);
    let q_primary = format!("{} {}", track.title, primary_artist).trim().to_string();
    let q_official = format!("{} official audio", q_primary);
    let (ytm_res, yt_res) = tokio::join!(
        yt_music_search_raw(state, &q_primary, "EgWKAQIIAWoMEAMQBBAJEAoQBRAV"),
        yt_web_search_raw(state, &q_official, Some("EgIQAQ%3D%3D"))
    );

    let mut cands = Vec::new();
    if let Ok(j) = ytm_res {
        cands.extend(parse_ytm_song_items(&j, 10));
    }
    if let Ok(j) = yt_res {
        cands.extend(parse_yt_video_items(&j, 10, false));
    }

    let target_title_comp = compact_str(&extract_core_title(&track.title, &track.artist));
    let target_artist_comp = compact_str(&primary_artist);
    let req_dur = track.duration.unwrap_or(0.0).round() as i64;
    let orig_lower = track.title.to_lowercase();

    let mut best: Option<(i64, String, bool)> = None;
    for c in cands {
        let mut sc: i64 = 0;
        let c_title_comp = compact_str(&extract_core_title(&c.title, &c.artist));
        let c_artist_comp = compact_str(&format!("{} {}", c.artist, c.channel_name));

        if !target_artist_comp.is_empty() && c_artist_comp.contains(&target_artist_comp) {
            sc += 55;
        } else {
            sc -= 45;
        }
        if !target_title_comp.is_empty() && c_title_comp == target_title_comp {
            sc += 50;
        } else if !target_title_comp.is_empty()
            && (c_title_comp.contains(&target_title_comp) || target_title_comp.contains(&c_title_comp))
        {
            sc += 35;
        }
        if c.is_official {
            sc += 60;
        }
        if c.is_ytm_song {
            sc += 25;
        }
        if is_variant_title(&c.title.to_lowercase(), &orig_lower) {
            sc -= 100;
        }
        if req_dur > 0 && c.duration > 0 {
            let diff = (c.duration as i64 - req_dur).abs();
            if diff <= 5 {
                sc += 25;
            } else if diff <= 15 {
                sc += 15;
            } else if diff > 45 {
                sc -= 30;
            }
        }
        if best.as_ref().is_none_or(|(bs, _, _)| sc > *bs) {
            best = Some((sc, c.video_id, c.is_art_track));
        }
    }

    let (_, winner_id, is_art) = best.ok_or_else(|| format!("No YouTube match for \"{}\"", track.title))?;
    let entry = VideoIdCacheEntry {
        video_id: winner_id.clone(),
        is_art_track: is_art,
        updated_at: now_ms(),
    };
    {
        let mut cache = state.video_id_cache.write().await;
        cache.insert(track.id.clone(), entry.clone());
        if mk.len() > 5 {
            cache.insert(mk, entry);
        }
    }
    state.save_video_id_cache().await;
    Ok((winner_id, is_art))
}

async fn build_stream_meta_from_cache(state: &Arc<AppState>, track_id: &str) -> Option<StreamMetadata> {
    let cache_dir = state.cache_dir.clone();
    let tid = track_id.to_string();
    let disk_hit = tokio::task::spawn_blocking(move || disk_cache::get(&cache_dir, &tid))
        .await
        .ok()
        .flatten();
    if state.get_assembled_audio(track_id).await.is_some() {
        return Some(StreamMetadata {
            stream_url: state.stream_url_for(track_id),
            upstream_url: String::new(),
            m3u8_url: None,
            headers: HashMap::new(),
            mime_type: "audio/mp4".to_string(),
            expires_at: now_ms() + crate::state::CACHE_TTL_MS,
            source: "ram_cache".to_string(),
            local_file_path: disk_hit.map(|(p, _, _)| p.to_string_lossy().into_owned()),
        });
    }
    if let Some((path, ct, _)) = disk_hit {
        return Some(StreamMetadata {
            stream_url: state.stream_url_for(track_id),
            upstream_url: String::new(),
            m3u8_url: None,
            headers: HashMap::new(),
            mime_type: ct,
            expires_at: now_ms() + crate::state::CACHE_TTL_MS,
            source: "disk_cache".to_string(),
            local_file_path: Some(path.to_string_lossy().into_owned()),
        });
    }
    let cache = state.stream_cache.read().await;
    let c = cache.get(track_id)?;
    if c.expires_at > now_ms() + 60_000 {
        return Some(StreamMetadata {
            stream_url: state.stream_url_for(track_id),
            upstream_url: c.url.clone(),
            m3u8_url: c.m3u8_url.clone(),
            headers: c.headers.clone(),
            mime_type: c.mime_type.clone(),
            expires_at: c.expires_at,
            source: "stream_cache".to_string(),
            local_file_path: None,
        });
    }
    None
}

pub async fn resolve_audio_stream_meta(
    state: &Arc<AppState>,
    track: &TrackInput,
    prefer_direct_adaptive: bool,
) -> Result<StreamMetadata, String> {
    if !track.title.is_empty() {
        state.track_meta_map.write().await.insert(track.id.clone(), track.clone());
    }

    // Fast path: RAM LRU -> Disk LRU -> valid metadata cache (0ms!)
    if !prefer_direct_adaptive {
        if let Some(meta) = build_stream_meta_from_cache(state, &track.id).await {
            return Ok(meta);
        }
    }

    // In-flight request deduplication (preload + play click share 1 single resolution)
    let wait_notify = {
        let mut inflight = state.in_flight_streams.write().await;
        if let Some(existing) = inflight.get(&track.id) {
            Some(existing.clone())
        } else {
            let n = Arc::new(tokio::sync::Notify::new());
            inflight.insert(track.id.clone(), n);
            None
        }
    };
    if let Some(notify) = wait_notify {
        let _ = tokio::time::timeout(Duration::from_secs(12), notify.notified()).await;
        if !prefer_direct_adaptive {
            if let Some(meta) = build_stream_meta_from_cache(state, &track.id).await {
                return Ok(meta);
            }
        }
    }

    let result = async {
        let mut resolved_source = if prefer_direct_adaptive {
            "visionos_direct_adaptive".to_string()
        } else {
            "visionos_hls".to_string()
        };
        let resolved = if track.id.starts_with("sc-") || track.source.as_deref() == Some("soundcloud") {
            resolved_source = "soundcloud".to_string();
            soundcloud::resolve_stream(state, track).await?
        } else {
            let (vid, is_art) = find_audio_video_id(state, track).await?;
            match resolve_visionos_audio(state, track, &vid, None, prefer_direct_adaptive).await {
                Ok(mut r) => {
                    if prefer_direct_adaptive {
                        resolved_source = "visionos_direct_adaptive".to_string();
                    } else if r.m3u8_url.is_none() {
                        resolved_source = "visionos_adaptive".to_string();
                    }
                    if is_art {
                        r.is_art_track = true;
                    }
                    r
                }
                Err(vis_err) => {
                    let mut alt_resolved: Option<ResolvedStream> = None;
                    if vis_err.contains("UNPLAYABLE") || vis_err.contains("ERROR") || vis_err.contains("not available") {
                        let q_alt = format!(
                            "{} {} official",
                            extract_core_title(&track.title, &track.artist),
                            primary_artist_of(&track.artist)
                        );
                        if let Ok(j) = yt_web_search_raw(state, q_alt.trim(), Some("EgIQAQ%3D%3D")).await {
                            let mut alt_cands = parse_yt_video_items(&j, 8, false);
                            let target_t = compact_str(&extract_core_title(&track.title, &track.artist));
                            let target_a = compact_str(&primary_artist_of(&track.artist));
                            alt_cands.retain(|c| {
                                c.video_id != vid
                                    && !is_variant_title(&c.title.to_lowercase(), &track.title.to_lowercase())
                                    && (target_t.is_empty() || compact_str(&c.title).contains(&target_t))
                                    && (target_a.is_empty()
                                        || compact_str(&format!("{} {} {}", c.title, c.artist, c.channel_name))
                                            .contains(&target_a))
                            });
                            alt_cands.sort_by_key(|c| (!c.is_official, std::cmp::Reverse(c.plays)));
                            for alt in alt_cands.into_iter().take(2) {
                                if let Ok(mut r) = resolve_visionos_audio(
                                    state,
                                    track,
                                    &alt.video_id,
                                    None,
                                    prefer_direct_adaptive,
                                )
                                .await
                                {
                                    r.is_art_track = false;
                                    resolved_source = "visionos_alt_official".to_string();
                                    alt_resolved = Some(r);
                                    break;
                                }
                            }
                        }
                    }

                    if let Some(r) = alt_resolved {
                        r
                    } else if state.backup_enabled() {
                        resolved_source = "soundcloud_backup".to_string();
                        soundcloud::resolve_stream(state, track)
                            .await
                            .map_err(|sc_err| format!("VISIONOS={} | SC={}", vis_err, sc_err))?
                    } else {
                        return Err(format!("VISIONOS={}", vis_err));
                    }
                }
            }
        };

        let cdir = state.cache_dir.clone();
        let tid_key = track.id.clone();
        let local_file_path = tokio::task::spawn_blocking(move || disk_cache::get(&cdir, &tid_key))
            .await
            .ok()
            .flatten()
            .map(|(p, _, _)| p.to_string_lossy().into_owned());

        let meta = StreamMetadata {
            stream_url: state.stream_url_for(&track.id),
            upstream_url: resolved.url.clone(),
            m3u8_url: resolved.m3u8_url.clone(),
            headers: resolved.headers.clone(),
            mime_type: resolved.mime_type.clone(),
            expires_at: resolved.expires_at,
            source: resolved_source,
            local_file_path,
        };

        if let Some(ref vid) = resolved.video_id {
            let mut cache = state.video_id_cache.write().await;
            if let Some(e) = cache.get_mut(&track.id) {
                e.is_art_track = resolved.is_art_track;
            } else if track.id.starts_with("yt-") {
                cache.insert(
                    track.id.clone(),
                    VideoIdCacheEntry {
                        video_id: vid.clone(),
                        is_art_track: resolved.is_art_track,
                        updated_at: now_ms(),
                    },
                );
            }
        }

        state.stream_cache.write().await.insert(track.id.clone(), resolved);
        Ok(meta)
    }
    .await;

    if let Some(n) = state.in_flight_streams.write().await.remove(&track.id) {
        n.notify_waiters();
    }
    result
}

pub async fn get_related_queue(
    state: &Arc<AppState>,
    track: &TrackInput,
    options: Option<RelatedQueueOptions>,
) -> Vec<RelatedTrack> {
    let opts = options.unwrap_or_default();
    let target_size = opts.target_size.unwrap_or(18).max(5);
    let current_norm = compact_str(&track.title);
    let current_artist = primary_artist_of(&track.artist).to_lowercase();
    let target_lang = detect_language(&track.title, &track.artist, track.genre.as_deref());

    let mut excluded_ids: HashSet<String> = opts.exclude_ids.unwrap_or_default().into_iter().collect();
    excluded_ids.insert(track.id.clone());
    if track.id.starts_with("yt-") {
        excluded_ids.insert(track.id[3..].to_string());
    }
    let mut excluded_titles: HashSet<String> = opts
        .exclude_titles
        .unwrap_or_default()
        .into_iter()
        .map(|t| compact_str(&t))
        .filter(|s| !s.is_empty())
        .collect();
    if !current_norm.is_empty() {
        excluded_titles.insert(current_norm);
    }

    let mut results = Vec::new();
    let mut artist_counts: HashMap<String, usize> = HashMap::new();
    let client = state.client().await;

    if let Ok((vid, _)) = find_audio_video_id(state, track).await {
        excluded_ids.insert(format!("yt-{}", vid));
        let session = ensure_yt_session(state, false).await;
        let ver = if session.ytm_client_version.is_empty() {
            FALLBACK_YTM_VER
        } else {
            &session.ytm_client_version
        };
        let mut client_obj = json!({
            "clientName": "WEB_REMIX",
            "clientVersion": ver,
            "hl": "vi",
            "gl": "VN"
        });
        if !session.visitor_data.is_empty() {
            client_obj["visitorData"] = json!(session.visitor_data);
        }
        let body = json!({
            "context": { "client": client_obj },
            "videoId": vid,
            "playlistId": format!("RDAMVM{}", vid),
            "isAudioOnly": true
        });
        let next_url = if session.ytm_api_key.is_empty() {
            "https://music.youtube.com/youtubei/v1/next?prettyPrint=false".to_string()
        } else {
            format!(
                "https://music.youtube.com/youtubei/v1/next?key={}&prettyPrint=false",
                urlencoding::encode(&session.ytm_api_key)
            )
        };
        let mut req = client
            .post(&next_url)
            .header("Content-Type", "application/json")
            .header("User-Agent", DEFAULT_CHROME_UA)
            .header("Origin", "https://music.youtube.com")
            .header("Referer", "https://music.youtube.com/")
            .header("X-YouTube-Client-Name", "67")
            .header("X-YouTube-Client-Version", ver)
            .timeout(Duration::from_secs(6));
        if !session.visitor_data.is_empty() {
            req = req.header("X-Goog-Visitor-Id", &session.visitor_data);
        }
        if let Ok(res) = req.json(&body).send().await {
            if let Ok(json_val) = res.json::<Value>().await {
                let mut panels = Vec::new();
                collect_objects_by_key(&json_val, "playlistPanelVideoRenderer", &mut panels);
                for item in panels {
                    let rvid = item.get("videoId").and_then(|v| v.as_str()).unwrap_or("");
                    if rvid.is_empty() || rvid == vid {
                        continue;
                    }
                    let full_id = format!("yt-{}", rvid);
                    let title = json_text(item.get("title"));
                    let tnorm = compact_str(&title);
                    if title.is_empty()
                        || tnorm.is_empty()
                        || excluded_ids.contains(&full_id)
                        || excluded_ids.contains(rvid)
                        || excluded_titles.contains(&tnorm)
                    {
                        continue;
                    }
                    if is_variant_title(&title.to_lowercase(), "") {
                        continue;
                    }
                    let dur = parse_duration_text(&json_text(item.get("lengthText")));
                    if dur > 480 || (dur > 0 && dur < 30) {
                        continue;
                    }
                    let artist = json_text(item.get("shortBylineText"))
                        .split('•')
                        .next()
                        .unwrap_or("Unknown")
                        .trim()
                        .to_string();
                    let a_key = primary_artist_of(&artist).to_lowercase();
                    let cnt = artist_counts.get(&a_key).copied().unwrap_or(0);
                    let cap = if a_key == current_artist { 1 } else { 2 };
                    if cnt >= cap {
                        continue;
                    }
                    let cand_lang = detect_language(&title, &artist, None);
                    if target_lang == "vi" && matches!(cand_lang, "ko" | "ja" | "zh") {
                        continue;
                    }
                    if target_lang == "en" && cand_lang != "en" {
                        continue;
                    }

                    excluded_ids.insert(full_id.clone());
                    excluded_titles.insert(tnorm);
                    *artist_counts.entry(a_key).or_insert(0) += 1;
                    results.push(RelatedTrack {
                        id: full_id,
                        title: title.clone(),
                        artist,
                        album: title,
                        artwork_url: pick_best_thumb(item.pointer("/thumbnail/thumbnails")),
                        duration: if dur > 0 { dur } else { 210 },
                        genre: track.genre.clone(),
                        plays: None,
                        source: Some("youtube".to_string()),
                        permalink_url: None,
                        is_official: Some(true),
                        is_art_track: Some(true),
                        channel_name: None,
                    });
                    if results.len() >= target_size {
                        break;
                    }
                }
            }
        }
    }

    if results.len() < 8 {
        let q = match target_lang {
            "vi" => format!("{} V-Pop mix", primary_artist_of(&track.artist)),
            "ko" => "K-Pop hits mix".to_string(),
            "ja" => "J-Pop hits mix".to_string(),
            "zh" => "Mandopop hits mix".to_string(),
            _ => format!("{} Pop hits", primary_artist_of(&track.artist)),
        };
        if let Ok(ytm_json) = yt_music_search_raw(state, &q, "EgWKAQIIAWoMEAMQBBAJEAoQBRAV").await {
            for c in parse_ytm_song_items(&ytm_json, 20) {
                let tn = compact_str(&c.title);
                if excluded_ids.contains(&c.id) || excluded_titles.contains(&tn) {
                    continue;
                }
                excluded_ids.insert(c.id.clone());
                excluded_titles.insert(tn);
                results.push(RelatedTrack {
                    id: c.id,
                    title: c.title,
                    artist: c.artist,
                    album: c.album,
                    artwork_url: c.artwork_url,
                    duration: c.duration,
                    genre: track.genre.clone(),
                    plays: Some(c.plays),
                    source: Some("youtube".to_string()),
                    permalink_url: None,
                    is_official: Some(true),
                    is_art_track: Some(true),
                    channel_name: None,
                });
                if results.len() >= target_size {
                    break;
                }
            }
        }
    }

    results
}

pub async fn get_track_details(state: &Arc<AppState>, track: &TrackInput) -> TrackDetailsResult {
    if let Some(cached) = state.track_details_cache.read().await.get(&track.id) {
        return cached.clone();
    }

    let vid_opt = {
        state
            .stream_cache
            .read()
            .await
            .get(&track.id)
            .and_then(|c| c.video_id.clone())
    };
    let vid = match vid_opt {
        Some(v) => Some(v),
        None => find_audio_video_id(state, track).await.ok().map(|(v, _)| v),
    };

    let mut result = TrackDetailsResult {
        artist_name: track.artist.clone(),
        artist_banner: String::new(),
        subscriber_count: String::new(),
        publish_date: String::new(),
        view_count: 0,
        like_count: None,
        description: String::new(),
    };

    if let Some(video_id) = vid {
        if let Ok(player) = call_visionos_player(state, &video_id, false).await {
            if let Some(vd) = player.get("videoDetails") {
                if let Some(vc) = vd.get("viewCount").and_then(|v| v.as_str()).and_then(|s| s.parse::<u64>().ok()) {
                    result.view_count = vc;
                }
                if let Some(desc) = vd.get("shortDescription").and_then(|v| v.as_str()) {
                    result.description = desc.to_string();
                }
                if let Some(author) = vd.get("author").and_then(|v| v.as_str()) {
                    let clean = clean_channel_name(author);
                    if !clean.is_empty() {
                        result.artist_name = clean;
                    }
                }
            }
            if let Some(pd) = player.pointer("/microformat/playerMicroformatRenderer/publishDate").and_then(|v| v.as_str()) {
                result.publish_date = pd.to_string();
            }
            if let Some(lc) = player.pointer("/microformat/playerMicroformatRenderer/likeCount").and_then(|v| v.as_str()).and_then(|s| s.parse::<u64>().ok()) {
                result.like_count = Some(lc);
            }
        }
    }

    // Fetch verified artist avatar from YTM artist search
    let primary = primary_artist_of(&track.artist);
    if let Ok(j) = yt_music_search_raw(state, &primary, "EgWKAQIgAWoMEAMQBBAJEAoQBRAV").await {
        let mut items = Vec::new();
        collect_objects_by_key(&j, "musicResponsiveListItemRenderer", &mut items);
        if let Some(first) = items.first() {
            let thumb = pick_best_thumb(first.pointer("/thumbnail/musicThumbnailRenderer/thumbnail/thumbnails"));
            if !thumb.is_empty() {
                result.artist_banner = thumb;
            }
            let flex = first.get("flexColumns").and_then(|v| v.as_array());
            if let Some(cols) = flex {
                let name = cols
                    .first()
                    .map(|c| json_text(c.pointer("/musicResponsiveListItemFlexColumnRenderer/text")))
                    .unwrap_or_default();
                if !name.is_empty() {
                    result.artist_name = name;
                }
                let sub = cols
                    .get(1)
                    .map(|c| json_text(c.pointer("/musicResponsiveListItemFlexColumnRenderer/text")))
                    .unwrap_or_default();
                if !sub.is_empty() {
                    result.subscriber_count = sub;
                }
            }
        }
    }

    state.track_details_cache.write().await.insert(track.id.clone(), result.clone());
    result
}

pub async fn get_home_charts(state: &Arc<AppState>) -> HomeChartsResult {
    if let Some((ts, ref cached)) = *state.home_charts_cache.read().await {
        if now_ms() - ts < 30 * 60 * 1000 {
            return cached.clone();
        }
    }

    let client = state.client().await;
    let session = ensure_yt_session(state, false).await;
    let fetch_playlist = async {
        let mut client_obj = json!({
            "clientName": "WEB",
            "clientVersion": FALLBACK_YT_WEB_VER,
            "hl": "vi",
            "gl": "VN"
        });
        if !session.visitor_data.is_empty() {
            client_obj["visitorData"] = json!(session.visitor_data);
        }
        let body = json!({
            "context": { "client": client_obj },
            "browseId": format!("VL{}", TRENDING_VPOP_PLAYLIST_ID)
        });
        let browse_url = if session.yt_api_key.is_empty() {
            "https://www.youtube.com/youtubei/v1/browse?prettyPrint=false".to_string()
        } else {
            format!(
                "https://www.youtube.com/youtubei/v1/browse?key={}&prettyPrint=false",
                urlencoding::encode(&session.yt_api_key)
            )
        };
        let mut req = client
            .post(&browse_url)
            .header("Content-Type", "application/json")
            .header("User-Agent", DEFAULT_CHROME_UA)
            .header("Origin", "https://www.youtube.com")
            .header("X-YouTube-Client-Name", "1")
            .header("X-YouTube-Client-Version", FALLBACK_YT_WEB_VER)
            .timeout(Duration::from_secs(7));
        if !session.visitor_data.is_empty() {
            req = req.header("X-Goog-Visitor-Id", &session.visitor_data);
        }
        let mut tracks = Vec::new();
        if let Ok(res) = req.json(&body).send().await {
            if let Ok(j) = res.json::<Value>().await {
                let mut rows = Vec::new();
                collect_objects_by_key(&j, "playlistVideoRenderer", &mut rows);
                for v in rows.into_iter().take(40) {
                    let vid = v.get("videoId").and_then(|x| x.as_str()).unwrap_or("");
                    let title = json_text(v.get("title"));
                    if vid.is_empty() || title.is_empty() {
                        continue;
                    }
                    let author = clean_channel_name(&json_text(v.get("shortBylineText")));
                    let dur = v
                        .get("lengthSeconds")
                        .and_then(|x| x.as_str().and_then(|s| s.parse::<u64>().ok()))
                        .unwrap_or(210);
                    tracks.push(RelatedTrack {
                        id: format!("yt-{}", vid),
                        title,
                        artist: if author.is_empty() { "Nghệ sĩ Việt Nam".into() } else { author },
                        album: "Trending V-Pop".into(),
                        artwork_url: pick_best_thumb(v.pointer("/thumbnail/thumbnails")),
                        duration: dur,
                        genre: Some("V-Pop".into()),
                        plays: None,
                        source: Some("youtube".into()),
                        permalink_url: None,
                        is_official: Some(true),
                        is_art_track: Some(false),
                        channel_name: None,
                    });
                }
            }
        }
        tracks
    };

    let (vn_pl, vn_fb, us_raw) = tokio::join!(
        fetch_playlist,
        yt_music_search_raw(state, "Top 50 Nhạc Việt Thịnh Hành", "EgWKAQIIAWoMEAMQBBAJEAoQBRAV"),
        yt_music_search_raw(state, "Top 100 Pop Hits US UK", "EgWKAQIIAWoMEAMQBBAJEAoQBRAV")
    );

    let mut vn_tracks = vn_pl;
    if vn_tracks.is_empty() {
        if let Ok(j) = vn_fb {
            vn_tracks = parse_ytm_song_items(&j, 25)
                .into_iter()
                .filter(|c| detect_language(&c.title, &c.artist, None) == "vi")
                .map(|c| RelatedTrack {
                    id: c.id,
                    title: c.title,
                    artist: c.artist,
                    album: c.album,
                    artwork_url: c.artwork_url,
                    duration: c.duration,
                    genre: Some("V-Pop".into()),
                    plays: Some(c.plays),
                    source: Some("youtube".into()),
                    permalink_url: None,
                    is_official: Some(true),
                    is_art_track: Some(true),
                    channel_name: None,
                })
                .collect();
        }
    }

    let us_tracks = us_raw
        .ok()
        .map(|j| {
            parse_ytm_song_items(&j, 20)
                .into_iter()
                .filter(|c| detect_language(&c.title, &c.artist, None) == "en")
                .take(15)
                .map(|c| RelatedTrack {
                    id: c.id,
                    title: c.title,
                    artist: c.artist,
                    album: c.album,
                    artwork_url: c.artwork_url,
                    duration: c.duration,
                    genre: Some("Pop".into()),
                    plays: Some(c.plays),
                    source: Some("youtube".into()),
                    permalink_url: None,
                    is_official: Some(true),
                    is_art_track: Some(true),
                    channel_name: None,
                })
                .collect()
        })
        .unwrap_or_default();

    let result = HomeChartsResult { vn_tracks, us_tracks };
    if !result.vn_tracks.is_empty() || !result.us_tracks.is_empty() {
        *state.home_charts_cache.write().await = Some((now_ms(), result.clone()));
    }
    result
}

const PODCAST_CHANNELS: &[(&str, &str, &str, &str, &str)] = &[
    // Phát triển bản thân
    ("pod-hieutv", "HIEU.TV", "Hiếu Nguyễn", "Phát triển bản thân", "HIEU.TV podcast"),
    ("pod-presentwriter", "The Present Writer", "Chi Nguyễn", "Phát triển bản thân", "The Present Writer Chi Nguyen podcast"),
    ("pod-sunhuyn", "Sunhuyn Podcast", "Sunhuyn", "Phát triển bản thân", "Sunhuyn Podcast"),
    ("pod-aliabdaal", "Deep Dive with Ali Abdaal", "Ali Abdaal", "Phát triển bản thân", "Deep Dive with Ali Abdaal podcast"),
    // Kinh doanh & Tài chính
    ("pod-haveasip", "Have A Sip - Vietcetera", "Vietcetera", "Kinh doanh & Tài chính", "Have A Sip Vietcetera"),
    ("pod-doac", "The Diary Of A CEO", "Steven Bartlett", "Kinh doanh & Tài chính", "The Diary Of A CEO Steven Bartlett podcast"),
    // Công nghệ & AI
    ("pod-codedao", "Tôi Đi Code Dạo Podcast", "Phạm Huy Hoàng", "Công nghệ & AI", "Tôi Đi Code Dạo tâm sự lập trình"),
    ("pod-lex", "Lex Fridman Podcast", "Lex Fridman", "Công nghệ & AI", "Lex Fridman Podcast full episode"),
    ("pod-waveform", "Waveform: MKBHD Podcast", "MKBHD", "Công nghệ & AI", "Waveform MKBHD Podcast"),
    // Kể chuyện & Tâm sự
    ("pod-trikycamxuc", "Tri Kỷ Cảm Xúc", "Web5Ngay", "Kể chuyện & Tâm sự", "Tri Kỷ Cảm Xúc podcast"),
    ("pod-giangoi", "Giang Ơi Radio", "Giang Ơi", "Kể chuyện & Tâm sự", "Giang Ơi Radio podcast"),
    ("pod-amateurpsych", "Amateur Psychology", "Tây Mỗ Học Đời", "Kể chuyện & Tâm sự", "Amateur Psychology Tay mo hoc doi podcast"),
    ("pod-tunkel", "Đắp Chăn Nằm Nghe Tun Kể", "Tun Phạm", "Kể chuyện & Tâm sự", "Đắp Chăn Nằm Nghe Tun Kể podcast"),
    // Khoa học & Lịch sử
    ("pod-spiderum", "Spiderum Podcast", "Spiderum", "Khoa học & Lịch sử", "Spiderum Người Trong Muôn Nghề podcast"),
    ("pod-hoidongcuu", "Hội Đồng Cừu", "Hội Đồng Cừu", "Khoa học & Lịch sử", "Hội Đồng Cừu phân tích"),
    ("pod-startalk", "StarTalk Radio", "Neil deGrasse Tyson", "Khoa học & Lịch sử", "StarTalk Radio Neil deGrasse Tyson"),
    // Tâm lý & Sức khỏe
    ("pod-tanya", "Tóm Tắt Sách Cùng Tanya", "Tanya", "Tâm lý & Sức khỏe", "Tóm Tắt Sách Cùng Tanya"),
    ("pod-huberman", "Huberman Lab", "Andrew Huberman", "Tâm lý & Sức khỏe", "Huberman Lab Podcast full episode"),
    // Âm nhạc & Văn hóa
    ("pod-tinydesk", "NPR Tiny Desk Concerts", "NPR Music", "Âm nhạc & Văn hóa", "NPR Music Tiny Desk Concert"),
    // Học Tiếng Anh
    ("pod-english", "BBC 6 Minute English", "English Daily", "Học Tiếng Anh", "BBC 6 Minute English podcast"),
];

pub async fn get_podcasts(state: &Arc<AppState>) -> Vec<PodcastPlaylist> {
    if let Some((ts, ref cached)) = *state.podcast_cache.read().await {
        if now_ms() - ts < 30 * 60 * 1000 {
            return cached.clone();
        }
    }
    let mut shelves = Vec::new();
    for batch in PODCAST_CHANNELS.chunks(5) {
        let mut handles = Vec::new();
        for &(id, name, owner, cat, query) in batch {
            let st = state.clone();
            handles.push(tokio::spawn(async move {
                let Ok(j) = yt_web_search_raw(&st, query, Some("EgIQAQ%3D%3D")).await else {
                    return None;
                };
                let tracks: Vec<RelatedTrack> = parse_yt_video_items(&j, 8, true)
                    .into_iter()
                    .filter(|c| c.duration >= 120)
                    .map(|c| RelatedTrack {
                        id: c.id,
                        title: c.title,
                        artist: c.artist,
                        album: name.to_string(),
                        artwork_url: c.artwork_url,
                        duration: c.duration,
                        genre: Some("Podcast".into()),
                        plays: if c.plays > 0 { Some(c.plays) } else { None },
                        source: Some("podcast".into()),
                        permalink_url: None,
                        is_official: Some(c.is_official),
                        is_art_track: Some(false),
                        channel_name: None,
                    })
                    .collect();
                if tracks.is_empty() {
                    return None;
                }
                let artwork_url = tracks
                    .iter()
                    .find(|t| t.duration >= 300 && !t.artwork_url.is_empty())
                    .or_else(|| tracks.iter().find(|t| !t.artwork_url.is_empty()))
                    .map(|t| t.artwork_url.clone())
                    .unwrap_or_default();
                Some(PodcastPlaylist {
                    id: id.to_string(),
                    name: name.to_string(),
                    description: format!("{} • {}", cat, owner),
                    owner: owner.to_string(),
                    artwork_url,
                    kind: "playlist".to_string(),
                    category: cat.to_string(),
                    tracks,
                })
            }));
        }
        for h in handles {
            if let Ok(Some(pl)) = h.await {
                shelves.push(pl);
            }
        }
    }
    if !shelves.is_empty() {
        *state.podcast_cache.write().await = Some((now_ms(), shelves.clone()));
    }
    shelves
}

pub async fn search_albums(state: &Arc<AppState>, query: &str) -> Vec<YtAlbumSearchItem> {
    let trimmed = query.trim();
    if trimmed.is_empty() {
        return Vec::new();
    }
    let Ok(j) = yt_music_search_raw(state, trimmed, "EgWKAQIYAWoMEAMQBBAJEAoQBRAV").await else {
        return Vec::new();
    };
    let mut items = Vec::new();
    collect_objects_by_key(&j, "musicResponsiveListItemRenderer", &mut items);
    let mut out = Vec::new();
    let mut seen = HashSet::new();

    for item in items.into_iter().take(10) {
        let browse_id = item
            .pointer("/navigationEndpoint/browseEndpoint/browseId")
            .and_then(|v| v.as_str())
            .unwrap_or("");
        if browse_id.is_empty() || !seen.insert(browse_id.to_string()) {
            continue;
        }
        let flex = item.get("flexColumns").and_then(|v| v.as_array());
        let name = flex
            .and_then(|c| c.first())
            .map(|c| json_text(c.pointer("/musicResponsiveListItemFlexColumnRenderer/text")))
            .unwrap_or_default();
        if name.is_empty() {
            continue;
        }
        let subtitle = flex
            .and_then(|c| c.get(1))
            .map(|c| json_text(c.pointer("/musicResponsiveListItemFlexColumnRenderer/text")))
            .unwrap_or_default();
        let parts: Vec<&str> = subtitle.split('•').map(|s| s.trim()).collect();
        let artist = parts
            .get(1)
            .or_else(|| parts.first())
            .copied()
            .unwrap_or("Various Artists")
            .to_string();
        let year = parts
            .iter()
            .find(|p| p.len() == 4 && p.chars().all(|c| c.is_ascii_digit()))
            .map(|s| s.to_string());
        out.push(YtAlbumSearchItem {
            id: format!("yt-album-{}", browse_id),
            browse_id: browse_id.to_string(),
            name,
            artist,
            artwork_url: pick_best_thumb(
                item.pointer("/thumbnail/musicThumbnailRenderer/thumbnail/thumbnails"),
            ),
            track_count: 0,
            release_year: year,
        });
    }
    out
}

pub async fn get_album_tracks(state: &Arc<AppState>, browse_id: &str) -> Vec<RelatedTrack> {
    if browse_id.is_empty() {
        return Vec::new();
    }
    let client = state.client().await;
    let session = ensure_yt_session(state, false).await;
    let ver = if session.ytm_client_version.is_empty() {
        FALLBACK_YTM_VER
    } else {
        &session.ytm_client_version
    };
    let body = json!({
        "context": {
            "client": {
                "clientName": "WEB_REMIX",
                "clientVersion": ver,
                "hl": "vi",
                "gl": "VN"
            }
        },
        "browseId": browse_id
    });
    let browse_url = if session.ytm_api_key.is_empty() {
        "https://music.youtube.com/youtubei/v1/browse?prettyPrint=false".to_string()
    } else {
        format!(
            "https://music.youtube.com/youtubei/v1/browse?key={}&prettyPrint=false",
            urlencoding::encode(&session.ytm_api_key)
        )
    };
    let mut req = client
        .post(&browse_url)
        .header("Content-Type", "application/json")
        .header("User-Agent", DEFAULT_CHROME_UA)
        .header("Origin", "https://music.youtube.com")
        .header("Referer", "https://music.youtube.com/")
        .header("X-YouTube-Client-Name", "67")
        .header("X-YouTube-Client-Version", ver)
        .timeout(Duration::from_secs(7));
    if !session.visitor_data.is_empty() {
        req = req.header("X-Goog-Visitor-Id", &session.visitor_data);
    }
    let Ok(res) = req.json(&body).send().await else {
        return Vec::new();
    };
    let Ok(j) = res.json::<Value>().await else {
        return Vec::new();
    };
    let album_title = {
        let mut hdrs = Vec::new();
        collect_objects_by_key(&j, "musicResponsiveHeaderRenderer", &mut hdrs);
        hdrs.first()
            .map(|h| json_text(h.get("title")))
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| "Album".to_string())
    };
    let parsed = parse_ytm_song_items(&j, 40);
    parsed
        .into_iter()
        .map(|c| RelatedTrack {
            id: c.id,
            title: c.title,
            artist: c.artist,
            album: album_title.clone(),
            artwork_url: c.artwork_url,
            duration: c.duration,
            genre: None,
            plays: None,
            source: Some("youtube".into()),
            permalink_url: None,
            is_official: Some(true),
            is_art_track: Some(true),
            channel_name: None,
        })
        .collect()
}

pub async fn get_search_suggestions(state: &Arc<AppState>, query: &str) -> Vec<String> {
    let trimmed = query.trim();
    if trimmed.is_empty() {
        return Vec::new();
    }
    let url = format!(
        "https://suggestqueries.google.com/complete/search?client=firefox&ds=yt&hl=vi&gl=VN&q={}",
        urlencoding::encode(trimmed)
    );
    let client = state.client().await;
    let Ok(res) = client
        .get(&url)
        .header("User-Agent", DEFAULT_CHROME_UA)
        .timeout(Duration::from_secs(3))
        .send()
        .await
    else {
        return Vec::new();
    };
    let Ok(val) = res.json::<Value>().await else {
        return Vec::new();
    };
    val.get(1)
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|x| x.as_str().map(|s| s.to_string()))
                .filter(|s| !s.trim().is_empty())
                .take(7)
                .collect()
        })
        .unwrap_or_default()
}

pub async fn import_youtube_playlist(
    state: &Arc<AppState>,
    raw_url: &str,
) -> soundcloud::ImportedPlaylistResult {
    let input = raw_url.trim();
    let list_id = url::Url::parse(input)
        .ok()
        .and_then(|u| {
            u.query_pairs()
                .find(|(k, _)| k == "list")
                .map(|(_, v)| v.to_string())
        })
        .unwrap_or_default();
    if list_id.is_empty() {
        return soundcloud::ImportedPlaylistResult {
            ok: false,
            source: Some("youtube".into()),
            error: Some("invalid_url".into()),
            message: Some("Liên kết không chứa mã playlist hợp lệ (?list=...).".into()),
            playlist_id: None,
            name: None,
            cover_url: None,
            tracks: None,
        };
    }

    let client = state.client().await;
    let session = ensure_yt_session(state, false).await;
    let body = json!({
        "context": {
            "client": {
                "clientName": "WEB",
                "clientVersion": FALLBACK_YT_WEB_VER,
                "hl": "vi",
                "gl": "VN"
            }
        },
        "browseId": format!("VL{}", list_id)
    });
    let browse_url = if session.yt_api_key.is_empty() {
        "https://www.youtube.com/youtubei/v1/browse?prettyPrint=false".to_string()
    } else {
        format!(
            "https://www.youtube.com/youtubei/v1/browse?key={}&prettyPrint=false",
            urlencoding::encode(&session.yt_api_key)
        )
    };
    let mut req = client
        .post(&browse_url)
        .header("Content-Type", "application/json")
        .header("User-Agent", DEFAULT_CHROME_UA)
        .header("Origin", "https://www.youtube.com")
        .header("X-YouTube-Client-Name", "1")
        .header("X-YouTube-Client-Version", FALLBACK_YT_WEB_VER)
        .timeout(Duration::from_secs(10));
    if !session.visitor_data.is_empty() {
        req = req.header("X-Goog-Visitor-Id", &session.visitor_data);
    }
    if let Ok(res) = req.json(&body).send().await {
        if let Ok(j) = res.json::<Value>().await {
            let mut rows = Vec::new();
            collect_objects_by_key(&j, "playlistVideoRenderer", &mut rows);
            let mut tracks = Vec::new();
            let mut seen = HashSet::new();
            let pl_name = j
                .pointer("/metadata/playlistMetadataRenderer/title")
                .and_then(|v| v.as_str())
                .unwrap_or("YouTube Playlist")
                .to_string();
            for v in rows.into_iter().take(120) {
                let vid = v.get("videoId").and_then(|x| x.as_str()).unwrap_or("");
                let title = json_text(v.get("title"));
                if vid.is_empty() || title.is_empty() || !seen.insert(vid.to_string()) {
                    continue;
                }
                let artist = clean_channel_name(&json_text(v.get("shortBylineText")));
                let dur = v
                    .get("lengthSeconds")
                    .and_then(|x| x.as_str().and_then(|s| s.parse::<u64>().ok()))
                    .unwrap_or(210);
                tracks.push(RelatedTrack {
                    id: format!("yt-{}", vid),
                    title,
                    artist: if artist.is_empty() { "YouTube".into() } else { artist },
                    album: pl_name.clone(),
                    artwork_url: pick_best_thumb(v.pointer("/thumbnail/thumbnails")),
                    duration: dur,
                    genre: None,
                    plays: None,
                    source: Some("youtube".into()),
                    permalink_url: None,
                    is_official: Some(false),
                    is_art_track: Some(false),
                    channel_name: None,
                });
            }
            if !tracks.is_empty() {
                let cover = tracks[0].artwork_url.clone();
                return soundcloud::ImportedPlaylistResult {
                    ok: true,
                    source: Some("youtube".into()),
                    error: None,
                    message: None,
                    playlist_id: Some(list_id),
                    name: Some(pl_name),
                    cover_url: Some(cover),
                    tracks: Some(tracks),
                };
            }
        }
    }

    soundcloud::ImportedPlaylistResult {
        ok: false,
        source: Some("youtube".into()),
        error: Some("not_found".into()),
        message: Some("Không thể đọc playlist YouTube này. Hãy đảm bảo playlist công khai.".into()),
        playlist_id: None,
        name: None,
        cover_url: None,
        tracks: None,
    }
}

/// Fetch synced captions from YouTube VISIONOS player `captionTracks` (`fmt=json3`) as LRC.
pub async fn fetch_yt_timedtext_lrc(
    state: &Arc<AppState>,
    video_id: &str,
    target_lang: &str,
) -> Option<String> {
    let info = call_visionos_player(state, video_id, false).await.ok()?;
    let tracks = info
        .pointer("/captions/playerCaptionsTracklistRenderer/captionTracks")
        .and_then(|v| v.as_array())?;
    if tracks.is_empty() {
        return None;
    }
    // Prefer manual (non-asr) track matching target language, then any manual track, then matching asr.
    let is_manual = |t: &Value| t.get("kind").and_then(|v| v.as_str()).unwrap_or("") != "asr";
    let lang_match = |t: &Value| {
        t.get("languageCode")
            .and_then(|v| v.as_str())
            .is_some_and(|l| l.starts_with(target_lang))
    };
    let chosen = tracks
        .iter()
        .find(|t| is_manual(t) && lang_match(t))
        .or_else(|| tracks.iter().find(|t| is_manual(t) && t.get("languageCode").and_then(|v| v.as_str()) == Some("vi")))
        .or_else(|| tracks.iter().find(|t| is_manual(t) && t.get("languageCode").and_then(|v| v.as_str()) == Some("en")))
        .or_else(|| tracks.iter().find(|t| is_manual(t)))
        .or_else(|| tracks.iter().find(|t| lang_match(t)))?;

    let base_url = chosen.get("baseUrl").and_then(|v| v.as_str())?;
    let url = if base_url.contains("fmt=") {
        base_url.to_string()
    } else {
        format!("{}&fmt=json3", base_url)
    };
    let client = state.client().await;
    let res = client
        .get(&url)
        .header("User-Agent", DEFAULT_CHROME_UA)
        .timeout(Duration::from_secs(5))
        .send()
        .await
        .ok()?;
    if !res.status().is_success() {
        return None;
    }
    let json = res.json::<Value>().await.ok()?;
    crate::lyrics::json3_to_lrc(&json)
}

/// Fetch official YouTube Music lyrics via `next` -> `MPLYt_...` -> `browse`.
/// Returns `(Option<synced_lrc>, Option<plain_lyrics>)`.
pub async fn fetch_ytm_lyrics(
    state: &Arc<AppState>,
    video_id: &str,
) -> Option<(Option<String>, Option<String>)> {
    let session = ensure_yt_session(state, false).await;
    let client = state.client().await;
    let ver = if session.ytm_client_version.is_empty() {
        FALLBACK_YTM_VER
    } else {
        &session.ytm_client_version
    };
    let next_url = if session.ytm_api_key.is_empty() {
        "https://music.youtube.com/youtubei/v1/next?prettyPrint=false".to_string()
    } else {
        format!(
            "https://music.youtube.com/youtubei/v1/next?key={}&prettyPrint=false",
            urlencoding::encode(&session.ytm_api_key)
        )
    };
    let next_body = json!({
        "context": { "client": { "clientName": "WEB_REMIX", "clientVersion": ver, "hl": "vi", "gl": "VN" } },
        "videoId": video_id
    });
    let mut nreq = client
        .post(&next_url)
        .header("Content-Type", "application/json")
        .header("Origin", "https://music.youtube.com")
        .header("Referer", "https://music.youtube.com/")
        .header("User-Agent", DEFAULT_CHROME_UA)
        .timeout(Duration::from_secs(5));
    if !session.visitor_data.is_empty() {
        nreq = nreq.header("X-Goog-Visitor-Id", &session.visitor_data);
    }
    let ntext = nreq.json(&next_body).send().await.ok()?.text().await.ok()?;
    let mply = RE_MPLY
        .captures(&ntext)
        .and_then(|c| c.get(1))
        .map(|m| m.as_str().to_string())?;

    let browse_url = if session.ytm_api_key.is_empty() {
        "https://music.youtube.com/youtubei/v1/browse?prettyPrint=false".to_string()
    } else {
        format!(
            "https://music.youtube.com/youtubei/v1/browse?key={}&prettyPrint=false",
            urlencoding::encode(&session.ytm_api_key)
        )
    };
    let browse_body = json!({
        "context": { "client": { "clientName": "WEB_REMIX", "clientVersion": ver, "hl": "vi", "gl": "VN" } },
        "browseId": mply
    });
    let mut breq = client
        .post(&browse_url)
        .header("Content-Type", "application/json")
        .header("Origin", "https://music.youtube.com")
        .header("Referer", "https://music.youtube.com/")
        .header("User-Agent", DEFAULT_CHROME_UA)
        .timeout(Duration::from_secs(5));
    if !session.visitor_data.is_empty() {
        breq = breq.header("X-Goog-Visitor-Id", &session.visitor_data);
    }
    let bj = breq.json(&browse_body).send().await.ok()?.json::<Value>().await.ok()?;

    // Extract plain description shelf lyrics
    let mut shelves = Vec::new();
    collect_objects_by_key(&bj, "musicDescriptionShelfRenderer", &mut shelves);
    let plain = shelves
        .first()
        .map(|s| json_text(s.get("description")))
        .filter(|s| s.trim().len() >= 20);

    // Check timedLyricsData if present
    let mut timed_lists = Vec::new();
    collect_objects_by_key(&bj, "timedLyricsData", &mut timed_lists);
    let synced = timed_lists.first().and_then(|v| {
        let arr = v.as_array()?;
        let mut out = Vec::new();
        for item in arr {
            let line = item.get("lyricLine").and_then(|x| x.as_str()).unwrap_or("").trim();
            if line.is_empty() {
                continue;
            }
            let ms = item
                .pointer("/cueRange/startTimeMilliseconds")
                .and_then(|x| x.as_str().and_then(|s| s.parse::<u64>().ok()).or_else(|| x.as_u64()))?;
            let cs = (ms / 10) % 100;
            let secs = (ms / 1000) % 60;
            let mins = ms / 60_000;
            out.push(format!("[{:02}:{:02}.{:02}] {}", mins, secs, cs, line));
        }
        if out.len() >= 4 {
            Some(out.join("\n"))
        } else {
            None
        }
    });

    if synced.is_some() || plain.is_some() {
        Some((synced, plain))
    } else {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_upgrade_thumb_url_yt3_googleusercontent() {
        let raw = "https://yt3.googleusercontent.com/sQYutQRUxApf7AGQgszUHK8sjpniIZy1_WDU33yT1RFsVeHDAywYWT4HKyCQyT__3HdS7lo_LQCqf_Qc=w120-h120-l90-rj";
        assert_eq!(
            upgrade_thumb_url(raw),
            "https://yt3.googleusercontent.com/sQYutQRUxApf7AGQgszUHK8sjpniIZy1_WDU33yT1RFsVeHDAywYWT4HKyCQyT__3HdS7lo_LQCqf_Qc=w1000-h1000-l90-rj"
        );
    }

    #[test]
    fn test_three_tier_ranking_tim_em_prefers_hngle_official() {
        let candidates = vec![
            SearchCandidate {
                id: "yt-_2GEmSWEuaE".into(),
                video_id: "_2GEmSWEuaE".into(),
                title: "Tìm Em - Hồ Quang Hiếu | Official MV".into(),
                artist: "Hồ Quang Hiếu TV".into(),
                album: "Tìm Em".into(),
                artwork_url: "".into(),
                duration: 334,
                plays: 22_000_000,
                channel_name: "Hồ Quang Hiếu TV".into(),
                is_official: true,
                is_art_track: false,
                is_ytm_song: false,
                source_rank: 7,
            },
            SearchCandidate {
                id: "yt-SlSG6ATJEH4".into(),
                video_id: "SlSG6ATJEH4".into(),
                title: "Hngle (ft. Bảo Anh) - Tìm Em - Lyric Video - Fanmade".into(),
                artist: "Mưa.".into(),
                album: "Tìm Em".into(),
                artwork_url: "".into(),
                duration: 275,
                plays: 1_800_000,
                channel_name: "Mưa.".into(),
                is_official: false,
                is_art_track: false,
                is_ytm_song: false,
                source_rank: 3,
            },
            SearchCandidate {
                id: "yt-WrzPvu8fYFk".into(),
                video_id: "WrzPvu8fYFk".into(),
                title: "Tìm em [1 Hour] | Hngle ft. Bảo Anh".into(),
                artist: "QH Studio".into(),
                album: "Tìm Em".into(),
                artwork_url: "".into(),
                duration: 3845,
                plays: 442_000,
                channel_name: "QH Studio".into(),
                is_official: false,
                is_art_track: false,
                is_ytm_song: false,
                source_rank: 2,
            },
            SearchCandidate {
                id: "yt-0yrBnQjpEcc".into(),
                video_id: "0yrBnQjpEcc".into(),
                title: "Tìm Em - Quốc Thiên ft. HNGLE | Live Concert SKYNOTE 2026".into(),
                artist: "Quốc Thiên Official".into(),
                album: "Tìm Em".into(),
                artwork_url: "".into(),
                duration: 277,
                plays: 7_700_000,
                channel_name: "Quốc Thiên Official".into(),
                is_official: true,
                is_art_track: false,
                is_ytm_song: false,
                source_rank: 0,
            },
            SearchCandidate {
                id: "yt-gJAbDSse5WM".into(),
                video_id: "gJAbDSse5WM".into(),
                title: "Hngle - Tìm em ft. Bảo Anh | Official Music Video".into(),
                artist: "HNGLE / hưng lê".into(),
                album: "Tìm Em".into(),
                artwork_url: "".into(),
                duration: 273,
                plays: 112_000_000,
                channel_name: "HNGLE / hưng lê".into(),
                is_official: true,
                is_art_track: false,
                is_ytm_song: false,
                source_rank: 1,
            },
            SearchCandidate {
                id: "yt-PnGk00MuNM4".into(),
                video_id: "PnGk00MuNM4".into(),
                title: "Tìm Em (cùng với Bảo Anh)".into(),
                artist: "Hngle".into(),
                album: "Tìm Em".into(),
                artwork_url: "".into(),
                duration: 274,
                plays: 50_000_000,
                channel_name: "Hngle".into(),
                is_official: true,
                is_art_track: true,
                is_ytm_song: true,
                source_rank: 0,
            },
        ];

        let ranked = rank_search_candidates(candidates, "tìm em");
        assert!(!ranked.is_empty());
        assert_eq!(ranked[0].id, "yt-PnGk00MuNM4", "YTM studio Hngle should rank #1");
        assert_eq!(ranked[0].is_official, Some(true));
        let pos_1h = ranked.iter().position(|t| t.id == "yt-WrzPvu8fYFk").unwrap();
        let pos_fan = ranked.iter().position(|t| t.id == "yt-SlSG6ATJEH4").unwrap();
        let pos_live = ranked.iter().position(|t| t.id == "yt-0yrBnQjpEcc").unwrap();
        assert!(pos_live < pos_fan, "Official artist must outrank fanmade channel");
        assert!(pos_fan < pos_1h, "1 hour variant must be demoted to Tier 3");
    }

    #[tokio::test]
    async fn test_cold_search_and_hls_m4a_five_fresh_tracks() {
        let tmp = std::env::temp_dir().join(format!("khang_yt_test_{}", std::process::id()));
        let state = Arc::new(AppState::new(tmp.join("data"), tmp.join("cache")));
        // Warm session once (mirrors app startup)
        let ts = std::time::Instant::now();
        let sess = ensure_yt_session(&state, true).await;
        println!(
            "[SESSION WARM] {}ms ytKey={} ytmKey={} vis={}",
            ts.elapsed().as_millis(),
            !sess.yt_api_key.is_empty(),
            !sess.ytm_api_key.is_empty(),
            !sess.visitor_data.is_empty()
        );
        assert!(!sess.yt_api_key.is_empty(), "yt_api_key missing");

        let queries = [
            "tìm em hngle",
            "chúng ta của tương lai sơn tùng",
            "từng quen wren evans",
            "nếu lúc đó tlinh",
            "die with a smile",
        ];
        for q in queries {
            let t_search = std::time::Instant::now();
            let results = search_yt_tracks(&state, q).await;
            let search_ms = t_search.elapsed().as_millis();
            assert!(!results.is_empty(), "search empty for {}", q);
            let top = &results[0];
            let vid = top.id.strip_prefix("yt-").expect("expected yt- prefix");

            let t_play = std::time::Instant::now();
            let tr = TrackInput {
                id: top.id.clone(),
                title: top.title.clone(),
                artist: top.artist.clone(),
                duration: Some(top.duration as f64),
                ..Default::default()
            };
            // Exercise the full production resolve path (including automatic alternate official fallback for UNPLAYABLE Art Tracks!)
            let meta = resolve_audio_stream_meta(&state, &tr, false)
                .await
                .unwrap_or_else(|e| panic!("resolve_audio_stream_meta failed for {} ({}): {}", q, vid, e));
            let play_ms = t_play.elapsed().as_millis();

            let local_path = meta
                .local_file_path
                .as_deref()
                .expect("expected local_file_path populated synchronously on disk");
            assert!(
                std::path::Path::new(local_path).exists(),
                "local_file_path missing on disk: {}",
                local_path
            );

            let (bytes, ct) = state
                .get_assembled_audio(&top.id)
                .await
                .unwrap_or_else(|| panic!("expected assembled M4A in RAM for {}", top.id));
            assert_eq!(ct, "audio/mp4");
            assert!(bytes.len() > 1_000_000, "M4A too small: {} bytes for {}", bytes.len(), q);
            assert_eq!(&bytes[4..8], b"ftyp", "missing ftyp header");
            assert!(bytes.windows(4).any(|w| w == b"moov"), "missing moov box");
            assert!(bytes.windows(4).any(|w| w == b"mdat"), "missing mdat box");
            if q == "tìm em hngle" {
                let sample = std::env::temp_dir().join("khang_v630_verify.m4a");
                let _ = std::fs::write(&sample, &bytes);
            }

            println!(
                "[COLD OK] q=\"{}\" | top=\"{}\" ({}) | search={}ms | resolve+mux={}ms | m4a={}KB mime={} local=true",
                q,
                top.title,
                vid,
                search_ms,
                play_ms,
                bytes.len() / 1024,
                meta.mime_type
            );
            assert!(search_ms < 4500, "search too slow: {}ms for {}", search_ms, q);
        }

        // Verify disk LRU warm hit after clearing RAM
        let sample_track_results = search_yt_tracks(&state, "tìm em hngle").await;
        if let Some(first) = sample_track_results.first() {
            let tid = first.id.clone();
            state.assembled_audio_cache.write().await.clear();
            let tr = TrackInput {
                id: tid.clone(),
                title: first.title.clone(),
                artist: first.artist.clone(),
                ..Default::default()
            };
            tokio::time::sleep(Duration::from_millis(200)).await;
            let t_warm = std::time::Instant::now();
            let warm_meta = resolve_audio_stream_meta(&state, &tr, false).await.unwrap();
            let warm_ms = t_warm.elapsed().as_millis();
            println!(
                "[WARM DISK HIT] id={} source={} warm={}ms local={}",
                tid,
                warm_meta.source,
                warm_ms,
                warm_meta.local_file_path.is_some()
            );
            assert!(warm_meta.local_file_path.is_some());
            assert!(warm_ms < 250, "warm disk hit too slow: {}ms", warm_ms);
        }
        let _ = std::fs::remove_dir_all(&tmp);
    }
}
