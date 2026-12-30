# LegacyRelay

LegacyRelay is an iOS browser with WebKit and Gecko support. It provides browser-session export and import for compatible applications and devices. A WebView-based Android version is in [Android/](Android/README.md).

## Session archives

LegacyRelay exports encrypted '.mgsession' files. Each archive uses a file-specific username and password, independent of the website account credentials. Argon2id derives the encryption key, and XChaCha20-Poly1305 authenticates and encrypts the session payload through libsodium 1.0.20. A new random salt and nonce are used for each export.

Each archive contains the site's cookies and, where a supported application needs them, site-specific browser storage records.

Some sites may ask you to log in again, and websites can revoke transferred sessions.

## Build requirements

- macOS with Xcode and an iPhoneOS SDK (tested with Xcode 13.4.1 and iPhoneOS 15.5 SDK)
- Python 3 and Git
- libsodium 1.0.20 source archive (downloaded and SHA256-verified by the build scripts)
- Rust, Cargo and the `aarch64-apple-ios` target for sideload JIT dependencies
- A GeckoView development SDK with `DevelopedGeckoView.framework/Headers` and `DevelopedGeckoView.framework/Modules`
- Compatible Reynard/Gecko runtime dependencies

The GeckoView development SDK can be provided using `LEGACYRELAY_GECKO_SDK` or placed in `BuildSupport/GeckoSDK/`. The build scripts reuse compatible local Gecko binaries or download the public upstream runtime components. You may need to add missing runtime files and headers yourself.

## Build

```bash
chmod +x Build.command BuildScripts/*.sh
./Build.command all
```

Individual variants:

```bash
./Build.command sideload
./Build.command trollstore
./Build.command webkit
```

Build outputs are written to `BuildProducts/`.

| Variant | Output | Engine |
| --- | --- | --- |
| Sideload | `LegacyRelay-Sideload.ipa` | Gecko and WebKit |
| TrollStore | `LegacyRelay-TrollStore.tipa` | Gecko and WebKit |
| WebKit-only | `LegacyRelay-WebKit.ipa` | WebKit |

All variants use the bundle identifier `com.zirka.legacyrelay`. Installing one replaces the other.

### Gecko in the background

When you leave the app while a Gecko page is open, for example to confirm a login in another app, LegacyRelay plays silent audio for up to five minutes so that iOS does not suspend the page. If iOS still closes the page process, the page is reopened automatically.

If something goes wrong, `LegacyRelay-Gecko.log` in the app's Documents folder can help with troubleshooting. It records app events, the device model and the iOS version, never addresses or session data.

### WebKit User-Agent

Each WebKit bookmark can use the native identity, Safari macOS 26 (Desktop) or a custom User-Agent. Snapchat uses Safari macOS 26 (Desktop) by default. In Gecko, use the included User-Agent Switcher.

### WebKit App-Bound domains

Snapchat Web needs Service Workers, which WebKit only allows for domains listed under `WKAppBoundDomains` in `Info.plist`. The official WebKit-only release lists `snapchat.com` and `instagram.com`. If you build it yourself, add them to `Info.plist` before signing.

With App-Bound domains enabled, custom WebKit bookmarks can be browsed but do not support session export or Send to Device. The Gecko versions are not affected.

## Source structure

| Path | Component |
| --- | --- |
| `Sources/` | Application and sideload implementation |
| `Variants/TrollStore/` | TrollStore implementation |
| `WebKitOnly/` | WebKit-only application settings |
| `Security/` | Encrypted session format |
| `Resources/extensions/` | Gecko cookie-bridge extension |
| `Bridges/` | JIT and platform integration |
| `BuildScripts/` | Dependency preparation, compilation and packaging |
| `Configurations/` | Shared and variant build settings |
| `External/` | Upstream integration and runtime interfaces |

## License and attribution

The project integrates components from Reynard, Mozilla Gecko, User Agent Switcher, libsodium and idevice. See [CREDITS.md](CREDITS.md) and the included license files for attribution and applicable terms.
