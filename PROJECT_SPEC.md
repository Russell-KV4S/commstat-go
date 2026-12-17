# CommStat Go — Project Specification & Engineering Guide

> 0.9.34+63 (2026-12-17): CommStat 6.2 support. Split Mode: the radio and Internet copies of a report, message or incident are merged and the fuller text is kept; new reports can add Internet-only detail. Alert words for the news feed. A link to the desktop user manual. Reports desktop 6.2, build 120, db 51.

> 0.9.33+62 (2026-12-16): desktop build 118 came out and the server answered every check with `program_update`. The backbone client now adopts the build number the server names (as it already did for `db_version`) and retries; nothing is downloaded or run.

> 0.9.32+61 (2026-12-13): warns when the backbone replies `0` to a send, and after 12 hours of checks with nothing new (either can mean the app is behind the desktop release).

> 0.9.31+60 (2026-12-13): the backbone request now reports desktop CommStat 6.0 (`db=49`, `build=116`), matching the updated reference desktop.

> 0.9.30+59 (2026-12-13): when the backbone does not confirm a published item, the app now shows the server's reply (long `ERR::` texts were hidden behind the generic message).

> 0.9.29+58 (2026-12-13): **Messages** are their own alert type and sound, apart from callsign mentions. A `MSG` addressed to the operator (or naming the callsign) alerts on the `messages` channel; other directed traffic naming the callsign stays on `mentions`.

> 0.9.28+57 (2026-12-13): **Notification sounds** (Notifications and backbone) lists priority StatReps, all StatReps, bulletins and callsign mentions with their current sound; tapping one opens that Android notification channel's settings, where the sound (built-in or the user's own) is chosen (`lib/alert_sounds.dart`, `AppEngine.kt`). Android 8+ only; checked on the emulator.
> **Desktop CommStat reference:** the desktop app source is `C:\Users\owner\OneDrive\Amateur Radio\COMMSTAT\commstat` (Python; `little_gucci.py`, `rfi.py`, `commsrvr_client.py`). The copy that used to sit in this folder was removed on December 11, 2026.
> 0.9.21+50 (December 11, 2026): DIRECTED.TXT stays hidden until 10 taps on the About logo, and that unlock is now documented in the README, store listing, tester guide and Play review notes (Google Play bars undocumented features).
> 0.9.19+48 (December 11, 2026): the StatRep and message delivery choice (Radio / Radio + Internet / Internet) is remembered; replies still start on the channel they arrived on.
> 0.9.18+47 (December 11, 2026): headline feed offers the same six presets as desktop (added AP News, Fox News, Reuters).
> 0.9.27+56 (December 12, 2026): the Flutter engine belongs to the process (`AppEngine.kt`), not the activity, while background operation is on, so checks and alerts continue when Android destroys the screen. An empty or "0" heartbeat reply means nothing new, as on the desktop.

> 0.9.17+46 (December 11, 2026): background operation holds a partial wake lock and a Wi-Fi lock while the service runs, so timers, the JS8Call socket and alerts are no longer delayed with the screen off (checked with dumpsys on the emulator; not tried on a phone).
> 0.9.15+44 (December 10, 2026): backbone `::STATREP-DELETE::` / `::MESSAGE-DELETE::` notices now remove the item, as on the desktop; Appearance example uses N0CALL.
> 0.9.14+43 (December 10, 2026): StatRep cards on Traffic and StatReps show a color summary (`lib/condition_summary.dart`).

> 0.9.13+42 (December 10, 2026): background setting kept across Exit and relaunch; backbone data block after MESSAGES:: no longer moves the message bookmark (DB v7 resets it once). Also: reports desktop DB version 47 and adopts a newer one from `db_update` (the server stopped sending traffic to 45); accepts and sends `WF CHECKING IN*`/`OUT*`. Debug APK only; Play still has 0.9.12.
### Cross-platform JS8Call & CommStat mobile field companion (Flutter / Android / iOS)

