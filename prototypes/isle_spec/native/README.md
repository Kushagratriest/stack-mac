# Isle native bridges

Starting code for the parts the web prototype can't do itself. None of it is compiled or tested yet. Each file is self-contained and commented with how it plugs in.

| File | What it does |
| --- | --- |
| `macos/NotchGeometry.swift` | Reads the real notch at launch and on every display change, so nothing is built around a guessed size |
| `macos/VideoBridge.swift` | Miniplayer on macOS: Isle's own player with system PiP for unprotected video; drives Safari/native PiP via MediaRemote for protected video |
| `macos/BrowserHost.swift` | Native messaging host: the bridge between the Chrome / Edge / Arc extension and Isle |
| `extension/` | Manifest V3 extension: finds the playing video, enters PiP, and reports play state, position and duration to Isle |
| `windows/VideoBridge.cs` | Windows: controls any player via GlobalSystemMediaTransportControls; its own player uses CompactOverlay |

## How video reaches the miniplayer

```
Netflix / Disney+ / Prime (DRM)   ->  the player's own PiP   ->  Isle controls it (never captures pixels)
YouTube / local / anime sites     ->  Isle's own AVPlayer    ->  Isle's miniplayer, with full control
Chrome / Edge / Arc tab           ->  extension              ->  BrowserHost  ->  Isle (XPC)
```

## Install the extension (development)

1. Load `extension/` as an unpacked extension in `chrome://extensions`.
2. Copy its ID into `com.isle.bridge.json` (`allowed_origins`).
3. Copy `com.isle.bridge.json` to `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/` (Arc and Edge have their own folders), with `path` pointing at the built `BrowserHost` binary.
