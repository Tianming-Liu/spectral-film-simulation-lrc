[English](README.md) | 简体中文

<p align="center"><img src="docs/images/lrc-bridge-darkroom.png" alt="桥接暗房中打开了两张 RAW，主画面预览极光在 Portra 400 胶片与 Portra Endura 相纸上的成像效果"></p>

# Lightroom Classic 物理光谱胶片模拟插件

在 Adobe Lightroom Classic 中调用独立的 SpektraLab Metal GPU 引擎，用 81 个波长计算光线穿过胶片、在相纸上成像的过程。模拟依据胶片与相纸的实测特性和厂商数据表，能表达普通 3D LUT 或预设滤镜难以描述的曝光与印放变化。

## 从 RAW 到相纸

- **图像与目录。** 从原始 RAW 全分辨率显影，返回 16 位 ROMM RGB（ProPhoto RGB）TIFF，采用 ZIP/Deflate 无损压缩。Lightroom 将新版本堆叠在原图上方，并继承星标、色标和层级关键词。
- **配方与版本。** 每张 TIFF 都记录对应的配方修订版本，二次编辑时可以从某一次印放的设置继续调整。默认新建堆叠版本，也可覆盖所选 TIFF。打开 **Spectral Film Simulation** 元数据面板即可查看 Film、Paper、Film Edge、Recipe Key 和 Revision。
- **暗房与批处理。** 在贴合 Lightroom Classic 的中性灰暗房内选择胶片与相纸，通过 Film Edge 添加片边字样和齿孔。同一批照片可以同步参数、一次保存。
- **文件名与虚拟副本。** 桥接支持 Unicode 组合及分解形式（NFC/NFD）的文件名。即使指向同一张 RAW，不同虚拟副本（Virtual Copy）也使用各自的配方键。

## 构建与安装

目前仅支持运行 macOS 14 或更高版本的 Apple Silicon Mac（`arm64`）。构建需要 Xcode 27 或更高版本、Metal 工具链与 Python 3。已在 M4 Mac 上使用 Adobe Lightroom Classic 15.2 验证往返流程。

将 `<your-github-username>` 替换为仓库所有者的 GitHub 用户名。如果 Xcode 缺少 Metal 编译器，先运行 `xcodebuild -downloadComponent MetalToolchain`。

```sh
git clone --recursive 'https://github.com/<your-github-username>/spectral-film-simulation-lrc.git'
cd spectral-film-simulation-lrc
scripts/build_bridge.sh --release
mkdir -p "$HOME/Applications"
ditto "SpektraLab/app/SpektraLab/build/LRBridge/Build/Products/Release-maccatalyst/SpektraLab LR Bridge.app" "$HOME/Applications/SpektraLab LR Bridge.app"
scripts/install_plugin.sh
scripts/install_plugin.sh --check
```

打开 Lightroom Classic 的「文件 → 增效工具管理器」，启用 **Spectral Film Simulation**，在插件设置中选择 `~/Applications/SpektraLab LR Bridge.app`。桥接使用独立的应用包、Bundle ID 与配方存储，可与原版 `/Applications/SpektraLab.app` 隔离共存。

**升级时的名称兼容性。** Lightroom 菜单、插件显示名、元数据标签集和桥接窗口标题均使用 **Spectral Film Simulation**。为保留已有目录的自定义元数据、偏好设置及原地升级能力，桥接沿用 Bundle ID（`com.spektralab.mac.lrbridge`），插件沿用目录名（`SpektraLRBridge.lrplugin`）和标识符（`com.spektralab.lrbridge`），输出沿用 `-spektra.tif` 后缀。在活动监视器和 Dock 中，桥接仍显示为 **SpektraLab LR Bridge**。

## 首次显影、二次编辑与批量保存

1. **首次显影。** 选中一张原始文件在线的 RAW，在 Lightroom 增效工具菜单选择 **Develop in Spectral Film Simulation (RAW)...**。选好胶片和相纸，调整画面，点击 **Save to Lightroom**。
2. **二次编辑。** 选中返回的 TIFF，选择 **Re-edit in Spectral Film Simulation...**。保留 **New Stacked Version** 可新增一个堆叠版本，选择 **Overwrite Existing TIFF** 可更新目录中的同一张照片。
3. **批量保存。** 选中多张 RAW，执行首次显影命令。调好其中一张，点击 **Sync to All…**，选择是否一并同步曝光并确认，再点击 **Batch Save to Lightroom**。

**Lightroom Classic 15.2 的覆盖预览。** 原地覆盖会立即更新磁盘 TIFF 和 Revision 元数据，图库缩略图仍可能显示上一次的画面。选中 TIFF，执行「图库 › 预览 › 构建标准大小预览」（Library → Previews → Build Standard-Sized Previews），或重启 Lightroom Classic。默认写入模式因此保留为新建堆叠版本。

## 仓库结构与本地测试

外层主仓（`main`）包含 Lua 插件、安装脚本和测试。`SpektraLab` 子模块固定桥接分支 `feat/lr-bridge` 的具体提交。插件负责更新 Lightroom 目录，桥接负责渲染 TIFF 和保存配方修订版本。请求与返回结果的格式见[会话协议](docs/session-protocol.md)。

```sh
scripts/test_plugin.sh
scripts/build_bridge.sh
python3 scripts/test_bridge.py
scripts/test_plugin.sh --contract
```

第一条命令检查 Lua 5.1、Swift 会话清单读取和安装流程。后续命令依次构建 Debug 桥接、在隔离的用户目录中测试桥接，并验证 Lua 与桥接之间的协议。桥接测试会下载并校验协议测试使用的 Nikon 样片。

## 上游致谢与开源协议

感谢 [JamesQiu2005/SpektraLab](https://github.com/JamesQiu2005/SpektraLab) 提供 C++20 / Metal GPU 引擎、胶片控制、Film Edge 片边渲染和桌面暗房框架。感谢 Andrea Volpato 的 [andreavolpato/spektrafilm](https://github.com/andreavolpato/spektrafilm) 提供 81 波长物理光谱模型、实测胶片与相纸特性，以及印放与扫描模型。

插件代码采用 GPL-3.0-or-later 协议，GPL v3 全文见 [LICENSE](LICENSE)。上游数据另有授权，其中 spektrafilm 配置数据及其衍生物采用 CC BY-SA 4.0，详见[上游授权说明](SpektraLab/LICENSE/NOTICE.md)。
