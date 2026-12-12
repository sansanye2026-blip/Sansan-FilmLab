<div align="center">

<img src="docs/images/01-studio.png" alt="Sansan FilmLab 工作台示意，左侧挑选胶片，中间预览，右侧微调" width="100%" />

# 视频暗房 · Sansan FilmLab

**像挑照片一样给视频调色。挑一帧试胶片，把喜欢的风格同步给整组镜头。**

*A native macOS film-grading app for individual shots and XML round trips.*

**[下载 Mac 版 v0.6.0](https://github.com/sansanye2026-blip/Sansan-FilmLab/releases/download/v0.6.0/Sansan-FilmLab-0.6.0-macOS-arm64.zip)**　·　[发布说明](https://github.com/sansanye2026-blip/Sansan-FilmLab/releases/tag/v0.6.0)　·　[SHA-256 校验](https://github.com/sansanye2026-blip/Sansan-FilmLab/releases/download/v0.6.0/SHA256SUMS.txt)　·　[使用说明](使用说明.txt)

Apple 芯片　·　macOS 15 及以上　·　SwiftUI + Metal　·　GPL-3.0-or-later

</div>

> **原软件**　[SpektraLab](https://github.com/JamesQiu2005/SpektraLab) 由 Hanze Qiu（邱瀚泽）开发。胶片模拟、印相和扫描模型源自 Andrea Volpato 的 [spektrafilm](https://github.com/andreavolpato/spektrafilm)。Sansan FilmLab 是 SansanYe 基于这两个项目开发的独立视频衍生应用，与上游无官方隶属关系。

FilmLab 只做视频调色。把视频或文件夹拖进窗口，单击左侧胶片，拖动右侧参数看变化。点击底部缩略图只切换预览，勾选后才加入批处理。剪辑和时间线仍在你熟悉的软件里。

## 同一帧，试三种胶片

看帆索边缘、海水的蓝和甲板上的阴影。左上角保留原片监看，其余三幅用 FilmLab 轻调了同一帧的反差、颗粒和光晕。三款胶片使用相同的曝光，负片搭配推荐印相材料，反转片直接扫描。[查看演示配方](docs/PROMO.md#演示配方)

![同一张帆船照片的原片与三种胶片显影结果](docs/images/02-film-stocks.png)

材料库有 **121 个胶片选项和 9 个印相选项**。胶片包括 20 份 spektrafilm 实测配置、96 份依据厂商资料拟合的配置，以及 5 个共用基础配置的别名。

## 从单镜微调到批量同步

![任意点曲线、Log 与 HDR、胶片片门和分组同步](docs/images/03-darkroom.png)

- **输入与监看**　按拍摄设置选择 Apple Log、S-Log3、LogC 等曲线。支持 PQ 和 HLG，原生 HDR 监看需要兼容显示器，切换监看不改变导出设置。
- **调色与构图**　用任意点曲线、局部蒙版和 LUT 调整明暗与色彩。可以自由裁切、选输出比例，用 16 种片门模拟不同胶片规格，再调颗粒、光晕和漏光。
- **批量同步**　勾选目标镜头，只同步「胶片、相纸与光学效果」，每条素材保留自己的曝光、白平衡和构图。同步后可以撤回。
- **预览与导出**　自动模式播放时用 480 px 长边，暂停时恢复到 960 px，可手动固定到 1920 px。预览上限 30 fps，速度受显卡和效果影响。导出使用原片时间戳和设定的输出尺寸，默认 HEVC。

## 调好颜色，带回剪辑工程

![导入独立 XML 工程、批量调色、导出媒体与返回原剪辑的流程](docs/images/04-workflow.png)

**已有剪辑**　打开「剪辑工程 → 导入 XML 新建工程」，每份 XML 单独保存。完成调色后选择「返回剪辑软件」，将同格式的 `原剪辑_调色返回` 文件作为新工程或新序列导入，检查剪切点。

**从散片开始**　选「导出素材与 XML」，得到按素材顺序排列的序列。根据目标软件选择文件。

| 剪辑软件 | 导入文件 |
| --- | --- |
| Final Cut Pro | `素材交接_FinalCut.fcpxml` |
| Premiere Pro、DaVinci Resolve | `素材交接_Premiere_Resolve.xml` |
| 剪映专业版 | 从「导入 PR 或 FCP 工程」选择 `剪映_素材排列.fcpxml`，只显示 XML 时选 `剪映_素材排列.xml` |

请保留交接包内的 **Media** 文件夹，颜色已经写入视频。移动文件后可能需要重新链接。独立音频、照片等仍可能引用原文件，字幕、变速、转场与原有调色效果请在目标软件中复核。任务中断后可从「剪辑工程」继续，已通过校验的输出可复用。

本版测试覆盖三段合成视频的导出与任务恢复、FCPXML 序列结构及 XML 文件生成。没有对所有剪辑软件和复杂工程做逐一实机导入验证，建议先在工程副本上试一小段。

## 安装与源码构建

解压下载包，将 `Sansan FilmLab.app` 拖到「应用程序」。此版本采用本地临时签名，未经 Apple 公证，首次打开时 macOS 可能拦截。可以下载同一版本的校验文件，在下载目录运行 `shasum -a 256 -c SHA256SUMS.txt` 核对文件。

也可在安装了 Apple 命令行工具和 Python 3.9 及以上版本的 Apple 芯片 Mac 上自行构建。

```sh
git clone --branch v0.6.0 https://github.com/sansanye2026-blip/Sansan-FilmLab.git
cd Sansan-FilmLab
./build.sh
open "Sansan FilmLab.app"
```

应用可在本地离线运行，无需另装 SpektraLab 或 FFmpeg。首次试用可以导入[两秒合成测试片](Examples/调色测试片_24fps.mp4)。

## 原软件、作者与许可

- **Sansan FilmLab** 是 SansanYe 独立维护的视频衍生项目。应用代码采用 [GPL-3.0-or-later](LICENSE)，详见[改动记录](MODIFICATIONS.txt)。
- **[SpektraLab](https://github.com/JamesQiu2005/SpektraLab/tree/cb4a6ef8c8041dfd54b3993c35f37f46c991ca22)** 由 Hanze Qiu 开发，提供原摄影应用与 C++/Metal 引擎。见[上游许可](Vendor/license/LICENSE)、[来源说明](Vendor/license/NOTICE.md)、[引擎改动](Vendor/license/FILMLAB_ENGINE.md)与[厂商资料拟合说明](Vendor/engine/resources_product/NOTICE.md)。
- **[spektrafilm](https://github.com/andreavolpato/spektrafilm)** 由 Andrea Volpato 开发，提供物理模型、实测胶片与相纸配置、印放与扫描模型。其配置及派生 LUT 采用 [CC BY-SA 4.0](Vendor/license/SPEKTRAFILM_LICENSE.txt)。
- **其他组件**　[Colour Science 0.4.6](ColorResources/NOTICE.txt) · [BSD-3-Clause](ColorResources/Colour-BSD-LICENSE.txt) · [Apple metal-cpp，Apache-2.0](Vendor/engine/third_party/metal-cpp/LICENSE.txt) · [其他第三方源码](Vendor/engine/third_party/README.md)。
- **宣传影像**　画面来自 SansanYe 署名作品，影像权利归原作者。宣传图排版参考 [CardDeck](https://github.com/sansanye2026-blip/CardDeck)。界面经过简化，显影对照来自实际渲染。详见[宣传图与素材来源](docs/PROMO.md)。
