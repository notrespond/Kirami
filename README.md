# Kirami

基于 Flutter 构建的 Windows 桌面端哔哩哔哩（Bilibili）客户端，支持视频播放、直播、番剧、动态、评论互动、离线缓存与桌面快捷键体验。

> 本项目仅供个人学习与技术交流使用，请勿用于任何侵权、盗版分发或违反相关平台服务条款的用途。

## 主要功能

- **账号与个性化**：支持扫码、短信、密码（含极验本地验证桥接）登录，大会员权益与个人主页管理
- **主站与直播**：首页频道、全局统一搜索、跨设备历史同步与断点续播、互动视频、直播播放与实时弹幕
- **播放器与画质**：基于 `media_kit` (`libmpv`)，支持多P选集、帧步进、长按倍速、实时高画质着色器（Anime4K / FSR / CAS / FSRCNNX）及可控高性能弹幕渲染
- **看番扩展**：支持自定义及云端源清单解析、分集进度记忆、M3U8 片段过滤与 Bangumi 元数据聚合
- **离线下载与更新**：内置 `aria2c` 多线程下载与 `ffmpeg` 音视频混流，支持应用内更新检查与静默覆盖安装

## 环境要求

- **运行环境**：Windows 10 / Windows 11 (x64)
- **开发环境**：
  - Flutter SDK（已验证 `3.47.9` stable，Dart `^3.13.7`）
  - Visual Studio 2022（包含“使用 C++ 的桌面开发”及 Windows SDK）
  - Inno Setup 6（仅构建安装程序时需要）

## 本地构建

```powershell
# 1. 获取 Dart 依赖
flutter pub get

# 2. 若无管理员符号链接权限，创建插件目录链接
powershell -ExecutionPolicy Bypass -File scripts\prepare_windows.ps1

# 3. 获取内置下载/混流工具并编译安装向导文件夹选择器（不随源码仓库提交）
powershell -ExecutionPolicy Bypass -File scripts\fetch_tools.ps1

# 4. 构建 Release 并打包 Inno Setup 安装程序（输出到 dist\）
powershell -ExecutionPolicy Bypass -File scripts\build_installer.ps1
```

如需在构建时指定自定义看番源清单、弹幕代理或更新清单地址，可通过 `--dart-define` 传入：

```powershell
flutter build windows --release `
  --dart-define=ANIME_SOURCES_PRIMARY_URL=https://example.com/sources.json `
  --dart-define=ANIME_DANDANPLAY_PROXY_URL=https://example.com/danmaku
```

更多发布与清单结构说明见 [docs/RELEASE.md](docs/RELEASE.md)。

## 开源许可与第三方组件

- 本项目主体源码基于 **GNU General Public License v3.0 (GPL-3.0)** 开源，详见 [LICENSE](LICENSE)。
- 本地修改并随仓库分发的依赖包保留其原始许可证：
  - `packages/canvas_danmaku`：MIT License
  - `packages/webview_windows`：BSD 3-Clause License
- 着色器资产说明见 [assets/shaders/README.md](assets/shaders/README.md)（包含 MIT 与 LGPL-3.0-or-later 许可的原始 `.glsl` 文件）。
- 随包分发的 `HarmonyOS Sans SC` 字体文件受华为官方字体授权约束（免费商用、非 GPL 开源许可证），详见 [assets/licenses/HarmonyOS_Sans_NOTICE.md](assets/licenses/HarmonyOS_Sans_NOTICE.md)。
- 外部运行时工具 `aria2c`（GPL-2.0+）与 `ffmpeg`（GPL/LGPL，取决于构建配置）在打包阶段通过 `scripts/fetch_tools.ps1` 获取，不直接提交至源码仓库。

## Code signing policy

Free code signing provided by [SignPath.io](https://about.signpath.io), certificate by [SignPath Foundation](https://signpath.org).

- Committers and reviewers: [notrespond](https://github.com/notrespond)
- Approvers: [notrespond](https://github.com/notrespond)

Privacy policy: see [PRIVACY.md](PRIVACY.md). This program will not transfer any information to other networked systems unless specifically requested by the user or the person installing or operating it.
