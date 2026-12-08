# Kirami 构建与发布说明

## 1. 本地构建安装包

前置条件：Flutter SDK（stable）、Visual Studio 2022（C++ 桌面开发）、Inno Setup 6（`winget install JRSoftware.InnoSetup`）、Windows x64。

```powershell
flutter pub get
powershell -ExecutionPolicy Bypass -File scripts\prepare_windows.ps1
powershell -ExecutionPolicy Bypass -File scripts\fetch_tools.ps1
powershell -ExecutionPolicy Bypass -File scripts\build_installer.ps1
```

脚本执行步骤：

1. 从 `pubspec.yaml` 读取 `version: x.y.z+build`；
2. 执行 `flutter build windows --release`（支持通过 `-DartDefine` 传入 `--dart-define` 参数）；
3. 使用 `installer\kirami.iss` 编译生成 `dist\Kirami-Setup-x.y.z-x64.exe`；
4. 计算真实 SHA-256 与文件字节数，生成 `dist\latest.json` 并复制 `assets\changelog.json` 至 `dist\changelog.json`。

如果主程序已构建（或已完成外部签名），可跳过 Flutter 编译直接重打安装包：

```powershell
powershell -ExecutionPolicy Bypass -File scripts\build_installer.ps1 -SkipBuild
```

## 2. 产物清单

| 文件 | 说明 |
|---|---|
| `dist\Kirami-Setup-x.y.z-x64.exe` | Windows 安装包（内置简体中文向导，支持 `/SILENT` 自动更新覆盖安装） |
| `dist\latest.json` | 稳定版/预览版更新清单（包含 `version`、`buildNumber`、`sha256`、`fileSize`、`downloadUrl` 等） |
| `dist\changelog.json` | 远端更新历史（可选；离线时客户端回退至内置 `assets\changelog.json`） |

> 制作绿色便携包时，请从 `build\windows\x64\runner\Release` 目录压缩，并务必排除运行期生成的 `KiramiData` 目录。
