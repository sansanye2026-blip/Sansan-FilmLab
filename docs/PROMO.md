# Sansan FilmLab · 宣传图

这组图沿用 [CardDeck](https://github.com/sansanye2026-blip/CardDeck) 的白底四图结构。每张均为 2400 × 1350 的 sRGB PNG，底部标有影像与软件来源。

| 图片 | 图中内容 |
| --- | --- |
| [01　视频暗房](images/01-studio.png) | 以逆光人像展示 Fujifilm Provia 100F，左侧卡片来自同一帧的不同显影结果。 |
| [02　胶片对照](images/02-film-stocks.png) | 帆船画面分别展示原片监看、CineStill 800T、Fujifilm Provia 100F 和 Ilford HP5 Plus 400。 |
| [03　调色与构图](images/03-darkroom.png) | 五通道曲线、Log 和 HDR 监看设置、135 片边、分组同步。 |
| [04　剪辑工程](images/04-workflow.png) | XML 返回原剪辑和从散片生成基础序列的区别，以及三组导入文件名。 |

## 画面怎么做的

演示图取自本地四幅带有「A SANSANYE VISION PRODUCTION」署名的作品。原图按统一比例取景，在 FilmLab 0.6.0 的 [FilmRenderer](../Source/Renderer.swift) 中显影，经画幅处理和 SDR 监看转换后排版。原始文件、拍摄元数据和私人工作区均未随图上传。作品署名为 SansanYe，影像权利归原作者。

第二张图使用同一帧、同一画面范围和相同的随机种子，显影前、印相和后期曝光均为 0 EV，白平衡 6500 K，色调 0。CineStill 800T 共用 Vision3 500T 的配置基础，配 Kodak 2383。Provia 100F 直接扫描。HP5 Plus 400 配 Ilford Multigrade IV RC。四幅图没有逐张追加后期调色。图三的片边来自 Kodak Gold 200 加 135 片门的实际渲染。

为适合 GitHub 阅读，窗口、控件、曲线、文件名和进度均按宣传用途简化。示例使用静帧，通过视频应用的同一渲染器输出。PNG 仅展示 SDR 画面，HDR 面板用于说明设置位置。App 内置测试片是独立的合成色卡。

## 原软件和模型

原摄影软件与 C++/Metal 实现来自 Hanze Qiu 的 [SpektraLab](https://github.com/JamesQiu2005/SpektraLab/tree/cb4a6ef8c8041dfd54b3993c35f37f46c991ca22)。胶片物理模型、实测配置和印放扫描模型来自 Andrea Volpato 的 [spektrafilm](https://github.com/andreavolpato/spektrafilm)。Sansan FilmLab 是独立视频衍生项目。[修改记录](../MODIFICATIONS.txt)与[许可说明](../Vendor/license/NOTICE.md)随代码保留。
