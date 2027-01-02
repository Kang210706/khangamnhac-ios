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

## v6.2.0 (Build 21) Improvements
- **Zero-Dependency Color Extractor**: Dropped discontinued `palette_generator 0.3.3+7` in favor of pure Flutter/Dart `ArtworkColorExtractor` (24×24 `ResizeImage` RGBA, 12 hue buckets, HSL `darkMuted`).
- **Dead Code Cleanup & Modular Splits**: Removed 774 dead legacy Dart InnerTube lines in `lib/services/music_api_service.dart` (restoring `_computeSmartScore` & verifying clean UTF-8 encoding across `lib/`), split `app_state.dart` via `part 'app_state_library_part.dart'`, and split `now_playing_screen.dart` into `now_playing/now_playing_queue_sheet.dart` and `now_playing/now_playing_lyrics_view.dart` (net -619 lines in `now_playing_screen.dart`).
- **Queue, Playlist Edit, Speed Split & Lyric Offset**: Added drag-to-reorder Up Next & custom playlists (`ReorderableListView`), playlist rename & local cover picker (copied into `ApplicationDocumentsDirectory`, rendered via `ArtworkImage` `file://` support), Podcast/Music split playback speed (`0.75x–2.0x`; Podcasts persist to `khang_podcast_speed_v1`, Music resets to `1.0x`), and per-track Hive lyric sync offset (`-15s..+15s` synced across inline card & expanded lyrics sheet).
- **Smart Offline Mode & UI Polish**: Added zero-dependency `ConnectivityService` (cancellable 3s lookup timeout timer so tests/disposal leak 0 timers; 20s periodic probe only while offline) + top `_OfflineModeBanner` pill linking directly to Offline Downloads. Stripped unnecessary borders across Home & Library for monochrome Apple Music minimalism.
- **Bug Caught in Verification**: Restored UTF-8 encoding in `music_api_service.dart` and `now_playing_screen.dart` after earlier PowerShell line-trimming, ensured `audio_handler.dart` compares `_activePlayer.speed` against `_playbackSpeed` before skipping `setSpeed`, and added `addTearDown(state.dispose)` in `privacy_consent_test.dart` (`PrivacyPolicySheet` doesn't watch `appStateProvider`).
- **Verified Metrics (2027-01-02)**: `flutter analyze` `No issues found!`, `flutter test` **55/55 passed** (incl. new `test/v620_upgrades_test.dart`), `cargo test --manifest-path rust/khang_core/Cargo.toml` **10/10 passed in 11.90s**, cyan hex scan (`38BDF8|0284C7`) **0 hits**, mojibake scan **0 hits**.

## v6.3.0 (Build 22) Improvements
- **Đợt 1 — Gestures & Apple Music Player Bar (8/8)**:
  - Exposed `bufferedPositionStream` / `bufferedPositionProvider` (`audio_handler.dart`, `app_state.dart`).
  - Upgraded `TrackScrubberWidget` (`now_playing_screen.dart`): 44px Apple HIG hit area, idle capsule track expanding `5px → 9.5px` while dragging with buffered progress layer & glow, 450ms pending-seek lock (eliminates snap-back glitch), `onHorizontalDragCancel` recovery, edge haptics, and tappable `total ↔ -remaining` timer toggle.
  - Upgraded Now Playing sheet vertical drag-to-dismiss (dynamic scrim fade + scale `1.0 → 0.955` + dynamic corner radius + velocity `SpringSimulation` + draggable from controls when scroll is at top), artwork horizontal swipe (`SpringSimulation` snap-back + subtle tilt + fading skip hints + threshold haptic), unified Apple Music haptics across controls, Play/Pause & Like `AnimatedSwitcher` morphs.
  - Upgraded `MiniPlayer` (`ValueNotifier<Offset>` zero-rebuild drag following both X and Y axes without rebuilding `BackdropFilter` + directional track title/artist `AnimatedSwitcher`), dock slide-up entrance (`AnimatedSize` + `AnimatedSwitcher`), and `_AppleTabItem` press scale (`0.88`).
- **Đợt 2 — Definitive Playback Fix**:
  - **iOS `MTAudioProcessingTap` root-cause fix (`AppDelegate.swift`)**: Guarded `KhangItemTapInstaller.tryInstallTap` with `guard KhangIosDspCenter.shared.isAnyEffectActive() else { return }` so `item.audioMix` stays `nil` when DSP is off (default), preventing `AVQueuePlayer` stalls while keeping on-demand DSP tap attachment intact. Added `NSAllowsLocalNetworking: true` to `Info.plist`.
  - **Apple CoreMedia / FFmpeg-compliant Multi-Chunk M4A (`m4a_muxer.rs`)**: Switched to 43 frames/chunk multi-chunk `stsc` + `stco` (`275` chunks for a 4m34s track instead of 1×4.4 MB chunk), ISO 14496-1 4-byte extended descriptor lengths (`0x80 0x80 0x80`), `ES_ID=0`, and `ftyp M4A / 0x00000200 / M4A isomiso2`. Verified with `ffprobe` + `ffmpeg -v error -f null -` (exit 0, 0 warnings).
  - **iOS Loopback Auto-Heal (`khang_core_ensure_alive`)**: Exported in `lib.rs` / `khang_core.h`, retained in `AppDelegate.keepRustCoreSymbols()`, gated by 5-symbol `nm -gU` CI check. Auto-rebinds dead loopback ports on app resume (`onAppLifecycleResumed`) and retries once transparently on `DioException` socket drops.
  - **Synchronous `localFilePath` & 3-Tier Fallback Ladder**: Committed `disk_cache::put_returning_path` synchronously before `/api/stream-meta` responds so Flutter plays directly via `AudioSource.file(...)` (zero loopback socket dependency for cached M4A!). Hardened `visitorData` (`m.youtube.com` + `/youtubei/v1/visitor_id`), 3× HLS segment retries (95% threshold), Tier 2 Google native `VISIONOS` `itag 140`/`139` range download (`mode=direct`), and Tier 3 direct `AVPlayer` native HLS `.m3u8` fallback.
- **Verified Metrics (2027-01-02)**: `cargo check` **0 warnings**, `cargo test` **12/12 passed (8.17s)**, `ffprobe`/`ffmpeg` **exit 0 (`stco_chunks: 275`)**, `flutter analyze` `No issues found! (3.3s)`, `flutter test` **58/58 passed** (incl. new `test/v630_gestures_and_playback_test.dart`), cyan hex scan **0 hits**, mojibake scan **0 hits**.
