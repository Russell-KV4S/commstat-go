
# CommStat Go

CommStat Go is a Flutter field companion for JS8Call on Android and iOS. The live radio path connects directly to JS8Call. The [CommStat desktop application](https://github.com/CommStat/CommStat) serves as a protocol reference.

## Connect to JS8Call

```sh
flutter pub get
flutter run
```

Enable the TCP API in JS8Call on the station computer. In CommStat Go, tap the status strip or open **⋮ → JS8Call connection** and enter the station's IP address or hostname and TCP port, typically 2442. The same connection screen works over a local network, a field hotspot, or Tailscale, with automatic reconnect and idle health checks. An Android emulator can reach a server on its host at `10.0.2.2`. On iOS, grant local network access when prompted.

## Follow the JS8Call log

Enable log writing in JS8Call, then use **File → Open log directory** on the station computer to locate `DIRECTED.TXT`. **DIRECTED.TXT is an advanced option that is hidden by default.** To show it, open **⋮ → About** and tap the logo 10 times. A "DIRECTED.TXT unlocked" message appears and **DIRECTED.TXT** is added to the **⋮** menu, where it stays. Then open **⋮ → DIRECTED.TXT** to link it in either of two ways:

- **Link DIRECTED.TXT** uses the phone's Files picker to select a synced or shared log once.
- **Link network share** connects directly to a shared folder such as `\\192.168.1.50\JS8Call\DIRECTED.TXT` over SMB (with optional credentials kept in the device's secure storage).

CommStat Go remembers the linked file, checks automatically for new lines (slowing down when idle or in the background to save battery), and catches up after reopening. It saves its byte position, skips records already received over TCP, and backfills quietly when you link a file or its contents are rotated. **Import a snapshot** is available for archived exports. TCP continues to handle live traffic and radio submission.

## Traffic, StatReps, Brevity, and Messages

- **Traffic & filters:** Receives JS8Call `RX.DIRECTED` events and keeps their original text. Filter with **All**, **Directed**, **Groups ▾** (managed under **⋮ → My groups**), and **More ▾** (`Command`, `Bulletin`, `Marquee`, `Check-in`, `Heartbeat`, `Message`), or use the app-bar **Search** icon. Every item wears a **Radio**, **Internet**, **Radio + Internet**, or **Local only** channel badge.
- **Headline feed:** Tap the **Headline feed** banner on Traffic (or open **Feed settings** from it) to choose Al Jazeera, AP News, BBC World, Fox News, NPR, Reuters (the same six as desktop CommStat), or a custom HTTPS RSS/Atom URL. Headlines rotate while Traffic is visible and are cached for offline viewing.
- **StatReps & Brevity:** The **StatReps** tab and **New StatRep** composer support the desktop 5.1 wire format (including `+` all-green compression) and legacy `F!301` and `F!304` frames. Choose **Radio**, **Radio + Internet**, **Internet**, or **Save locally only**, and use **Brevity code** to build 8-character V2.0 codes (with inline plain-English and full-verse decoding on detail views).
- **Messages (Mailbox):** The **Messages** tab provides **Inbox** and **Sent** folders with an unread badge, plus **New message** and quick-reply buttons to send `MSG` / `DM:` messages by radio, online, or both. A reply defaults to the way the message arrived.
- **RFI Watch Floor:** Open **⋮ → RFI Watch Floor** for desktop-compatible RFI tracking and Watch Floor coordination over the CommStat backbone: consolidated RFI threads (`{^%3}+` / `{^%3}-`) with **New**, **In Process**, **Not Closed**, and **Closed** status filters, UTC date and column filters, one-tap **I Got This** / **Answer** / **Close** / **Save to TX**, **Create RFI**, **Watch Floor Presence** (`WF CHECKIN` / `CHECKING OUT*`, 8-hour window with 7–8h reminder), **Watcher Notices** (`Notice*`), **Roster**, **Activity Report**, and **TX File** (`rfi_tx.txt`) builder.
- **Appearance & display:** Open **⋮ → Appearance** to choose from 16 themes (including **Follow system**), customize per-theme Accent/Background/Panel/Text colors, or toggle **Hide SNR** to omit dB figures and SNR-only replies from lists. Use **⋮ → Exit** to cleanly stop background operation and close the app.

## Offline & street map, notifications, background, and backbone

Open **Map** for station pins derived from grid-bearing traffic in the local log. The map uses the latest known grid for each station and colors pins by StatRep status. Tap a pin or open the station list to search by callsign/grid, see great-circle distance and bearing from **My grid square**, or press and hold a station to message it. Bundled Natural Earth tiles provide offline world context at zooms 0–3, with optional OpenStreetMap or custom HTTPS street tiles cached up to 300 MB (plus an **Offline map** area downloader for custom tile servers).

Open **⋮ → Notifications and backbone** to configure alerts, background operation, and optional backbone sync. Enter the operator callsign manually or leave it blank to use the callsign from JS8Call.

- **On-device alerts** cover priority/red StatReps, bulletins, and callsign mentions, with an **Alert on every StatRep** toggle for routine reports.
- **Keep running in the background** (Android) runs a `connectedDevice` foreground service with an ongoing notification (and **Exit** button) so JS8Call, log following, and alerts stay active with the screen off using brief wake-lock pulses.
- **CommStat backbone** is off by default. It polls `commstat.app` every three minutes while active, maintains independent report and message cursors, and offers **Sync now** plus explicit online publication.
- JS8Call TCP, log import, offline history, and the bundled map work with the backbone disabled.

Basemap data comes from [Natural Earth 1:110m countries](https://github.com/nvkelso/natural-earth-vector/blob/v5.1.2/geojson/ne_110m_admin_0_countries.geojson). To regenerate the bundled tiles, run `python tool/build_basemap.py` with Pillow installed.

## License

Copyright (C) 2026 KV4S. CommStat Go is free software under the [GNU General Public License](LICENSE), version 3 or later. It comes with no warranty. The Buy Me a Coffee button image (`assets/buy-me-a-coffee.png`) is theirs and is not covered by that license.

## Development and build

```sh
flutter analyze
flutter test
flutter build apk --debug
```

On Windows, Gradle writes Android intermediates under `%LOCALAPPDATA%/CommStatGo/android`. Finished Android packages appear under `build/app/outputs` in this project.

See the [JS8Call TCP API](https://js8call.com/JS8Call-improved/d7/d15/md_docs_2API.html) for request and event formats.
