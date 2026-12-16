# LegacyRelay for Android

Android port of the LegacyRelay WebKit-only variant. Uses the system Android WebView and a native Java interface; no bundled browser engine, Gecko, NDK or Android Studio required.

## Build

Requirements: JDK 17 or 21, Gradle 8.10.2, Android SDK Platform 35 and Build Tools 35.0.0. Set `ANDROID_HOME` to your SDK directory and run from this directory:

```sh
gradle :app:assembleDebug
```

The debug APK is written to `app/build/outputs/apk/debug/app-debug.apk`. For distribution, run `gradle :app:assembleRelease` and sign the unsigned APK with your own Android release key using `apksigner`. The official signing key is not included in the repository. Minimum Android version: Android 8 (API 26), with a sufficiently recent Android System WebView for cookie attribute support.

## Features

- Instagram and custom HTTPS bookmarks, browser navigation and User-Agent presets.
- User-initiated encrypted `.mgsession` import and export compatible with LegacyRelay's MGSESSION2/MGSPAY2 format (Argon2id and XChaCha20-Poly1305).
- Send to Device using MGX1, Wi-Fi discovery or QR pairing, with explicit six-digit security-code confirmation.
- No access to cookies from other applications. No plaintext session archive is written.

## Compatibility and limitations

The initial Android build was compiled, installed and exercised in an Android 14 ARM64 emulator. Physical Android device coverage remains to be established. WebView's GET_COOKIE_INFO capability is required for cookie attributes; only cookies applicable to the bookmark and visited HTTPS URLs on its host are available. Cookies for unvisited paths, partitioned cookies and complete browser profiles are not portable. The archive schema does not preserve all modern cookie attributes. Bookmarks on the same host may share WebView login state. Emulator networking may limit Wi-Fi discovery. Import supports authenticated v2 archives, not legacy unencrypted archives. The interface is currently light mode. Use only your own accounts; protect your session archives and archive credentials. Third-party services may restrict unofficial clients.

## Credits and license

Derived from LegacyRelay (zirk-a), GPL-3.0. Original app icon and Instagram cover reused. AndroidX WebKit (Apache-2.0), Bouncy Castle (MIT-style license), ZXing and JourneyApps ZXing Android Embedded (Apache-2.0) provide browser compatibility, cryptography and QR scanning. The original LegacyRelay MGSESSION2 and MGX1 implementations are the wire-format references.
