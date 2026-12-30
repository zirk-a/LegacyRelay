# LegacyRelay for Android

Android port of the LegacyRelay WebKit-only variant. Uses the system Android WebView and a native Java interface; no bundled browser engine, Gecko, NDK or Android Studio required.

## Build

Requirements: JDK 17 or 21, Gradle 8.10.2, Android SDK Platform 35 and Build Tools 35.0.0. Set `ANDROID_HOME` to your SDK directory and run from this directory:

```sh
gradle :app:assembleDebug
```

The debug APK is written to `app/build/outputs/apk/debug/app-debug.apk`. For distribution, run `gradle :app:assembleRelease` and sign the unsigned APK with your own Android release key using `apksigner`. The official signing key is not included in the repository. Minimum Android version: Android 8 (API 26), with a sufficiently recent Android System WebView for cookie attribute support.

## Features

- Instagram, Snapchat Web and custom HTTPS bookmarks, with native, Chrome macOS (Desktop) or custom User-Agent for each bookmark.
- Desktop identities open on a 1280 x 900 canvas that can be panned and zoomed. Snapchat Web uses it by default.
- Snapchat archives also contain the chat keys needed by compatible applications. Export after your chats have appeared.
- User-initiated encrypted `.mgsession` import and export compatible with LegacyRelay's MGSESSION2/MGSPAY2 format (Argon2id and XChaCha20-Poly1305).
- Send to Device using MGX1, Wi-Fi discovery or QR pairing, with explicit six-digit security-code confirmation.
- No access to cookies from other applications.

## Compatibility

Tested in an Android 14 ARM64 emulator, not yet on a physical device. An up-to-date Android System WebView is required.

- Open the site and log in before exporting: only cookies from pages you have visited are included.
- Bookmarks on the same site may share the same login.
- If Wi-Fi discovery does not find the other device, use QR pairing. Discovery may not work in an emulator.

Use only your own accounts, and keep your session archives and their credentials private. Some services may restrict unofficial clients.

## Credits and license

Derived from LegacyRelay (zirk-a), GPL-3.0. Original app icon and Instagram cover reused. The Brotli decoder in `org.brotli.dec` is by the Brotli Authors (MIT, `licenses/brotli.txt`). AndroidX WebKit (Apache-2.0), Bouncy Castle (MIT-style license), ZXing and JourneyApps ZXing Android Embedded (Apache-2.0) provide browser compatibility, cryptography and QR scanning. The original LegacyRelay MGSESSION2 and MGX1 implementations are the wire-format references.
