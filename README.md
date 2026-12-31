<p align="center">
  <img src="assets/images/rdrive_logo.png" alt="RDrive" width="112">
</p>

<h1 align="center">RDrive App</h1>

<p align="center">
  <strong>English</strong> · <a href="README_zh.md">简体中文</a>
</p>

<p align="center">
  The Android-first Flutter client for RDrive: gallery backup, transfers, and media management.
</p>

<p align="center">
  <a href="https://github.com/ThinkerWen/rdrive-app/actions/workflows/ci.yml"><img src="https://github.com/ThinkerWen/rdrive-app/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/ThinkerWen/rdrive-app/releases"><img src="https://img.shields.io/github/v/release/ThinkerWen/rdrive-app?display_name=tag&sort=semver" alt="Release"></a>
  <a href="https://flutter.dev/"><img src="https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter&logoColor=white" alt="Flutter"></a>
  <a href="https://github.com/ThinkerWen/rdrive-app/blob/main/pubspec.yaml"><img src="https://img.shields.io/badge/Dart-3.14-0175C2?logo=dart&logoColor=white" alt="Dart"></a>
  <a href="https://github.com/ThinkerWen/rdrive"><img src="https://img.shields.io/badge/server-RDrive-6D28D9" alt="RDrive server"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-AGPL--3.0-blue" alt="License"></a>
</p>

