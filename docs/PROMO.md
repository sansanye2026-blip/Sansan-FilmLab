# Sansan FilmLab · 宣传图

这组图沿用 [CardDeck](https://github.com/sansanye2026-blip/CardDeck) 的白底四图结构。每张均为 2400 × 1350 的 sRGB PNG，底部标有影像与软件来源。

| 图片 | 图中内容 |
| --- | --- |
| [01　视频暗房](images/01-studio.png) | 以逆光人像展示 Fujifilm Provia 100F，左侧卡片来自同一帧的不同显影结果。 |
| [02　胶片对照](images/02-film-stocks.png) | 帆船画面分别展示原片监看、CineStill 800T、Fujifilm Velvia 100 和 Ilford HP5 Plus 400。 |
| [03　调色与构图](images/03-darkroom.png) | 五通道曲线、Log 和 HDR 监看设置、135 片边、分组同步。 |
| [04　剪辑工程](images/04-workflow.png) | XML 返回原剪辑和从散片生成基础序列的区别，以及三组导入文件名。 |

## 画面怎么做的

演示图取自本地四幅带有「A SANSANYE VISION PRODUCTION」署名的作品。原图按统一比例取景，在 FilmLab 0.6.0 的 [FilmRenderer](../Source/Renderer.swift) 中显影，经画幅处理和 SDR 监看转换后排版。原始文件、拍摄元数据和私人工作区均未随图上传。作品署名为 SansanYe，影像权利归原作者。

## 演示配方

原素材自带暖调。为保留发丝、衣料和逆光处的细节，四张宣传图的显影示例均使用下列自定义参数。软件的默认设置未变。

| 环节 | 设置 |
| --- | --- |
| 显影前 | 曝光 +0.18 EV，色温 6500 K，色调 0。明度曲线以中灰为中心，斜率 0.78。 |
| 胶片 | 显影反差 0.91，颗粒 0.11，光晕 0.12，乳剂散射 0.18，层间作用 0.55。CineStill 光晕余量 0.5 EV。 |
| 印相与校色 | 印相曝光 0 EV，后期曝光 +0.08 EV，对比度 0.99，高光压缩 0.06，阴影提升 0.12，黑位 0.005。 |
| 色彩 | 彩色片后期色温 5800 K，饱和度 0.80。黑白片保持中性。 |

封面使用 Fujifilm Provia 100F。第二张图中，左上角为关闭调色后的原片监看。其余三幅使用相同取景和随机种子。CineStill 800T 共用 Vision3 500T 的配置基础，搭配 Kodak 2383。Velvia 100 直接扫描。HP5 Plus 400 搭配 Ilford Multigrade IV RC。图三片边来自 Kodak Gold 200 和 135 片门的实际渲染。

为适合 GitHub 阅读，窗口、控件、曲线、文件名和进度均按宣传用途简化。示例使用静帧，通过视频应用的同一渲染器输出。PNG 仅展示 SDR 画面，HDR 面板用于说明设置位置。App 内置测试片是独立的合成色卡。

## 原软件和模型

原摄影软件与 C++/Metal 实现来自 Hanze Qiu 的 [SpektraLab](https://github.com/JamesQiu2005/SpektraLab/tree/cb4a6ef8c8041dfd54b3993c35f37f46c991ca22)。胶片物理模型、实测配置和印放扫描模型来自 Andrea Volpato 的 [spektrafilm](https://github.com/andreavolpato/spektrafilm)。Sansan FilmLab 是独立视频衍生项目。[修改记录](../MODIFICATIONS.txt)与[许可说明](../Vendor/license/NOTICE.md)随代码保留。