> **Last updated 2026-12-08.** **0.9.12+41** (latest source; `flutter analyze` clean, 63 tests pass; debug APK built (`commstat-go-0.9.12-debug.apk`); signed `0.9.12+41` bundle built 2026-12-08 and is the Closed testing - Alpha release, published to the closed test 2026-12-08 (Play shows 'Last published December 8'; production access is locked until 12 testers have opted in and the closed test has run 14 days, 0 opted in on 2026-12-09), submitted to Google for review on 2026-12-08 together with the first-time setup changes (15 changes: release, countries, testers group, store listing, app content, category); review typically takes up to 7 days.
> **Version highlights:** `0.9.22` the RFI Watch Floor (added in 0.9.12) was moved out of the release into the local branch `rfi-watch-floor`; it is not part of the public build. Earlier highlights are in `RELEASE.md`.

---

## 0. How to use this document (read first)

**Development is split between Claude Code and Google Antigravity.** Before changing anything, `git fetch` and read *both* agents' records:
1. `git log` and this spec (`commstat_go/PROJECT_SPEC.md`)
2. Workspace root handoff files (`../NEXT_STEPS.md`, `../PROJECT_MEMORY.md`, `../PLAY_ANSWERS_DRAFT.md`, `RELEASE.md`)
3. Claude memory: `D:\OneDrive - ALERT\Programs\Claude\Config\projects\D--OneDrive---ALERT-Programs-Claude-Projects-CommStat-Go\memory\`
4. Antigravity memory: `C:\Users\owner\.gemini\config\GEMINI.md`

After completing a version, update this spec, the root handoff files, and both memories, commit with the repository's configured noreply identity, and push `main` to `origin` without asking (never force-push).

1. **Authority order when sources disagree:** (1) the code and its tests, (2) this document, (3) everything else.
2. **Be honest about verification.** Distinguish unit/widget/emulator/build-verified behavior from live device, real JS8Call RF, real SMB share, live `commstat.app` backbone, and macOS/iOS testing. Do not describe unverified behavior as field-tested.
3. **Fixed bugs must stay fixed.** Pair every bug fix with a regression test (where testable) and a guard-rail rule in §6.

---

## 1. Project overview & scope

CommStat Go is an independent, offline-first Flutter mobile field companion for **JS8Call** and the **CommStat** ecosystem on **Android** and **iOS**:
- **App Name:** CommStat Go *(approved by upstream CommStat maintainer Manuel Ochoa, N0DDK, on December 5, 2026)*.
- **Production Package / Bundle ID:** `com.kv4s.commstatgo` (debug/profile builds retain `com.example.commstat_go` for upgrades to existing test installs).
- **License:** GNU GPL version 3 or later (`LICENSE`), hosted publicly at `https://github.com/Russell-KV4S/commstat-go` (branch `main`, rooted at `commstat_go/`). Note: `assets/buy-me-a-coffee.png` is Buy Me a Coffee's own button image and is excluded from the GPL license.
- **Core Design:** Direct JS8Call TCP JSON API (`RX.DIRECTED`, `TX.SEND_MESSAGE`) + `DIRECTED.TXT` live log following (Files picker or SMB 1/2.1 network share) with local SQLite persistence and bundled Natural Earth world basemap tiles. Optional `commstat.app` backbone sync & publication and optional HTTPS RSS/Atom headline feed and street map tiles.

---

## 2. Status & verification snapshot (`0.9.12+41`)

| Area | Implemented behavior | Verification state |
| --- | --- | --- |
| JS8Call TCP Client (`lib/js8_client.dart`) | Configurable host/port (default `2442`), auto-reconnect (up to 128 s backoff), idle 2-min health probe, query-timeout teardown, pause when backgrounded without Background Mode, `STATION.GET_CALLSIGN` + pre-TX `RX.GET_CALL_SELECTED` / `TX.GET_TEXT` checks | Unit-tested with loopback `ServerSocket`; earlier emulator test against stand-in server; **live shack JS8Call RF pending** |
| `DIRECTED.TXT` Native Follower (`lib/directed_follower.dart`, `DirectedFileAccess.kt`, `AppDelegate.swift`) | Native Files picker (Android SAF / iOS security-scoped bookmark), `stat` metadata fast-path + O(1) `FileChannel.position` seek, 64-byte anchor rotation/truncation detection, adaptive polling (5 s → 30 s; 60 s in background when TCP is online), error backoff (up to 5 min), quiet initial backfill & **Import a snapshot** | Snapshot import & log parsing unit-tested; **Android SAF / iOS bookmark live append & rotation pending** |
| SMB 1/2.1 Share Follower (`lib/smb_log.dart`) | Parses `\\SERVER\Share\DIRECTED.TXT` or `smb://...`, stores login in `flutter_secure_storage`, reuses `SmbConnect` with inner timeouts on `stat()`/`read()`, IP-vs-hostname error advice | Unit-tested for path parsing, JSON round-trip, and error messages; IP confirmed by owner (`0.8.4`); **live SMB share following pending** |
| Traffic Classifier, Search & Hide SNR (`lib/traffic.dart`, `lib/main.dart`, `lib/field_log.dart`) | Filters (`All`, `Directed`, `Groups ▾`, `More ▾`), app-bar text search, `Hide SNR` switch, `Radio` / `Internet` / `Radio + Internet` / `Local only` badges (`lib/channel_badge.dart`) | Unit-tested (`protocol_test.dart`, `channel_test.dart`); **real-device check pending** |
| StatRep 5.1 & Legacy `F!301`/`F!304` (`lib/statrep.dart`, `lib/report_form.dart`) | Compact 2-column form, `+` all-green compression, `Radio` / `Radio + Internet` / `Internet` / `Save locally only`, pre-send validation & aborted row cleanup | Unit-tested (`protocol_test.dart`); **live RF & backbone send pending** |
| Brevity V2.0 Builder & Decoder (`lib/brevity.dart`, `lib/brevity_screen.dart`) | Generates 8-char codes from bundled V2.0 lists (`1,2,3,4,5,9`), applies event defaults, decodes codes inline with full-verse narratives | Unit-tested (`brevity_test.dart`); **desktop V1.1 vs V2.0 confirmation on hold** |
| Messages / Mailbox & Saved Groups (`lib/mail_message.dart`, `lib/mailbox_screen.dart`, `lib/saved_groups.dart`) | `Inbox` & `Sent` folders, SQL `COUNT(*)` unread badge, saved `@GROUP` manager, `MSG ,ID,TEXT,{^%}` / `{^%3}` and `DM:` online delivery, `@GROUP` radio+online send, reply & message-sender shortcuts | Unit-tested (`mail_message_test.dart`, `groups_test.dart`); **live RF & backbone send pending** |
| Offline & Street Station Map (`lib/map_tiles.dart`, `lib/station_grid.dart`, `lib/station_map.dart`, `lib/offline_map_screen.dart`) | Bundled 85 Natural Earth tiles (zooms 0–3) + optional OSM/custom HTTPS street tiles cached up to 300 MB (FNV-1a folders, pooled `HttpClient`, in-flight dedup, antimeridian math), custom-server area downloader, `My grid square`, station search, great-circle distance & bearing | Unit-tested (`map_test.dart`); emulator-checked for OSM/cache/search/distance; **area download & real-device offline pending** |
| Headline Feed & Marquee (`lib/news_feed.dart`, `lib/news_marquee.dart`) | Opt-in HTTPS RSS/Atom presets (the desktop six: Al Jazeera, AP News, BBC World, Fox News, NPR, Reuters) or custom URL, pooled `HttpClient`, cached offline, rotates only while Traffic is visible | Code-complete; **live feed device check pending** |
| Alerts & Background Mode (`lib/field_alerts.dart`, `lib/background_mode.dart`, `KeepAliveService.kt`) | Priority StatReps, `Alert on every StatRep`, bulletins, callsign mentions (30-min window); Android `connectedDevice` foreground service with **Exit** action & bounded 5 s wake-lock pulses | Foreground service verified on Android 16 emulator (`0.6.1`); **0.9.6 pulse/Exit changes & real-phone battery/screen-off testing pending** |
| CommStat Backbone (`lib/backbone.dart`, `lib/station_session.dart`) | Opt-in 3-min foreground/alert polling, **Sync now**, independent `data`/`messages` cursors, pooled `HttpClient`, `CommStat Go/0.9.13` user-agent | Batch parsing unit-tested; **live `commstat.app` sync/publish pending** |
| Report & Block (`lib/moderation.dart`) | Report and Block buttons on received items (traffic detail, message detail); Report opens a prefilled email to the developer's Play contact address (`reportAddress`; copied to the clipboard if no email app) with an optional block; blocks stored in shared_preferences as base callsigns and applied in SQL (`entries`, `mailbox`, `unreadMailCount`, `stations`) and in `FieldAlerts`; menu > Blocked stations | Unit/widget-tested (`moderation_test.dart`); **real-device email intent pending** |
| Themes, About & Support (`lib/app_theme.dart`, `lib/about_screen.dart`, `lib/privacy_screen.dart`, `lib/support_card.dart`) | 16 themes + per-theme RGB/hex overrides & reset, About (`package_info_plus`), Privacy & data, optional Buy Me a Coffee card | Unit/widget-tested (`theme_colors_test.dart`, `about_test.dart`, `support_card_test.dart`) |

---

## 3. Repository layout, build & signing rules

- **Git root:** `commstat_go/` (`https://github.com/Russell-KV4S/commstat-go.git`, branch `main`).
- **Parent workspace (`CommStat Go/`):** Holds local handoff/planning docs (`NEXT_STEPS.md`, `PROJECT_MEMORY.md`, `PLAY_ANSWERS_DRAFT.md`, `CommStat Go — Project Plan & Architecture Overview.md`), `build-signed-release.ps1`, and the upstream reference checkout (`desktop reference (see above)/`).
- **Gitignored files inside `commstat_go/`:** `RELEASE.md`, `release-assets/STORE_LISTINGS.md`, `release-assets/PRIVACY_POLICY_DRAFT.md`, `release-assets/groups/`, `*.jks`, `*.keystore`, `*.p12`, `*.properties` (except `gradle.properties` and `gradle-wrapper.properties`).
- **Windows OneDrive Android Build Redirect:** Gradle intermediates live under `%LOCALAPPDATA%/CommStatGo/android` (configured in `android/build.gradle.kts` / `app/build.gradle.kts`) and finished APKs/AABs are mirrored to `commstat_go/build/app/outputs/`. Never move intermediates back into OneDrive.
- **JDK 21+ Requirement:** Android release lint crashes on Java 17. Always set:
  ```powershell
  $env:JAVA_HOME = 'E:\ProgramInstalls\Android Studio\jbr'
  $env:Path = "$env:JAVA_HOME\bin;$env:Path"
  $env:GRADLE_OPTS = '"-Dorg.gradle.java.home=E:\ProgramInstalls\Android Studio\jbr"'
  ```
- **Verification & Build Commands:**
  - `cd commstat_go; flutter pub get; flutter analyze; flutter test`
  - Debug APK: `flutter build apk --debug --dart-define=COMMSTAT_PRIVACY_POLICY_URL=https://russell-kv4s.github.io/commstat-go/privacy.html`
  - Signed Play AAB: `..\build-signed-release.ps1` (reads/creates upload key in `%USERPROFILE%\.commstatgo`, outside OneDrive & git).
- **Version Bumps:** Always bump `pubspec.yaml` (`version: x.y.z+code`) and `lib/backbone.dart` (`CommStat Go/x.y.z` User-Agent) together; Play Console rejects reused build codes.
- **Play & Apple Accounts:** Google Play Console account **RT App Works** (Play App Signing enabled, automatic installer protection off). **No paid Apple Developer Program** or App Store / TestFlight release unless recurring ~$100/yr donations cover the fee.

---

## 4. Wire protocols & data formats

- **JS8Call TCP JSON API (`lib/js8_client.dart`):**
  - Inbound: `RX.DIRECTED` (`FROM`, `TO`, `CMD`, `GRID`, `SNR`, `UTC`, `TEXT`, `EXTRA`, `value`). Trailing `♢`/`♦` stripped from `body` while preserved in `raw`.
  - Outbound queries/TX: `STATION.GET_CALLSIGN`, `RX.GET_CALL_SELECTED` (must be empty), `TX.GET_TEXT` (must be empty), `TX.SEND_MESSAGE`. Station speed control was intentionally removed in `0.7.5`.
- **`DIRECTED.TXT` (`lib/directed_log.dart`):** Tab/whitespace-delimited `YYYY-MM-DD HH:MM:SS <freq> <offset> <snr> <wire>`. `DirectedFollower` maintains a 64-byte trailing anchor to detect log truncation or rotation.
- **StatReps (`lib/statrep.dart`):**
  - **5.1:** `,GRID,SCOPE,ID,CODES_OR_PLUS,REMARKS,{&%}` (`{&%3}` when Internet-only; `+` compresses 12×`'1'` all-green). Sent on wire as `CALLSIGN: TARGET ,...`.
  - **Legacy:** `MSG F!301 <scope><8digits> <remarks>` and `MSG F!304 <8digits> <remarks>` (scope `'1'`).
- **Messages (`lib/mail_message.dart`):**
  - **CommStat format:** `MSG ,ID,TEXT,{^%}` (RF) or `{^%3}` (Internet), newlines encoded as `||`, printable ASCII, max 500 encoded chars.
  - **Direct Internet (`DM:`):** Direct messages sent to `datafeed-808585.php` are prefixed with `DM:` (`DM:<utc>\t0\t0\t30\t<raw>`). **Radio + Internet** is offered for any target (0.9.14, owner request); a reply defaults to the channel the message arrived on. Before 0.9.14 it was `@GROUP` only, matching the desktop app.
- **Brevity V2.0 (`lib/brevity.dart`):** 8-char `[123459][A-Z]{7}` (`list`, `event`, `phase`, `severity`, `impact`, `response`, `source`, `station`). Uses `assets/brevity/{1,2,3,4,5,9}.json`. Narratives `> 60` chars (e.g., List 9 Bible verses) are displayed in `BrevityDecodedView`.
- **CommStat Backbone (`lib/backbone.dart`):**
  - Pull: `GET https://commstat.app/heartbeat-808585.php?cs=<CALL>&id=<data>&msg=<msg>&qrz=0&db=49&build=116&version=6.0`. Administrative `::STATREP-DELETE::`, `::MESSAGE-DELETE::`, and `::DELIVERED::` records advance cursors without mutating local history.
  - Publish: `POST https://commstat.app/datafeed-808585.php` (`cs`, `data`); returns positive integer `serverId` or `ERR::...`.

---

## 5. Storage & state architecture

- **SQLite (`commstat_go.db`, `lib/field_log.dart`, schema v6, WAL + `synchronous=NORMAL`):**
  - v1: `traffic` (`traffic_by_time`, `traffic_by_kind`), `rig`
  - v2: `news_feed`, `stations`
  - v3: `traffic.source` (`traffic_by_wire`), `operator_settings`, `feed_cursor`, `traffic_links` (`source`, `identity`, `traffic_id`, `links_by_traffic`)
  - v4: `directed_follow` (`token`, `name`, `byte_offset`, `anchor`, `caught_up`)
  - v5: `mail_read` (`traffic_id`) + `MSG ` reclassification
  - v6: `operator_settings.all_reports`
- **`SharedPreferences`:** `theme`, `theme_colors`, `hide_snr`, `hide_heartbeats`, `hide_acks`, `saved_groups`, `last_report_target`, `last_report_grid`, `last_report_scope`, `last_report_delivery`, `last_mail_target`, `map_streets`, `map_tile_url`, `my_grid`, `blocked_stations`, `watch_floor_group`, `watch_floor_roster`, `watch_floor_notice_hours`.
- **`FlutterSecureStorage`:** `smb_directed_location` (JSON with SMB host/path/credentials).
- **Native Android `SharedPreferences` (`commstat_background`):** `enabled` boolean for `KeepAliveService`.
- **Disk Tile Cache (`map_tiles/<fnv1a-64>/<z>/<x>_<y>.tile`):** 300 MB LRU-by-mtime cap.

---

## 6. Battery & non-regression guard rails (do not undo)

1. **No permanent wake or Wi-Fi locks:** `KeepAliveService.kt` must NOT hold an indefinite `PARTIAL_WAKE_LOCK` or `WIFI_MODE_FULL_LOW_LATENCY`. Use only the `connectedDevice` foreground service plus bounded 5 s `pulseWakeLock` calls during background work.
2. **Android API 24–25 compatibility & Exit sync:** Guard `startForegroundService(intent)` with `Build.VERSION.SDK_INT >= Build.VERSION_CODES.O`. Notification **Exit** (`ACTION_STOP`) must notify Flutter (`stopped`) and call `finishAndRemoveTask()`.
3. **Zero-read `DIRECTED.TXT` polling:** Keep `DirectedFileAccess.kt` (`stat` + `ParcelFileDescriptor` + `FileChannel.position` O(1) seek) and `AppDelegate.swift` (`stat`) fast paths, plus `DirectedFollower` adaptive idle cadence (5 s → 30 s, 60 s in background when TCP is online) and exponential error backoff (up to 5 min).
4. **SMB timeout cleanup:** Keep `.timeout(...)` inside `SmbLogReader.read()` and `stat()` so timed-out sockets close and null `_connection` instead of wedging permanently.
5. **JS8Call half-open socket & background pause:** Keep `Js8Client` query-timeout `_lost()` teardown, 2-min idle `checkHealth()`, 128 s max retry backoff, and `setPaused(true)` when backgrounded without Background Mode.
6. **Backbone cursor & link integrity:** Keep `BackboneBatch.parse` staying on `BackboneStream.messages` across blank lines after `MESSAGES::`, and `FieldLog.markPublished` linking `messages:$serverId` for `TrafficKind.message`.
7. **Plain `MSG` classification:** Keep `TrafficEntry.fromPacket` checking structured `MSG ,...` first (excluding `{%%}`/`{%%3}` bulletins) and matching `HEARTBEAT`/`CHECK-IN` against unstripped `body` so `MSG CHECKING IN...` stays `TrafficKind.message`.
8. **SQLite PRAGMA rule:** Always execute `PRAGMA journal_mode=WAL` / `PRAGMA synchronous=NORMAL` with `db.rawQuery`, never `db.execute` (which throws on Android when a PRAGMA returns a row).
9. **Deterministic tile folders, pooling, & off-screen timer gating:** Keep 64-bit FNV-1a `tileFolderId` (never `String.hashCode`), unique `.part` write names, antimeridian `tilesIn`/`tileCount`, session-throttled `pruneIfNeeded`, shared `HttpClient` pooling across `map_tiles.dart`/`backbone.dart`/`news_feed.dart`, cached `BrevityData`, `IndexedStack` persistent tabs, and paused off-screen `NewsBanner`/`NewsMarquee`/backbone/UI timers.

---

## 7. Open & held items

- **Open for Google Play Closed Testing:**
  - Done in 0.9.7: in-app **Report** (`mailto:` to the Play contact address) and **Block** (local) tools for Play's UGC policy. Done December 7, 2026: 0.9.7 (36) replaced 0.9.6 in the draft.
  - Play Console declarations for post-`0.5.1` features: `FOREGROUND_SERVICE_CONNECTED_DEVICE` declaration saved December 7, 2026 ("Continuous data transfer to an external device", video https://youtube.com/shorts/hvwjjDYJyLU), Data safety re-check done December 7, 2026 (street map covered by Approximate location; Messages: other in-app messages added), content rating resubmitted with Report/Block = Yes (USK now 12+), Buy Me a Coffee card decision (keep vs. build-flag out on Play).
  - Done December 7, 2026: signed `0.9.7+36` `.aab` in the **Closed testing - Alpha** draft (saved, not sent for review). Still to finish: the testers' opt-in and sending for review (`commstat-go-testers@googlegroups.com`, 12+ testers for 14 days).
- **Held items (do not start unless the owner asks):**
  - Outreach message to upstream maintainer Manuel Ochoa (N0DDK): sent 2026-12-08 to commstat@proton.me; awaiting reply.
  - Live phone, JS8Call/RF, SMB share, notification, and `commstat.app` backbone testing.
