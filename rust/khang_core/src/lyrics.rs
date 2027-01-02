use crate::state::AppState;
use crate::youtube;
use once_cell::sync::Lazy;
use regex::Regex;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{HashMap, HashSet};
use std::sync::Arc;
use std::time::Duration;

static RE_PARENS: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)\s*\((?:official|lyrics?|audio|mv|music video|feat\.?|ft\.?|cùng với|with|live|remix|prod\.?|version|ver\.?|cover|slowed|sped up|visualizer|performance)[^)]*\)").unwrap()
});
static RE_BRACKETS: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)\s*\[(?:official|lyrics?|audio|mv|music video|feat\.?|ft\.?|cùng với|with|live|remix|prod\.?|version|ver\.?|cover|slowed|sped up|visualizer|performance)[^\]]*\]").unwrap()
});
static RE_FEAT_TAIL: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)\s+(?:feat\.?|ft\.?|cùng với|prod\.?)\s+.*$").unwrap());
static RE_DASH_TAIL: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)\s*[-|•]\s*(?:single|ep|official.*|lyrics?.*|remix.*|visualizer.*|live.*|music video.*)$").unwrap()
});
static RE_OFFICIAL_ARTIST: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)\s+(?:official|tv|music|vevo)$|\s*-\s*topic$").unwrap());
static RE_ANY_PAREN: Lazy<Regex> = Lazy::new(|| Regex::new(r"\(.*?\)|\[.*?\]").unwrap());
static RE_FEAT_EXTRACT: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)(?:feat\.?|ft\.?|with|cùng với)\s+([^)\]]+)").unwrap());
static RE_ARTIST_SPLIT: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)[,&•|/]|\s+(?:feat\.?|ft\.?|x|with|cùng với)\s+").unwrap());

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LrcRecord {
    #[serde(default)]
    pub id: Option<Value>,
    #[serde(default)]
    pub track_name: Option<String>,
    #[serde(default)]
    pub artist_name: Option<String>,
    #[serde(default)]
    pub album_name: Option<String>,
    #[serde(default)]
    pub duration: Option<f64>,
    #[serde(default)]
    pub synced_lyrics: Option<String>,
    #[serde(default)]
    pub plain_lyrics: Option<String>,
    #[serde(default)]
    pub source: Option<String>,
}

