# Privacy Policy

Kirami is an open-source desktop client for Windows. This document describes how the application handles local data and network requests.

## 1. Local Data Storage

All user preferences, playback state, watch progress, local custom sources, image cache, and authentication cookies are stored locally on the user's device:

- Primary directory: `%APPDATA%\com.bilipure\Kirami`
- Fallback directory (when the primary AppData directory is not writable): `KiramiData` next to the executable (or system cache/temp directories)

Kirami does not collect telemetry, crash analytics, or advertising identifiers, and does not upload local credentials or viewing history to any developer-controlled analytics backend.

## 2. Network Requests

Kirami only connects to external services when performing user-initiated or explicitly enabled operations:

1. **Bilibili Official APIs (`*.bilibili.com`, `*.hdslb.com`)**: Used for account login, video/live streaming, danmaku, comments, favorites, dynamics, and watch history sync. Account cookies are sent directly to Bilibili endpoints only.
2. **Application Update Checks**: Checks configured release manifests (`UpdateConstants`) to verify whether a newer version is available and verifies downloaded installers via SHA-256 before installation.
3. **Optional Anime Sources & Metadata**: When using the anime feature or refreshing sources, the client fetches configured source manifests, Bangumi (`api.bgm.tv` / `lain.bgm.tv` or user-configured proxy), and optional danmaku endpoints. All remote endpoints can be customized or cleared via application settings or build-time `--dart-define` parameters.

## 3. Data Removal

Uninstalling Kirami via the Windows uninstaller preserves local user data by default and prompts explicitly before deleting `%APPDATA%\com.bilipure\Kirami` or the executable-adjacent `KiramiData` folder.
