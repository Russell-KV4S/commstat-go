
# CommStat Go

CommStat Go is a Flutter field companion for JS8Call on Android and iOS. The live radio path connects directly to JS8Call. The [CommStat desktop application](https://github.com/CommStat/CommStat) serves as a protocol reference.

## Connect to JS8Call

```sh
flutter pub get
flutter run
```

Enable the TCP API in JS8Call on the station computer. In CommStat Go, open **Connection settings** and enter the station's IP address or hostname and TCP port, typically 2442. The same connection screen works over a local network, a field hotspot, or Tailscale. An Android emulator can reach a server on its host at `10.0.2.2`. On iOS, grant local network access when prompted.

While connected, **Connection settings → Station speed** shows the JS8Call speed and changes it to Slow, Normal, Fast, Turbo, or Ultra. The change applies to the station. CommStat Go asks you to clear any queued transmit text first, then reads the speed back to confirm. A station may not offer every speed.

## Follow the JS8Call log

Enable log writing in JS8Call, then use **File → Open log directory** on the station computer to locate `DIRECTED.TXT`. Make the live log available through the phone’s Files picker, for example with a shared folder or a file provider that keeps it updated. On the phone, open **Field tools → DIRECTED.TXT → Link DIRECTED.TXT** and select the log once.

CommStat Go remembers the linked file, checks for new lines about every five seconds while active, and catches up after reopening. It saves its position, skips records already received over TCP, and backfills quietly when you link a file or its contents are rotated. If a provider revokes access after the file moves, link it again. **Import a snapshot** is available for archived exports. TCP continues to handle live traffic and radio submission.

## Traffic and reports

- Traffic receives JS8Call `RX.DIRECTED` events and keeps their original text. Filters include StatReps, `CS?`, check-ins, heartbeats, messages prefixed with BULLETIN or MARQUEE, and desktop CommStat alert frames under Bulletin.
- Open **Headline feed** from the newspaper icon, then open **Feed settings**. Choose a preset or enter an HTTPS RSS or Atom URL. Traffic rotates the latest headlines after setup. The feed refreshes while the app is running and shows cached headlines when the source cannot be reached.
- The StatRep composer and viewer support the desktop 5.1 wire format, including all-green compression, and the legacy F!301 and F!304 frames recognized by the supplied desktop version. Those legacy frames carry their condition codes without a grid.
- **Save locally** records a report in SQLite. **Review and send** previews the wire text and checks the JS8Call callsign, selected station, and transmit text. The log records TCP submission. Use the station or an RF receiver to verify transmission and delivery.
- The local log and station settings persist across app launches. An enabled TCP connection retries automatically.

## Offline map, notifications, and backbone

Open **Map** for station pins derived from grid-bearing traffic in the local log. The map uses the latest known grid for each station and colors the pin by the latest StatRep status. Tap a pin or open **Station list** for the callsign, grid, and position time. Multiple stations at the same point share a pin. Positions are approximate Maidenhead cell centers. The bundled world tiles provide regional context at native zooms 0–3 and can be enlarged to inspect pins.

Open **Field tools → Notifications and backbone** to enable either feature. Enter the operator callsign manually or leave the field empty to use the callsign from JS8Call.

- **On-device alerts** cover new red or explicitly prioritized StatReps, bulletins, and callsign mentions. The app uses the phone's notification permission and can show alerts while it is running and receiving traffic.
- **CommStat backbone** is off by default. It sends the operator callsign to `commstat.app` to fetch traffic, maintains separate checkpoints for reports and messages, and offers **Sync now**. With the backbone enabled, **Review and publish online** publishes a StatRep 5.1 after confirmation. The local log retains history independently of desktop update and delete directives.
- JS8Call TCP, log import, offline history, and the map work with the backbone disabled.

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