fn clean_part(input: &str) -> String {
    let s = RE_PARENS.replace_all(input, "");
    let s = RE_BRACKETS.replace_all(&s, "");
    let s = RE_FEAT_TAIL.replace_all(&s, "");
    let s = RE_DASH_TAIL.replace_all(&s, "");
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn clean_artist(input: &str) -> String {
    let s = clean_part(input);
    let s = RE_OFFICIAL_ARTIST.replace(&s, "");
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn norm_text(input: &str) -> String {
    let cleaned = clean_part(input).to_lowercase();
    let no_paren = RE_ANY_PAREN.replace_all(&cleaned, "");
    let ascii = youtube::remove_vn_diacritics(&no_paren);
    ascii
        .chars()
        .map(|c| if c.is_alphanumeric() || c.is_whitespace() { c } else { ' ' })
        .collect::<String>()
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

fn extract_artist_tokens(artist: &str, title: &str) -> Vec<String> {
    let mut parts = vec![clean_artist(artist)];
    for cap in RE_FEAT_EXTRACT.captures_iter(title) {
        if let Some(m) = cap.get(1) {
            parts.push(m.as_str().to_string());
        }
    }
    if let Some((left, _)) = title.split_once(" | ") {
        parts.push(clean_artist(left));
    }
    let joined = parts.join(",");
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for piece in RE_ARTIST_SPLIT.split(&joined) {
        let tok = norm_text(&clean_artist(piece));
        if tok.chars().count() >= 2 && seen.insert(tok.clone()) {
            out.push(tok);
        }
    }
    out
}

pub fn dice_similarity(a_raw: &str, b_raw: &str) -> f64 {
    let a: Vec<char> = a_raw.chars().filter(|c| !c.is_whitespace()).collect();
    let b: Vec<char> = b_raw.chars().filter(|c| !c.is_whitespace()).collect();
    if a.is_empty() || b.is_empty() {
        return 0.0;
    }
    if a == b {
        return 1.0;
    }
    if a.len() < 2 || b.len() < 2 {
        return 0.0;
    }
    let mut bigrams: HashMap<(char, char), usize> = HashMap::new();
    for w in a.windows(2) {
        *bigrams.entry((w[0], w[1])).or_insert(0) += 1;
    }
    let mut hits = 0usize;
    for w in b.windows(2) {
        if let Some(cnt) = bigrams.get_mut(&(w[0], w[1])) {
            if *cnt > 0 {
                hits += 1;
                *cnt -= 1;
            }
        }
    }
    (2.0 * hits as f64) / ((a.len() + b.len() - 2) as f64)
}

fn is_strict_match(
    item: &LrcRecord,
    target_title_core: &str,
    raw_title: &str,
    target_artist: &str,
    target_dur: Option<f64>,
) -> bool {
    let Some(ref cand_title) = item.track_name else {
        return false;
    };
    let Some(ref cand_artist) = item.artist_name else {
        return false;
    };
    let has_lyrics = item.synced_lyrics.as_deref().is_some_and(|s| !s.is_empty())
        || item.plain_lyrics.as_deref().is_some_and(|s| !s.is_empty());
    if !has_lyrics {
        return false;
    }
    let req_dur = target_dur.unwrap_or(0.0).round() as i64;
    let cand_dur = item.duration.unwrap_or(0.0).round() as i64;
    if req_dur > 0 && cand_dur > 0 && (cand_dur - req_dur).abs() > 25 {
        return false;
    }

    let track_tokens = extract_artist_tokens(target_artist, raw_title);
    let cand_tokens = extract_artist_tokens(cand_artist, "");
    let cand_norm = norm_text(cand_artist);
    let cand_compact: String = cand_norm.chars().filter(|c| !c.is_whitespace()).collect();
    let artist_ok = !track_tokens.is_empty()
        && track_tokens.iter().any(|tok| {
            let tok_compact: String = tok.chars().filter(|c| !c.is_whitespace()).collect();
            if cand_tokens.contains(tok) {
                return true;
            }
            if tok.chars().count() >= 3
                && (cand_norm.contains(tok) || cand_compact.contains(&tok_compact))
            {
                return true;
            }
            cand_tokens
                .iter()
                .any(|ct| ct.chars().count() >= 3 && tok.contains(ct))
        });
    if !artist_ok {
        return false;
    }

    let norm_t = norm_text(target_title_core);
    let norm_c = norm_text(cand_title);
    if norm_t.is_empty() || norm_c.is_empty() {
        return false;
    }
    let comp_t: String = norm_t.chars().filter(|c| !c.is_whitespace()).collect();
    let comp_c: String = norm_c.chars().filter(|c| !c.is_whitespace()).collect();
    if comp_t == comp_c {
        return true;
    }
    let shorter = comp_t.chars().count().min(comp_c.chars().count());
    if shorter >= 3 && (comp_c.contains(&comp_t) || comp_t.contains(&comp_c)) {
        return true;
    }
    dice_similarity(&norm_t, &norm_c) >= 0.65
}

fn format_lrc_timestamp(ms: u64) -> String {
    let total_cs = ms / 10;
    let cs = total_cs % 100;
    let total_s = total_cs / 100;
    let secs = total_s % 60;
    let mins = total_s / 60;
    format!("[{:02}:{:02}.{:02}]", mins, secs, cs)
}

pub fn json3_to_lrc(raw: &Value) -> Option<String> {
    let events = raw.get("events").and_then(|v| v.as_array())?;
    let mut lines = Vec::new();
    for ev in events {
        let Some(segs) = ev.get("segs").and_then(|v| v.as_array()) else {
            continue;
        };
        let text: String = segs
            .iter()
            .filter_map(|s| s.get("utf8").and_then(|u| u.as_str()))
            .collect::<String>()
            .replace('\n', " ")
            .trim()
            .to_string();
        if text.is_empty() {
            continue;
        }
        let lower = text.to_lowercase();
        if matches!(
            lower.as_str(),
            "[âm nhạc]" | "[music]" | "(âm nhạc)" | "(music)" | "♪" | "[applause]" | "[tiếng vỗ tay]"
        ) {
            continue;
        }
        let ms = ev.get("tStartMs").and_then(|v| v.as_u64()).unwrap_or(0);
        lines.push(format!("{} {}", format_lrc_timestamp(ms), text));
    }
    if lines.len() < 4 {
        return None;
    }
    Some(lines.join("\n"))
}

/// Normalize dirty YouTube titles like:
/// "SƠN TÙNG M-TP | CHÚNG TA CỦA TƯƠNG LAI | OFFICIAL MUSIC VIDEO" -> "CHÚNG TA CỦA TƯƠNG LAI"
pub fn clean_yt_title_for_lyrics(raw_title: &str, artist_hint: &str) -> String {
    let a_clean = clean_artist(artist_hint);
    let a_norm: String = norm_text(&a_clean).replace(' ', "");
    if raw_title.contains('|') {
        let segments: Vec<&str> = raw_title
            .split('|')
            .map(|s| s.trim())
            .filter(|s| !s.is_empty())
            .collect();
        let filtered: Vec<&str> = segments
            .iter()
            .copied()
            .filter(|seg| {
                let sl = seg.to_lowercase();
                let is_tag = sl.contains("official")
                    || sl.contains("music video")
                    || sl.contains("lyric")
                    || sl.contains("visualizer")
                    || sl.contains("audio")
                    || sl.contains("live concert")
                    || sl.contains("mv")
                    || sl.contains("performance");
                if is_tag {
                    return false;
                }
                let sn: String = norm_text(seg).replace(' ', "");
                if !a_norm.is_empty() && !sn.is_empty() && (sn == a_norm || (a_norm.len() >= 3 && a_norm.contains(&sn)) || (sn.len() >= 3 && sn.contains(&a_norm))) {
                    return false;
                }
                true
            })
            .collect();
        if let Some(best) = filtered.first() {
            let core = youtube::extract_core_title(best, &a_clean);
            let out = clean_part(&core);
            if !out.is_empty() {
                return out;
            }
        }
    }
    let core = youtube::extract_core_title(raw_title, &a_clean);
    let out = clean_part(&core);
    if out.is_empty() {
        clean_part(raw_title)
    } else {
        out
    }
}

async fn fetch_lrclib_candidates(
    state: &Arc<AppState>,
    raw_title: &str,
    core_title: &str,
    clean_a: &str,
    primary_a: &str,
    duration: Option<f64>,
) -> Vec<LrcRecord> {
    let client = state.client().await;
    let mut collected = Vec::new();

    if !core_title.is_empty() && !primary_a.is_empty() {
        let mut get_url = format!(
            "https://lrclib.net/api/get?track_name={}&artist_name={}",
            urlencoding::encode(core_title),
            urlencoding::encode(primary_a)
        );
        if let Some(d) = duration {
            if d > 0.0 {
                get_url.push_str(&format!("&duration={}", d.round() as i64));
            }
        }
        if let Ok(res) = client
            .get(&get_url)
            .header("User-Agent", "KhangMusic/6.0")
            .timeout(Duration::from_secs(5))
            .send()
            .await
        {
            if res.status().is_success() {
                if let Ok(mut rec) = res.json::<LrcRecord>().await {
                    rec.source = Some("lrclib".to_string());
                    let has_sync = rec.synced_lyrics.as_deref().is_some_and(|s| !s.is_empty());
                    let has_plain = rec.plain_lyrics.as_deref().is_some_and(|s| !s.is_empty());
                    if has_sync {
                        return vec![rec];
                    }
                    if has_plain {
                        collected.push(rec);
                    }
                }
            }
        }
    }

    let core_ascii = youtube::remove_vn_diacritics(core_title);
    let primary_ascii = youtube::remove_vn_diacritics(primary_a);
    let mut queries = Vec::new();
    for q in [
        format!("{} {}", core_title, primary_a).trim().to_string(),
        format!("{} {}", core_title, clean_a).trim().to_string(),
        core_title.to_string(),
        format!("{} {}", core_ascii, primary_ascii).trim().to_string(),
    ] {
        if !q.is_empty() && !queries.contains(&q) {
            queries.push(q);
        }
    }

    for q in queries {
        let url = format!("https://lrclib.net/api/search?q={}", urlencoding::encode(&q));
        if let Ok(res) = client
            .get(&url)
            .header("User-Agent", "KhangMusic/6.0")
            .timeout(Duration::from_secs(5))
            .send()
            .await
        {
            if res.status().is_success() {
                if let Ok(items) = res.json::<Vec<LrcRecord>>().await {
                    let matched: Vec<LrcRecord> = items
                        .into_iter()
                        .filter(|it| is_strict_match(it, core_title, raw_title, clean_a, duration))
                        .map(|mut it| {
                            it.source = Some("lrclib".to_string());
                            it
                        })
                        .collect();
                    if matched.iter().any(|r| r.synced_lyrics.as_deref().is_some_and(|s| !s.is_empty())) {
                        let mut out = matched;
                        out.extend(collected);
                        return out;
                    }
                    collected.extend(matched);
                }
            }
        }
    }
    collected
}

async fn fetch_netease_candidates(
    state: &Arc<AppState>,
    raw_title: &str,
    core_title: &str,
    clean_a: &str,
    primary_a: &str,
    duration: Option<f64>,
) -> Vec<LrcRecord> {
    let q = format!("{} {}", core_title, primary_a).trim().to_string();
    if q.is_empty() {
        return Vec::new();
    }
    let client = state.client().await;
    let search_url = format!(
        "https://music.163.com/api/search/get/web?s={}&type=1&limit=5",
        urlencoding::encode(&q)
    );
    let Ok(res) = client
        .get(&search_url)
        .header("Referer", "https://music.163.com/")
        .header("User-Agent", "Mozilla/5.0")
        .timeout(Duration::from_secs(5))
        .send()
        .await
    else {
        return Vec::new();
    };
    let Ok(json) = res.json::<Value>().await else {
        return Vec::new();
    };
    let Some(songs) = json.pointer("/result/songs").and_then(|v| v.as_array()) else {
        return Vec::new();
    };
    for song in songs.iter().take(5) {
        let Some(song_id) = song.get("id").and_then(|v| v.as_u64()) else {
            continue;
        };
        let song_name = song.get("name").and_then(|v| v.as_str()).unwrap_or("");
        let artist_name = song
            .get("artists")
            .and_then(|v| v.as_array())
            .map(|arr| {
                arr.iter()
                    .filter_map(|a| a.get("name").and_then(|n| n.as_str()))
                    .collect::<Vec<_>>()
                    .join(", ")
            })
            .unwrap_or_default();
        let dur_sec = song.get("duration").and_then(|v| v.as_f64()).map(|ms| ms / 1000.0);
        let probe = LrcRecord {
            id: Some(Value::from(song_id)),
            track_name: Some(song_name.to_string()),
            artist_name: Some(artist_name.clone()),
            album_name: None,
            duration: dur_sec,
            synced_lyrics: Some("check".to_string()),
            plain_lyrics: None,
            source: Some("netease".to_string()),
        };
        if !is_strict_match(&probe, core_title, raw_title, clean_a, duration) {
            continue;
        }
        let lrc_url = format!("https://music.163.com/api/song/lyric?id={}&lv=1&tv=1", song_id);
        let Ok(lrc_res) = client
            .get(&lrc_url)
            .header("Referer", "https://music.163.com/")
            .header("User-Agent", "Mozilla/5.0")
            .timeout(Duration::from_secs(5))
            .send()
            .await
        else {
            continue;
        };
        let Ok(lrc_json) = lrc_res.json::<Value>().await else {
            continue;
        };
        let raw_lrc = lrc_json
            .pointer("/lrc/lyric")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .trim();
        if raw_lrc.is_empty() {
            continue;
        }
        let is_synced = raw_lrc.contains('[') && raw_lrc.contains(':') && raw_lrc.contains(']');
        return vec![LrcRecord {
            id: Some(Value::from(song_id)),
            track_name: Some(song_name.to_string()),
            artist_name: Some(artist_name),
            album_name: None,
            duration: dur_sec,
            synced_lyrics: if is_synced { Some(raw_lrc.to_string()) } else { None },
            plain_lyrics: if is_synced { None } else { Some(raw_lrc.to_string()) },
            source: Some("netease".to_string()),
        }];
    }
    Vec::new()
}

fn decode_base64(input: &str) -> Option<Vec<u8>> {
    let mut out = Vec::with_capacity(input.len() * 3 / 4);
    let mut buf: u32 = 0;
    let mut bits: u8 = 0;
    for b in input.bytes() {
        let val = match b {
            b'A'..=b'Z' => b - b'A',
            b'a'..=b'z' => b - b'a' + 26,
            b'0'..=b'9' => b - b'0' + 52,
            b'+' => 62,
            b'/' => 63,
            b'=' | b'\n' | b'\r' | b' ' | b'\t' => continue,
            _ => return None,
        };
        buf = (buf << 6) | (val as u32);
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push(((buf >> bits) & 0xFF) as u8);
        }
    }
    Some(out)
}

fn clean_asian_lrc(raw: &str) -> String {
    static RE_DROP_META: Lazy<Regex> = Lazy::new(|| {
        Regex::new(r"(?i)^\[(?:id|hash|sign|qq|total|by|offset|ti|ar|al|language|kana|romaji):.*\]$").unwrap()
    });
    let decoded = raw
        .trim_start_matches('\u{feff}')
        .replace("&apos;", "'")
        .replace("&#39;", "'")
        .replace("&quot;", "\"")
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">");
    decoded
        .lines()
        .map(|l| l.trim())
        .filter(|l| !l.is_empty() && !RE_DROP_META.is_match(l))
        .collect::<Vec<_>>()
        .join("\n")
}

async fn fetch_kugou_candidates(
    state: &Arc<AppState>,
    raw_title: &str,
    core_title: &str,
    clean_a: &str,
    primary_a: &str,
    duration: Option<f64>,
) -> Vec<LrcRecord> {
    let q = format!("{} {}", core_title, primary_a).trim().to_string();
    if q.is_empty() {
        return Vec::new();
    }
    let client = state.client().await;
    let search_url = format!(
        "http://mobilecdn.kugou.com/api/v3/search/song?format=json&keyword={}&page=1&pagesize=4",
        urlencoding::encode(&q)
    );
    let Ok(res) = client
        .get(&search_url)
        .header("User-Agent", "Mozilla/5.0")
        .timeout(Duration::from_millis(4500))
        .send()
        .await
    else {
        return Vec::new();
    };
    let Ok(json) = res.json::<Value>().await else {
        return Vec::new();
    };
    let Some(songs) = json.pointer("/data/info").and_then(|v| v.as_array()) else {
        return Vec::new();
    };
    for song in songs.iter().take(3) {
        let song_name = song.get("songname").and_then(|v| v.as_str()).unwrap_or("");
        let artist_name = song
            .get("singername")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .replace('、', ", ");
        let hash = song.get("hash").and_then(|v| v.as_str()).unwrap_or("");
        let dur_sec = song.get("duration").and_then(|v| v.as_f64()).unwrap_or(0.0);
        if song_name.is_empty() || hash.is_empty() {
            continue;
        }
        let probe = LrcRecord {
            id: None,
            track_name: Some(song_name.to_string()),
            artist_name: Some(artist_name.clone()),
            album_name: None,
            duration: Some(dur_sec),
            synced_lyrics: Some("check".to_string()),
            plain_lyrics: None,
            source: Some("kugou".to_string()),
        };
        if !is_strict_match(&probe, core_title, raw_title, clean_a, duration) {
            continue;
        }
        let kw = format!("{} - {}", song_name, artist_name);
        let lrc_search_url = format!(
            "https://lyrics.kugou.com/search?ver=1&man=yes&client=pc&keyword={}&duration={}&hash={}",
            urlencoding::encode(&kw),
            (dur_sec * 1000.0).round() as i64,
            urlencoding::encode(hash)
        );
        let Ok(ls_res) = client
            .get(&lrc_search_url)
            .header("User-Agent", "Mozilla/5.0")
            .timeout(Duration::from_millis(4500))
            .send()
            .await
        else {
            continue;
        };
        let Ok(ls_json) = ls_res.json::<Value>().await else {
            continue;
        };
        let Some(cand) = ls_json
            .get("candidates")
            .and_then(|v| v.as_array())
            .and_then(|arr| arr.first())
        else {
            continue;
        };
        let cand_id = cand
            .get("id")
            .and_then(|v| v.as_str().map(|s| s.to_string()).or_else(|| v.as_u64().map(|n| n.to_string())))
            .unwrap_or_default();
        let accesskey = cand.get("accesskey").and_then(|v| v.as_str()).unwrap_or("");
        if cand_id.is_empty() || accesskey.is_empty() {
            continue;
        }
        let dl_url = format!(
            "https://lyrics.kugou.com/download?ver=1&client=pc&id={}&accesskey={}&fmt=lrc&charset=utf8",
            urlencoding::encode(&cand_id),
            urlencoding::encode(accesskey)
        );
        let Ok(dl_res) = client
            .get(&dl_url)
            .header("User-Agent", "Mozilla/5.0")
            .timeout(Duration::from_millis(4500))
            .send()
            .await
        else {
            continue;
        };
        let Ok(dl_json) = dl_res.json::<Value>().await else {
            continue;
        };
        let Some(b64) = dl_json.get("content").and_then(|v| v.as_str()) else {
            continue;
        };
        let Some(bytes) = decode_base64(b64) else {
            continue;
        };
        let Ok(decoded_raw) = String::from_utf8(bytes) else {
            continue;
        };
        let cleaned = clean_asian_lrc(&decoded_raw);
        if cleaned.len() < 30 {
            continue;
        }
        let is_synced = cleaned.contains('[') && cleaned.contains(':') && cleaned.contains(']');
        return vec![LrcRecord {
            id: cand.get("id").cloned(),
            track_name: Some(song_name.to_string()),
            artist_name: Some(artist_name),
            album_name: None,
            duration: Some(dur_sec),
            synced_lyrics: if is_synced { Some(cleaned.clone()) } else { None },
            plain_lyrics: if is_synced { None } else { Some(cleaned) },
            source: Some("kugou".to_string()),
        }];
    }
    Vec::new()
}

async fn fetch_qqmusic_candidates(
    state: &Arc<AppState>,
    raw_title: &str,
    core_title: &str,
    clean_a: &str,
    duration: Option<f64>,
) -> Vec<LrcRecord> {
    if core_title.is_empty() {
        return Vec::new();
    }
    let client = state.client().await;
    let search_url = format!(
        "https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg?is_xml=0&key={}",
        urlencoding::encode(core_title)
    );
    let Ok(res) = client
        .get(&search_url)
        .header("Referer", "https://y.qq.com/")
        .header("User-Agent", "Mozilla/5.0")
        .timeout(Duration::from_millis(4500))
        .send()
        .await
    else {
        return Vec::new();
    };
    let Ok(json) = res.json::<Value>().await else {
        return Vec::new();
    };
    let Some(songs) = json
        .pointer("/data/song/itemlist")
        .and_then(|v| v.as_array())
    else {
        return Vec::new();
    };
    for song in songs.iter().take(4) {
        let song_name = song.get("name").and_then(|v| v.as_str()).unwrap_or("");
        let artist_name = song
            .get("singer")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .replace('/', ", ");
        let mid = song.get("mid").and_then(|v| v.as_str()).unwrap_or("");
        if song_name.is_empty() || mid.is_empty() {
            continue;
        }
        let probe = LrcRecord {
            id: None,
            track_name: Some(song_name.to_string()),
            artist_name: Some(artist_name.clone()),
            album_name: None,
            duration: None,
            synced_lyrics: Some("check".to_string()),
            plain_lyrics: None,
            source: Some("qqmusic".to_string()),
        };
        if !is_strict_match(&probe, core_title, raw_title, clean_a, duration) {
            continue;
        }
        let lrc_url = format!(
            "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid={}&format=json&nobase64=1",
            urlencoding::encode(mid)
        );
        let Ok(lrc_res) = client
            .get(&lrc_url)
            .header("Referer", "https://y.qq.com/")
            .header("User-Agent", "Mozilla/5.0")
            .timeout(Duration::from_millis(4500))
            .send()
            .await
        else {
            continue;
        };
        let Ok(lrc_json) = lrc_res.json::<Value>().await else {
            continue;
        };
        let raw_lrc = lrc_json
            .get("lyric")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .trim();
        let cleaned = clean_asian_lrc(raw_lrc);
        if cleaned.len() < 30 {
            continue;
        }
        let is_synced = cleaned.contains('[') && cleaned.contains(':') && cleaned.contains(']');
        return vec![LrcRecord {
            id: song.get("id").cloned(),
            track_name: Some(song_name.to_string()),
            artist_name: Some(artist_name),
            album_name: None,
            duration,
            synced_lyrics: if is_synced { Some(cleaned.clone()) } else { None },
            plain_lyrics: if is_synced { None } else { Some(cleaned) },
            source: Some("qqmusic".to_string()),
        }];
    }
    Vec::new()
}

async fn fetch_lyrics_ovh_candidate(
    state: &Arc<AppState>,
    core_title: &str,
    primary_a: &str,
    duration: Option<f64>,
) -> Option<LrcRecord> {
    if core_title.is_empty() || primary_a.is_empty() {
        return None;
    }
    let client = state.client().await;
    let url = format!(
        "https://api.lyrics.ovh/v1/{}/{}",
        urlencoding::encode(primary_a),
        urlencoding::encode(core_title)
    );
    let res = client
        .get(&url)
        .header("User-Agent", "KhangMusic/6.0")
        .timeout(Duration::from_secs(4))
        .send()
        .await
        .ok()?;
    if !res.status().is_success() {
        return None;
    }
    let json = res.json::<Value>().await.ok()?;
    let raw_plain = json
        .get("lyrics")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .replace("\r\n", "\n")
        .trim()
        .to_string();
    if raw_plain.len() < 40 {
        return None;
    }
    Some(LrcRecord {
        id: None,
        track_name: Some(core_title.to_string()),
        artist_name: Some(primary_a.to_string()),
        album_name: None,
        duration,
        synced_lyrics: None,
        plain_lyrics: Some(raw_plain),
        source: Some("lyrics-ovh".to_string()),
    })
}

pub async fn fetch_lyrics(
    state: &Arc<AppState>,
    title: &str,
    artist: &str,
    duration: Option<f64>,
    track_id: Option<&str>,
) -> Vec<LrcRecord> {
    let core_title = clean_yt_title_for_lyrics(title, artist);
    let clean_a = clean_artist(artist);
    let primary_a = RE_ARTIST_SPLIT
        .split(&clean_a)
        .next()
        .unwrap_or(&clean_a)
        .trim()
        .to_string();

    let cache_key = track_id
        .filter(|s| !s.is_empty())
        .map(|s| format!("id:{}", s))
        .unwrap_or_else(|| format!("q:{}::{}", norm_text(&core_title), norm_text(&primary_a)));

    if let Some(cached) = state.lyrics_cache.read().await.get(&cache_key) {
        return cached.clone();
    }

    // Resolve video_id quickly if known from track_id or caches (no extra search burst!)
    let mut vid_opt: Option<String> = track_id.and_then(|id| id.strip_prefix("yt-").map(|s| s.to_string()));
    if vid_opt.is_none() {
        if let Some(id) = track_id {
            if let Some(c) = state.stream_cache.read().await.get(id) {
                vid_opt = c.video_id.clone();
            }
            if vid_opt.is_none() {
                if let Some(e) = state.video_id_cache.read().await.get(id) {
                    vid_opt = Some(e.video_id.clone());
                }
            }
        }
    }
    let target_lang = youtube::detect_language(title, artist, None);

    let yt_timed_fut = async {
        match vid_opt.as_deref() {
            Some(vid) if !vid.starts_with("sc-") => {
                youtube::fetch_yt_timedtext_lrc(state, vid, target_lang).await
            }
            _ => None,
        }
    };
    let ytm_lyrics_fut = async {
        match vid_opt.as_deref() {
            Some(vid) if !vid.starts_with("sc-") => {
                youtube::fetch_ytm_lyrics(state, vid).await
            }
            _ => None,
        }
    };

    let (lrclib_res, kugou_res, netease_res, qqmusic_res, yt_timed_opt, ytm_opt, ovh_opt) = tokio::join!(
        fetch_lrclib_candidates(state, title, &core_title, &clean_a, &primary_a, duration),
        fetch_kugou_candidates(state, title, &core_title, &clean_a, &primary_a, duration),
        fetch_netease_candidates(state, title, &core_title, &clean_a, &primary_a, duration),
        fetch_qqmusic_candidates(state, title, &core_title, &clean_a, duration),
        yt_timed_fut,
        ytm_lyrics_fut,
        fetch_lyrics_ovh_candidate(state, &core_title, &primary_a, duration)
    );

    let mut out: Vec<LrcRecord> = Vec::new();
    let has_sync = |r: &LrcRecord| r.synced_lyrics.as_deref().is_some_and(|s| !s.is_empty());

    // Priority order (synced): LRCLIB -> Kugou -> NetEase -> QQ Music -> YT TimedText -> YTM
    for r in lrclib_res.iter().filter(|r| has_sync(r)) {
        out.push(r.clone());
    }
    for r in kugou_res.iter().filter(|r| has_sync(r)) {
        out.push(r.clone());
    }
    for r in netease_res.iter().filter(|r| has_sync(r)) {
        out.push(r.clone());
    }
    for r in qqmusic_res.iter().filter(|r| has_sync(r)) {
        out.push(r.clone());
    }
    if let Some(lrc_text) = yt_timed_opt {
        out.push(LrcRecord {
            id: None,
            track_name: Some(core_title.clone()),
            artist_name: Some(clean_a.clone()),
            album_name: None,
            duration,
            synced_lyrics: Some(lrc_text),
            plain_lyrics: None,
            source: Some("youtube-timedtext".to_string()),
        });
    }
    let ytm_plain_later = if let Some((synced, plain)) = ytm_opt {
        let is_sync = synced.as_deref().is_some_and(|s| !s.is_empty());
        if is_sync {
            out.push(LrcRecord {
                id: None,
                track_name: Some(core_title.clone()),
                artist_name: Some(clean_a.clone()),
                album_name: None,
                duration,
                synced_lyrics: synced,
                plain_lyrics: plain,
                source: Some("youtube-music".to_string()),
            });
            None
        } else {
            plain.filter(|s| !s.is_empty())
        }
    } else {
        None
    };

    // Priority order (plain): LRCLIB -> YTM -> Lyrics.ovh -> NetEase -> Kugou -> QQ Music
    for r in lrclib_res.iter().filter(|r| !has_sync(r)) {
        out.push(r.clone());
    }
    if let Some(plain) = ytm_plain_later {
        out.push(LrcRecord {
            id: None,
            track_name: Some(core_title.clone()),
            artist_name: Some(clean_a.clone()),
            album_name: None,
            duration,
            synced_lyrics: None,
            plain_lyrics: Some(plain),
            source: Some("youtube-music".to_string()),
        });
    }
    if let Some(ovh) = ovh_opt {
        out.push(ovh);
    }
    for r in netease_res.iter().filter(|r| !has_sync(r)) {
        out.push(r.clone());
    }
    for r in kugou_res.iter().filter(|r| !has_sync(r)) {
        out.push(r.clone());
    }
    for r in qqmusic_res.iter().filter(|r| !has_sync(r)) {
        out.push(r.clone());
    }

    if !out.is_empty() {
        let mut cache = state.lyrics_cache.write().await;
        if cache.len() >= 150 {
            if let Some(k) = cache.keys().next().cloned() {
                cache.remove(&k);
            }
        }
        cache.insert(cache_key, out.clone());
    }
    out
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TranslateLyricsResult {
    pub detected_lang: String,
    pub translated_lines: Vec<String>,
    pub romanized_lines: Vec<String>,
}

fn parse_gtx_response(json: &Value) -> (String, String, String) {
    let detected = json
        .get(2)
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let mut translated = String::new();
    let mut romanized = String::new();
    if let Some(segs) = json.get(0).and_then(|v| v.as_array()) {
        for seg in segs {
            if let Some(t) = seg.get(0).and_then(|v| v.as_str()) {
                translated.push_str(t);
            }
            if let Some(rm) = seg.get(3).and_then(|v| v.as_str()) {
                let rmt = rm.trim();
                if !rmt.is_empty() {
                    if !romanized.is_empty() {
                        romanized.push(' ');
                    }
                    romanized.push_str(rmt);
                }
            }
        }
    }
    (detected, translated, romanized)
}

pub async fn translate_lyrics(
    state: &Arc<AppState>,
    lines: Vec<String>,
    target_lang: &str,
) -> TranslateLyricsResult {
    let target = if target_lang.trim().is_empty() {
        "vi"
    } else {
        target_lang.trim()
    };
    let n = lines.len();
    let mut translated_lines = vec![String::new(); n];
    let mut romanized_lines = vec![String::new(); n];
    let mut detected_lang = String::new();

    if n == 0 {
        return TranslateLyricsResult {
            detected_lang,
            translated_lines,
            romanized_lines,
        };
    }

    let non_empty: Vec<(usize, &str)> = lines
        .iter()
        .enumerate()
        .filter_map(|(i, s)| {
            let t = s.trim();
            if t.is_empty() {
                None
            } else {
                Some((i, t))
            }
        })
        .collect();

    if non_empty.is_empty() {
        return TranslateLyricsResult {
            detected_lang,
            translated_lines,
            romanized_lines,
        };
    }

    let client = state.client().await;
    // Split into safe chunks <= 28 lines or <= 1700 chars so GTX URL never hits length limits
    let mut chunks: Vec<Vec<(usize, &str)>> = Vec::new();
    let mut cur: Vec<(usize, &str)> = Vec::new();
    let mut cur_len = 0usize;
    for item in non_empty {
        let item_len = item.1.chars().count() + 1;
        if !cur.is_empty() && (cur.len() >= 28 || cur_len + item_len > 1700) {
            chunks.push(cur);
            cur = Vec::new();
            cur_len = 0;
        }
        cur_len += item_len;
        cur.push(item);
    }
    if !cur.is_empty() {
        chunks.push(cur);
    }

    for chunk in chunks {
        let joined = chunk
            .iter()
            .map(|(_, s)| s.replace('\n', " "))
            .collect::<Vec<_>>()
            .join("\n");
        let url = format!(
            "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl={}&dt=t&dt=rm&q={}",
            urlencoding::encode(target),
            urlencoding::encode(&joined)
        );
        let Ok(res) = client
            .get(&url)
            .header("User-Agent", "Mozilla/5.0")
            .timeout(Duration::from_secs(7))
            .send()
            .await
        else {
            continue;
        };
        if !res.status().is_success() {
            continue;
        }
        let Ok(json) = res.json::<Value>().await else {
            continue;
        };
        let (det, trans_all, rom_all) = parse_gtx_response(&json);
        if detected_lang.is_empty() && !det.is_empty() {
            detected_lang = det;
        }
        let t_parts: Vec<&str> = trans_all.split('\n').collect();
        for (pos, (orig_idx, _)) in chunk.iter().enumerate() {
            if let Some(tp) = t_parts.get(pos) {
                translated_lines[*orig_idx] = tp.trim().to_string();
            }
        }
        // Per-line romanization when segment count aligns or single-line returned
        if !rom_all.is_empty() {
            if let Some(segs) = json.get(0).and_then(|v| v.as_array()) {
                let mut rom_per_line: Vec<String> = vec![String::new(); chunk.len()];
                let mut line_cursor = 0usize;
                for seg in segs {
                    let src_part = seg.get(1).and_then(|v| v.as_str()).unwrap_or("");
                    let rm_part = seg.get(3).and_then(|v| v.as_str()).unwrap_or("").trim();
                    if !rm_part.is_empty() && line_cursor < rom_per_line.len() {
                        if !rom_per_line[line_cursor].is_empty() {
                            rom_per_line[line_cursor].push(' ');
                        }
                        rom_per_line[line_cursor].push_str(rm_part);
                    }
                    line_cursor += src_part.matches('\n').count();
                }
                for (pos, (orig_idx, _)) in chunk.iter().enumerate() {
                    romanized_lines[*orig_idx] = rom_per_line[pos].trim().to_string();
                }
            }
        }
    }

    TranslateLyricsResult {
        detected_lang,
        translated_lines,
        romanized_lines,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_parse_gtx_translate_response() {
        let vi_to_en = serde_json::json!([
            [
                ["One rainy afternoon\n", "Một chiều mưa\n", null, null],
                ["We have to lose each other", "Đành phải mất nhau", null, null]
            ],
            null,
            "vi"
        ]);
        let (det, tr, rm) = parse_gtx_response(&vi_to_en);
        assert_eq!(det, "vi");
        assert_eq!(tr, "One rainy afternoon\nWe have to lose each other");
        assert_eq!(rm, "");

        let ko_to_vi = serde_json::json!([
            [
                ["Chúng ta đã yêu nhau\n", "사랑을 했다\n", null, null],
                [null, null, null, "salang-eul haessda"]
            ],
            null,
            "ko"
        ]);
        let (det2, tr2, rm2) = parse_gtx_response(&ko_to_vi);
        assert_eq!(det2, "ko");
        assert!(tr2.contains("Chúng ta đã yêu nhau"));
        assert_eq!(rm2, "salang-eul haessda");
    }

    #[test]
    fn test_clean_yt_title_strips_pipe_artist_and_mv_tags() {
        assert_eq!(
            clean_yt_title_for_lyrics(
                "SƠN TÙNG M-TP | CHÚNG TA CỦA TƯƠNG LAI | OFFICIAL MUSIC VIDEO",
                "Sơn Tùng M-TP Official"
            ),
            "CHÚNG TA CỦA TƯƠNG LAI"
        );
        assert_eq!(
            clean_yt_title_for_lyrics(
                "WREN EVANS - TỪNG QUEN | OFFICIAL AUDIO",
                "Wren Evans Official"
            ),
            "TỪNG QUEN"
        );
    }

    #[test]
    fn test_decode_base64_and_clean_asian_lrc() {
        let sample = "\u{feff}[id:$00000000]\n[ti:Test]\n[ar:Artist]\n[offset:0]\n[00:12.00]I&apos;m flying &amp; singing\n";
        let cleaned = clean_asian_lrc(sample);
        assert_eq!(cleaned, "[00:12.00]I'm flying & singing");
        let b64 = "WzAwOjEyLjAwXUhleQ==";
        let decoded = String::from_utf8(decode_base64(b64).unwrap()).unwrap();
        assert_eq!(decoded, "[00:12.00]Hey");
    }

    #[tokio::test]
    async fn test_live_lyrics_five_famous_dirty_yt_titles() {
        let tmp = std::env::temp_dir().join(format!("khang_lyrics_test_{}", std::process::id()));
        let state = Arc::new(AppState::new(tmp.join("data"), tmp.join("cache")));
        let cases = [
            ("yt-zoEtcR5EW08", "SƠN TÙNG M-TP | CHÚNG TA CỦA TƯƠNG LAI | OFFICIAL MUSIC VIDEO", "Sơn Tùng M-TP Official", Some(276.0)),
            ("yt-zepHPnUDROE", "WREN EVANS - TỪNG QUEN | OFFICIAL AUDIO", "Wren Evans Official", Some(174.0)),
            ("yt-kPa7bsKwL-c", "Lady Gaga, Bruno Mars - Die With A Smile (Official Music Video)", "Lady Gaga", Some(252.0)),
            ("yt-0yrBnQjpEcc", "Tìm Em - Quốc Thiên ft. HNGLE | Live Concert SKYNOTE 2026", "Quốc Thiên Official", Some(277.0)),
            ("", "Nếu Lúc Đó (feat. 2pillz) | Official Music Video", "tlinh Official", Some(264.0)),
        ];
        for (id, title, artist, dur) in cases {
            let tid = if id.is_empty() { None } else { Some(id) };
            let res = fetch_lyrics(&state, title, artist, dur, tid).await;
            let sources: Vec<&str> = res
                .iter()
                .filter_map(|r| r.source.as_deref())
                .collect();
            let best = res.first();
            println!(
                "[LYRICS TEST] {} | count={} sources={:?} bestSource={:?} synced={}",
                title,
                res.len(),
                sources,
                best.and_then(|r| r.source.as_deref()),
                best.is_some_and(|r| r.synced_lyrics.as_deref().is_some_and(|s| !s.is_empty()))
            );
            assert!(!res.is_empty(), "Expected lyrics for {}", title);
        }
        let kg = fetch_kugou_candidates(
            &state,
            "Die With A Smile",
            "Die With A Smile",
            "Lady Gaga",
            "Lady Gaga",
            Some(252.0),
        )
        .await;
        println!(
            "[KUGOU LIVE] count={} synced={}",
            kg.len(),
            kg.first()
                .is_some_and(|r| r.synced_lyrics.as_deref().is_some_and(|s| !s.is_empty()))
        );
        assert!(
            kg.iter().any(|r| r.synced_lyrics.as_deref().is_some_and(|s| !s.is_empty())),
            "Expected Kugou to return synced LRC for Die With A Smile"
        );
    }
}