RDrive App is the Flutter mobile client for [RDrive](https://github.com/ThinkerWen/rdrive), built for Android first. It connects to your own RDrive server and shares its accounts, quotas, content deduplication, media metadata, private vault, and sharing APIs. The app focuses on automatic gallery backup and media management; server administration stays in the RDrive web UI.

> Server project: [ThinkerWen/rdrive](https://github.com/ThinkerWen/rdrive)

## Features

| Area | Capabilities |
| --- | --- |
| Photos | Local and cloud media timelines, backup-status and media-type filters, date groups, pagination, multi-select upload/download, Live Photos, image/video metadata, and an embedded map |
| Discover | Search by file name, camera, or creator; time and location filters; Memories; clustered media map; RAW+JPEG and burst stacks; duplicate media management |
| My Space | Directory browsing, search, folders, uploads, downloads, offline saving, list and grid layouts, sharing, trash, file versions, private vault, and share-in uploads from other apps |
| Transfers | Manual upload/download queue, resumable chunks, pause/resume/cancel, conflict policies (keep both, overwrite, cancel), content deduplication, resumable downloads, and offline cache |
| Sync and backup | Gallery backup isolated from manual transfers; all media or selected albums; cloud folder or vault destination; SHA-256 fingerprint cache; Live Photo grouping; failure backoff; cloud-missing detection |
| Background and network | Android WorkManager periodic checks, MediaStore change observation, reboot recovery, a dedicated Flutter engine, and a `dataSync` foreground service; public/LAN dual endpoints with trusted Wi-Fi switching and per-device sync credentials |
| Preview | Pinch-zoom images, Live Photos, video and audio playback, Markdown, syntax-highlighted code, plain text and CSV, online and offline from cache |
| Account and settings | Login, Bearer tokens in secure storage, automatic sign-out on 401, cropped avatar upload, light/dark themes, English/Simplified Chinese, server and sync settings, cache management, and background-activity guidance |
| Design | Follows the RDrive web look with a custom widget layer, Geist typography, and Phosphor icons |

## Download

Android arm64 builds are published to [GitHub Releases](https://github.com/ThinkerWen/rdrive-app/releases). Pushing a `v*` tag runs the release workflow, which verifies the project, builds a release APK, and attaches it to the release:

| Platform | Release asset |
| --- | --- |
| Android arm64 | `rdrive-vX.Y.Z-android-arm64.apk` |

Install it with `adb install -r rdrive-vX.Y.Z-android-arm64.apk`, or copy the APK to the device.

## Quick Start

Requirements:

- Flutter 3.50+ with Dart `^3.14.0`
- Android SDK and JDK 17 for Android builds
- A running RDrive server ([ThinkerWen/rdrive](https://github.com/ThinkerWen/rdrive))

Create the administrator account in the RDrive web UI first; the app signs in with that account and does not initialize the server itself.

```bash
git clone https://github.com/ThinkerWen/rdrive-app.git
cd rdrive-app
flutter pub get
flutter run
```

## Connect to RDrive

The default server address is `http://127.0.0.1:2778`.

- **Android emulator**: use `http://10.0.2.2:2778` to reach a server on the host machine.
- **Physical device**: use the computer's LAN address, such as `http://192.168.1.20:2778`.
- **Authentication**: the app uses `Authorization: Bearer <token>`. Tokens are kept in system secure storage (Keystore / Keychain); a 401 clears the session and returns to the login screen.
- **Network routing**: Settings → Network configures public and LAN endpoints, trusted Wi-Fi auto-switching, and stable instance identity validation.
- **Language**: switch between Simplified Chinese and English in Settings → Language.

## Preview Capabilities

| Type | Online | Offline | Notes |
| --- | --- | --- | --- |
| Images | ✓ | ✓ | Pinch zoom; HEIC/HEIF/TIFF/BMP prefer the server `preview_web` derivative and fall back to the original |
| Live Photos | ✓ | Static cover only | Apple Live Photo and Android Motion Photo are merged into one asset; tap or long-press plays the `motion_preview` clip with a mute toggle and returns to the cover when finished |
| Video | ✓ | ✓ | Custom controls with seek; requests carry the Bearer header |
| Audio | ✓ | ✓ | Card player with play/pause and seek |
| Markdown | ✓ | ✓ | Headings, lists, quotes, and tables; fenced code blocks with syntax highlighting |
| Code | ✓ | ✓ | Language selected by extension, highlighted for light/dark themes, horizontally scrollable and selectable |
| Plain text / CSV | ✓ | ✓ | Monospace, selectable, horizontally scrollable |
| PDF / Office / archives | — | Cache only | Save offline, then open with another app |

## Gallery Backup

- Gallery permissions are requested only when gallery backup is opened or enabled, not on startup.
- Backups use `originFile` to read originals with their original file names; MIME types are inferred and the server deduplicates content by SHA-256.
- Live Photos keep their paired motion part attached; the server groups them into a single item so the timeline shows one asset instead of separate photo and MOV entries.
- `photo_backup_state` tracks `asset_id → node_id → backed_up`; already backed-up assets show a green check and are skipped. "Back up all" pages through the whole library.
- Backup rules cover photos, videos, Wi-Fi only, charging only, album scope, and the cloud destination (a sync folder or the vault); progress appears in Transfers.
- On Android, WorkManager runs periodic checks roughly hourly, reacts to MediaStore changes about 30 seconds after they happen, recovers after reboot, and uses a `dataSync` foreground service. OEM battery policies can still delay background work; Settings → Background activity provides per-vendor guidance.

## Development and Release

Run these checks before committing; CI runs `flutter analyze` and `flutter test` on pushes to `main` and on pull requests:

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

Pushing a `v*` tag runs the release workflow, which reuses CI, builds the arm64 release APK with:

```bash
flutter build apk --release --split-per-abi --target-platform android-arm64
```

and attaches it to the GitHub Release. Dispatching the workflow on a branch builds the same APK as a workflow artifact without creating a release.

Release builds use debug signing by default. For production builds or in-place upgrades, add these repository secrets so every release is signed with the same key:

| Secret | Purpose |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | Base64-encoded JKS or PKCS12 keystore |
| `ANDROID_KEYSTORE_PASSWORD` | Keystore password |
| `ANDROID_KEY_ALIAS` | Release key alias |
| `ANDROID_KEY_PASSWORD` | Release key password |

The workflow writes the keystore to `android/app/rdrive-release.jks` and its settings to `android/key.properties`; both are ignored by Git. For local release builds, create `android/key.properties` yourself with `storePassword`, `keyPassword`, `keyAlias`, and `storeFile` (relative to `android/app/`).

## Project Structure

```text
.
├── lib/
│   ├── main.dart / app.dart   # Entry point and root widget
│   ├── data/                  # API client, models, auth, endpoint profiles, SQLite cache and repositories
│   ├── l10n/                  # English and Simplified Chinese strings
│   ├── state/                 # App, transfer, and backup controllers
│   ├── screens/               # Login, Photos, Discover, My Space, Transfers, sync, vault, and settings
│   ├── services/              # Background backup, network routing, media cache/metadata, downloads, sharing
│   ├── theme/                 # Design tokens, themes, icons
│   ├── utils/                 # Formatting and media grouping
│   └── widgets/               # Shared controls and media widgets
├── assets/                    # Geist and Phosphor fonts, app logo
├── android/                   # Android project (primary release target)
├── ios/                       # iOS project (not part of the current release process)
├── test/                      # Unit and widget tests
├── pubspec.yaml
└── LICENSE
```

## API

The app uses the same HTTP API as the RDrive web client. All endpoints are served under `/api/v1`; see the [OpenAPI specification](https://github.com/ThinkerWen/rdrive/blob/main/docs/openapi.yaml) for schemas and error envelopes.

| Area | Endpoints |
| --- | --- |
| Authentication | `POST /auth/login`, `POST /auth/logout`, `GET /auth/me` |
| Files | `GET /nodes?parent_id=`, `GET /nodes/search`, `POST /nodes/folders`, `PATCH /nodes/{id}`, `DELETE /nodes/{id}` |
| Chunked uploads | `POST /uploads` → `PUT /uploads/{id}/parts/{part_no}` → `POST /uploads/{id}/check` → `POST /uploads/{id}/complete?policy=`; `DELETE /uploads/{id}` |
| Content | `GET /nodes/{id}/content` (Range supported), `GET /nodes/{id}/derivatives/{profile}` |

## Notes and Limitations

- Android is the primary target. The iOS project remains in the repository but is not built or published by the current workflows.
- Each installation binds to one account and one server.
- Background scheduling is controlled by Android: periodic checks run roughly hourly, gallery changes trigger about 30 seconds later, and aggressive OEM battery policies can delay backup. Manual transfers pause when the app is suspended and resume the next time it is opened.
- The app does not manage image hosting or server administration; use the RDrive web UI for those.
- CSV is previewed as monospace plain text; HEIC originals on Android rely on server derivatives; offline Live Photos keep only the static cover.

## Contributing and License

Issues and pull requests are welcome. Make sure the following checks pass before submitting:

```bash
flutter analyze
flutter test
```

This project is licensed under [AGPL-3.0](LICENSE).
