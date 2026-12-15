<div align="center">

<img src="assets/images/app_icon.png" alt="Kirami Logo" width="96" height="96" />

# Kirami

**基于 Flutter 的 Windows 桌面端哔哩哔哩（Bilibili）开源客户端**

*A modern Material 3 desktop Bilibili client for Windows, powered by Flutter, libmpv (`media_kit`), Anime4K/FSR shaders, high-performance danmaku, live streaming, anime discovery, and offline downloads.*

[![Latest Release](https://img.shields.io/github/v/release/notrespond/Kirami?label=release&color=ff6b6b)](https://github.com/notrespond/Kirami/releases/latest)
[![Platform](https://img.shields.io/badge/platform-Windows%2010%2F11%20x64-0078D6?logo=windows)](https://kirami.otakusdremingworld.xyz/#/download)
[![Flutter](https://img.shields.io/badge/Flutter-3.47%2B-02569B?logo=flutter)](https://flutter.dev)
[![License](https://img.shields.io/github/license/notrespond/Kirami?color=4caf50)](LICENSE)
[![Website](https://img.shields.io/badge/website-kirami.otakusdremingworld.xyz-6c63ff)](https://kirami.otakusdremingworld.xyz)
[![Discussions](https://img.shields.io/github/discussions/notrespond/Kirami)](https://github.com/notrespond/Kirami/discussions)

**[官网下载](https://kirami.otakusdremingworld.xyz/#/download)** · **[GitHub Releases](https://github.com/notrespond/Kirami/releases/latest)** · **[更新日志](https://kirami.otakusdremingworld.xyz/#/changelog)** · **[讨论与反馈 (Discussions)](https://github.com/notrespond/Kirami/discussions)** · **[提交 Issue](https://github.com/notrespond/Kirami/issues)**

</div>

---

> 本项目仅供个人学习与技术交流使用，请勿用于任何侵权、盗版分发或违反相关平台服务条款的用途。

## 为什么选择 Kirami / Why Kirami

- **原生桌面体验**：采用 Flutter + Material 3（Expressive）设计语言，去框化清爽排版、深浅色自适应、顶部「上个视频」续播返回、全局命令面板与桌面快捷键。
- **高画质播放引擎**：基于 `media_kit`（`libmpv`）硬件解码，内置实时 GLSL 超分与锐化着色器（**Anime4K / FSR / CAS / FSRCNNX**），支持多 P 选集、帧步进、长按方向键临时倍速与分辨率切换稳定性优化。
- **高性能弹幕渲染**：支持高密度滚动弹幕、**重复弹幕合并（`正文 ×N`）**、高性能模式开关、云端屏蔽与点赞角标同步。
- **完整主站与直播生态**：首页频道流、全局统一搜索、跨设备观看历史同步与断点续播、互动视频、重构后的三段式无框「直播中心」（含关注在播预览与实时弹幕）、评论区表情预览与树状楼中楼、网盘链接识别。
- **番剧与离线下载**：支持 B 站番剧追番目录同步、第三方看番源清单解析与测速、M3U8 片段过滤、Bangumi 元数据聚合；内置 `aria2c` 多线程下载与 `ffmpeg` 音视频混流。
- **低常驻内存与自动更新**：播放页退出空闲后自动彻底释放 `libmpv` 与渲染纹理，隐藏 WebView2 Cookie 控制器空闲自动关闭；支持应用内更新检查、SHA-256 校验与静默覆盖安装。

## 下载与安装 / Download

| 版本 | 文件 | 说明 |
|---|---|---|
| **安装版（推荐）** | `Kirami-Setup-x.y.z-x64.exe` | 简体中文安装向导、支持自定义安装目录、覆盖升级与卸载保留用户数据 |
| **便携版（免安装）** | `Kirami-Portable-x.y.z-x64.zip` | 解压即用，不含任何用户数据与调试符号 |

- 国内推荐从 **[Kirami 官网](https://kirami.otakusdremingworld.xyz/#/download)** 下载（直连加速）。
- 备用通道：**[GitHub Releases](https://github.com/notrespond/Kirami/releases/latest)**（或 [kirami-releases](https://github.com/notrespond/kirami-releases/releases/latest)）。
- 历史版本与完整变更说明见 **[官网更新日志](https://kirami.otakusdremingworld.xyz/#/changelog)**。

## v0.1.8 更新亮点

- **新功能**：顶部栏新增「上个视频」快捷返回按钮，支持一键回到上一个普通视频并恢复分 P 与播放进度
- **直播中心重构**：吸顶分区栏 + 无外框「关注在播」紧凑预览卡 + 无框响应式网格，消除重复房间并修复关注主播二级分区错显
- **内存占用大幅回落**：退出播放空闲后彻底释放 `libmpv` 与纹理（4K+超分退出静置 12s 提交内存 `2,651 MB → 371 MB`），隐藏 WebView2 子进程 `7 → 0`
- **稳定性修复**：修复连续切换不同分辨率视频（1080P ↔ 4K）时底层 `media_kit_video` 纹理竞态崩溃（`0xc0000409`）；修复直播短号与鉴权心跳导致的无弹幕/弹幕稀少问题

## English Summary

**Kirami** is an open-source Windows desktop **Bilibili** client built with **Flutter** and **Material 3**.

Key features:
- **Video Player**: Powered by `media_kit` (`libmpv`), hardware decoding, multi-part episodes, frame stepping, hold-to-boost playback speed, and real-time GLSL upscaling shaders (**Anime4K**, **FSR**, **FSRCNNX**, **CAS**).
- **Danmaku Engine**: High-density smooth rendering, duplicate danmaku merging (`×N`), performance mode, cloud filters, and live room danmaku WebSocket client.
- **Discovery & Sync**: Unified global search, home channel feeds, cross-device watch history sync with resume position, live streaming center, interactive videos, and comments with tree replies & cloud-drive link detection.
- **Anime & Downloads**: Bangumi metadata integration, official Bilibili bangumi follow sync, customizable anime sources, M3U8 segment filtering, and built-in `aria2c` + `ffmpeg` offline downloads.
- **Desktop Efficiency**: Automatic idle disposal of `libmpv` textures and hidden WebView2 controllers, SHA-256 verified in-app updates, and silent upgrades on Windows 10/11 (x64).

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

## 反馈与社区

- **问题反馈 / 功能建议**：[GitHub Issues](https://github.com/notrespond/Kirami/issues)
- **使用交流 / 问答讨论**：[GitHub Discussions](https://github.com/notrespond/Kirami/discussions)

## 开源许可与第三方组件

- 本项目主体源码基于 **GNU General Public License v3.0 (GPL-3.0)** 开源，详见 [LICENSE](LICENSE)。
- 本地修改并随仓库分发的依赖包保留其原始许可证：
  - `packages/canvas_danmaku`：MIT License
  - `packages/webview_windows`：BSD 3-Clause License
  - `media_kit_video`：MIT License（`0.1.8` 发行包已内置修复 Windows 分辨率切换纹理竞态崩溃）
- 着色器资产说明见 [assets/shaders/README.md](assets/shaders/README.md)（包含 MIT 与 LGPL-3.0-or-later 许可的原始 `.glsl` 文件）。
- 随包分发的 `HarmonyOS Sans SC` 字体文件受华为官方字体授权约束（免费商用、非 GPL 开源许可证），详见 [assets/licenses/HarmonyOS_Sans_NOTICE.md](assets/licenses/HarmonyOS_Sans_NOTICE.md)。
- 外部运行时工具 `aria2c`（GPL-2.0+）与 `ffmpeg`（GPL/LGPL，取决于构建配置）在打包阶段通过 `scripts/fetch_tools.ps1` 获取，不直接提交至源码仓库。

## 隐私说明

请参阅 [PRIVACY.md](PRIVACY.md)。除用户主动操作或明确开启的功能（B 站官方 API、自动更新检查、外部看番源/弹幕等）外，Kirami 不会向外部收集或上传任何本地数据与账号凭据。
