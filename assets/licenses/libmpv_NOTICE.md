# libmpv 来源与许可说明

Kirami 的 Windows 构建可选使用 `windows/third_party/libmpv/libmpv-2.dll` 覆盖 `media_kit` 自带的精简版 DLL。该文件不提交进 Git，由 `scripts/prepare_libmpv.ps1` 下载、校验并放置。

## 固定版本

- 上游项目：`shinchiro/mpv-winbuild-cmake`
- Release：`20261210`
- 下载地址：`https://github.com/shinchiro/mpv-winbuild-cmake/releases/download/20261210/mpv-dev-x86_64-20261210-git-afd386480c.7z`
- 归档大小：`32,156,873` bytes
- 归档 SHA-256：`9f7cb0c52e4e1297aa5ab2e33fe59273b81646a8d93b9361042d8d4c875d3af5`
- `libmpv-2.dll` 大小：`123,267,584` bytes
- `libmpv-2.dll` SHA-256：`0cdea144d82472c0fa7b74e6184d30cbea123d2bcad9f4f8dec9bded4fccb62a`
- mpv 版本：`mpv v0.42.0-269-gafd386480`
- FFmpeg 版本：`N-129782-ga08586ab6`

## 许可

根据该 Release 对应的上游构建脚本（`packages/ffmpeg.cmake` 与 `packages/mpv.cmake`，tag `20261210`）：

- FFmpeg 以 `--enable-gpl --enable-version3` 配置构建，并静态链接 x264、x265 等 GPL 组件。
- mpv 以 `-Dlibmpv=true` 构建为共享库，并启用 `libavfilter`（`dynaudnorm`、`acompressor`、`alimiter`）。
- 因此此 `libmpv-2.dll` 按 **GPLv3** 分发；项目内 `assets/licenses/gpl-3.0.txt` 为对应许可证正文。
- 公开分发包含该 DLL 的 Kirami 安装包前，需要确认整体分发方式符合 GPLv3 的源码提供等义务；若不能接受，可改用精简版 DLL（无动态滤镜，自动音量均衡退化为静态 EBU R128 增益）或另选 LGPL 构建。

## 校验

```powershell
powershell -ExecutionPolicy Bypass -File scripts\prepare_libmpv.ps1 -VerifyOnly
```

`scripts/build_installer.ps1` 在打包前会校验 `Release\libmpv-2.dll` 是否命中上述哈希；只有显式传入 `-AllowStrippedLibmpv` 时才允许使用已知的精简版 `0.36.0` DLL（`d5f0694b08c124e785d858d00082f3e3b158dd9138bfc48c0382bf1eb443a5fc`，`29,764,622` bytes），该模式下自动音量均衡不具备动态滤镜能力。
