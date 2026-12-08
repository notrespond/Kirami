# 原始着色器来源

六份 GLSL 由 `scripts/download_shaders.ps1` 从原始发布下载，未修改算法或版权头。每个文件的精确 URL 与 SHA-256 见 `manifest.json`。

| 文件 | 上游 | 文件头许可 |
|---|---|---|
| Anime4K_Clamp_Highlights / Restore_CNN_M / Upscale_CNN_x2_M | bloc97/Anime4K v4.0.1 | MIT |
| FSR.glsl / CAS-scaled.glsl | AMD FidelityFX，agyild 的 mpv 移植 | MIT |
| FSRCNNX_x2_8-0-4-1.glsl | igv/FSRCNN-TensorFlow 1.1 | LGPL-3.0-or-later |

原计划的 `agyild/mpv-prescalers/master/CAS-scaled.glsl` 返回 404；下载脚本使用同一作者的原始 Gist `bbb4e58298b2f86aa24da3032a0d2ee6`。

FSRCNNX 许可文本见 <https://www.gnu.org/licenses/lgpl-3.0.html> 和 <https://www.gnu.org/licenses/gpl-3.0.html>。构建产物包含可单独替换的原始 `.glsl` 资产，未修改的源码即为本目录对应文件。
