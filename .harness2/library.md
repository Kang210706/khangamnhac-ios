# Khang Music Mobile — Harness² Improvement Library (v6.0.0+19)

## Architecture Upgrade
- Replaced legacy 6-client Dart playback pipeline + `youtube_explode_dart` + 4 overlapping Dart caches (`EncryptedSmartCacheService`, `ProgressiveAudioCacheService`, `HeadCacheService`, `LocalHybridAudioProxy`) with a single embedded pure-Rust core (`rust/khang_core/`) loaded via C-FFI and accessed over a token-gated Axum loopback server on `127.0.0.1:0`.
- Dropped 10 legacy Dart service files and 10 unused pub packages (including `youtube_explode_dart`).
- Kept offline downloads (`offline_music/`) and Hive user records intact.
- Preserved native iOS `MTAudioProcessingTap` DSP across all YouTube and SoundCloud tracks by remuxing HLS `itag 234` into progressive `.m4a` (`audio/mp4`) instead of serving `.m3u8`.

## Verified Probe Measurements (Rust Core `cargo test`, 2027-01-01)
- `SESSION WARM`: `639ms` (`ytKey=true`, `ytmKey=true`, `vis=true`)
- Cold search + pure-Rust HLS->M4A mux (5 tracks):
  - `tìm em hngle` (`PnGk00MuNM4`): search `574ms`, mux `897ms`, `4336KB`
  - `chúng ta của tương lai sơn tùng` (`UoXllQoqEBY`): search `473ms`, mux `759ms`, `3946KB`
  - `từng quen wren evans` (`YyAAvw8Qf2c`): search `677ms`, mux `601ms`, `2757KB`
  - `nếu lúc đó tlinh` (`27Q74nknDyk`): search `460ms`, mux `739ms`, `4170KB`
  - `die with a smile` (`e_RQznGBNLE`): search `468ms`, mux `1403ms`, `3049KB`
- Warm Disk LRU hit (`yt-PnGk00MuNM4`): `0ms`
- 7-source lyrics engine: 5/5 dirty YouTube titles returned `synced=true` (3-15 sources)
- Test suite (`cargo test --manifest-path rust/khang_core/Cargo.toml`): **10/10 passed in 7.30s**, 0 warnings.

## Critical Invariants & Lessons Learned
1. **Never use `strip = true` in Rust `Cargo.toml` for FFI libraries**: Changed to `strip = "debuginfo"` so `khang_core_start`, `khang_core_port`, `khang_core_token`, and `khang_core_stop` remain exported for `DynamicLibrary.process()` on iOS and `dlopen()` on Android.
2. **Prevent Xcode dead-code stripping**: Referenced all 4 C-FFI symbols inside `AppDelegate.keepRustCoreSymbols()` and called `_ = khang_core_port()` on launch, plus gated `.github/workflows/build_ios.yml` with `nm -gU` symbol verification.
3. **`RE_STS` must match exact 5 digits** (`(\d{5})\b`, fallback `20802`) and `upgrade_thumb_url` must handle `googleusercontent.com` / `ggpht.com` broadly to prevent 120×120 blurry covers.
4. **Desktop search/queue parity**: 3-tier Official Artist ranking in Rust is authoritative (iTunes is strictly appended below); `QueueCycle` preserves remaining upcoming tracks when tapping inside the queue and only replenishes when `remaining == 0`.
5. **Startup & UI perf**: Zero blocking cache/network awaits before `runApp()`; ~500ms pure-GPU `_AppleMinimalIntroOverlay`; Apple Music Obsidian palette (`#000000` / `#1C1C1E` / `#FA2D48`, zero `#38BDF8`/`#0284C7`); Home feed refresh deferred `520ms` until after intro.
6. **Settings IA**: Replaced 2,228-line single Settings screen with Apple Music grouped hierarchy + 4 dedicated sub-pages (`audio_effects_settings_page.dart`, `lyrics_sources_settings_page.dart`, `storage_network_settings_page.dart`, `privacy_about_settings_page.dart`).

## v6.1.0 (Build 20) Improvements
- **iOS Lock Screen Artwork Fix (`lockscreen_artwork_cache.dart` + `audio_handler.dart`)**: `AudioServicePlugin.m` on iOS only renders `MPMediaItemPropertyArtwork` from local `extras['artCacheFile']`. Added atomic JPEG/PNG magic-byte validated local caching (`<temp>/lockscreen_art/`, max 40 files) with fallback chain (`maxresdefault -> hq720 -> sddefault -> hqdefault -> fallback`), offline artwork priority, and `durationStream` preservation so artwork never drops on metadata updates.
- **Top-Pinned Modal Fix & Centered Apple Dialogs**: Added `alignment` & `heightFactor` to `ResponsiveCenter` so all bottom sheets anchor cleanly to `Alignment.bottomCenter`. Added `showAppleCenterDialog` for Sleep Timer, Crossfade (smooth 1–12s slider + toggle), Language picker, and Clear History confirmation.
- **Refined Monochrome Apple Music Settings**: Dropped colorful square icon badges across `SettingsScreen` and all 4 sub-pages in favor of sleek monochrome `CupertinoIcons`.
- **Listening History & Selected UX Upgrades**: Added `ListeningHistoryScreen` (date-grouped Today / Yesterday / Past 7 Days / Earlier + diacritic-aware search filter + swipe delete) accessible from Home header clock, Library card, and Search empty state. Added double-tap cover to Like/Unlike with heart pop animation on Now Playing, live filter fields inside Liked Songs & Offline Downloads, Resume Playback snapshot persistence across cold starts, early Autoplay replenishment (`remainingAfter <= 1`), and removed remaining blue tint from Home Spotlight banner.
