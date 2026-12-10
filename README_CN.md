<h1 align="center">Spectral Film Simulation · Lightroom Classic 光谱胶片模拟插件</h1>

<p align="center"><a href="README.md">English</a> · 简体中文</p>

<p align="center">
  <img src="https://img.shields.io/badge/Apple_Silicon-macOS_14%2B-555?style=flat-square&amp;labelColor=555" alt="Apple Silicon · macOS 14+">
  <img src="https://img.shields.io/badge/tested-Lightroom_Classic_15.2-555?style=flat-square&amp;labelColor=555" alt="tested · Lightroom Classic 15.2">
  <img src="https://img.shields.io/badge/license-GPL--3.0--or--later-555?style=flat-square&amp;labelColor=555" alt="license · GPL-3.0-or-later">
</p>

Spectral Film Simulation 为 Adobe Lightroom Classic 提供独立的 Metal 暗房，直接从原始 RAW 显影。常规 3D LUT 或预设调整 Lightroom 的渲染结果；桥接则以 5 nm 为间隔，在 81 个波长上模拟胶片曝光与相纸印放。模型使用 spektrafilm 的胶片与相纸实测特性数据，也提供 SpektraLab 依据厂商公开数据表数字化的其他胶卷。

<p align="center"><img src="docs/images/lrc-bridge-darkroom.png" width="840" alt="暗房中极光画面的印放预览与胶片控制面板"></p>
<p align="center"><em>桥接暗房：极光画面，胶片 Portra 400，相纸 Portra Endura。</em></p>

## 从 RAW 到相纸

| 环节 | 结果 |
| --- | --- |
| 输入 | 桥接独立解码原始 RAW，不读取 Lightroom「修改照片」参数。原件离线或仅有智能预览时会拒绝处理。 |
| 计算 | 以 5 nm 为步进，在 81 个波长上计算光线经过胶片与相纸的成像过程。 |
| 文件 | 全分辨率 16 位 ROMM RGB（ProPhoto RGB）TIFF，采用 ZIP/Deflate 无损压缩。 |
| 目录 | Lightroom 将新 TIFF 堆叠在原图上方，并复制星标、色标与层级关键词。 |

每张 TIFF 都记录自己的配方修订。**Re-edit** 从该修订继续，默认选择 **New Stacked Version**。仅当像素尺寸一致时，才可选择 **Overwrite Existing TIFF**。虚拟副本各自拥有独立配方键，文件名兼容 Unicode NFC 与 NFD 两种形式。

## 构建与安装

**仅支持 Apple Silicon（`arm64`），要求 macOS 14 或更高版本。** 构建需要 Xcode 27、Metal 工具链与 Python 3。如缺少 Metal 编译器，请运行 `xcodebuild -downloadComponent MetalToolchain`。往返流程已在 M4 Mac 与 Adobe Lightroom Classic 15.2 上验证。

1. **克隆仓库与子模块。**

   ```sh
   git clone --recursive https://github.com/Tianming-Liu/spectral-film-simulation-lrc.git && cd spectral-film-simulation-lrc
   ```

2. **构建发布版桥接应用。**

   ```sh
   scripts/build_bridge.sh --release
   ```

3. **安装桥接应用与插件。** 最后一条命令校验已部署的 Lua 插件副本。

   ```sh
   mkdir -p "$HOME/Applications"
   ditto "SpektraLab/app/SpektraLab/build/LRBridge/Build/Products/Release-maccatalyst/SpektraLab LR Bridge.app" "$HOME/Applications/SpektraLab LR Bridge.app"
   scripts/install_plugin.sh
   scripts/install_plugin.sh --check
   ```

4. **在 Lightroom Classic 中启用插件。** 打开「文件 → 增效工具管理器」，启用 **Spectral Film Simulation**，在插件设置中选择 `~/Applications/SpektraLab LR Bridge.app`。若 Lightroom 已经打开，请重新载入插件。桥接有独立的 Bundle ID 与配方存储，可与单独安装的 SpektraLab 共存。

## 在 Lightroom Classic 中使用

「图库」菜单和「文件 → 增效工具」均提供三条命令，菜单名称随界面语言而异。请保持原始 RAW 在线。仅有智能预览时无法处理，Lightroom「修改照片」参数也不会传入暗房。

首项 **Open in Spectral Film Simulation...** 自动将原 RAW 转入显影，将带有效修订标记的衍生 TIFF 转入重编辑。两类同时可用时请选择一类或取消。对话框按可执行数计数，并列出跳过项的路径和原因。其后依次保留 Develop 和 Re-edit 两个手动入口。

默认安装会复制插件，开发时可用 `--link` 创建符号链接。快捷键需显式启用。

```sh
scripts/install_plugin.sh --link --with-shortcuts
scripts/install_plugin.sh --with-shortcuts --shortcut '@k'
scripts/install_plugin.sh --remove-shortcuts
```

默认快捷键为 Shift + Command + Y（⇧⌘Y，`$@y`），已在 macOS 上的 Lightroom Classic 15.2 中核验，无快捷键冲突。可用 `--shortcut` 自选其他按键。

Lightroom Classic 15.2 在命令标题前添加三个 ASCII 空格。安装器按收据迁移旧标题，并在系统设置的「App 快捷键」中登记 Lightroom。移除时，只有该登记由工具添加且 Lightroom 已无其他自定义快捷键，才会清理登记。

可组合不重复的修饰符 `^` Control、`~` Option、`$` Shift、`@` Command，末尾接一个 ASCII 小写字母或数字。工具在 `com.adobe.LightroomClassicCC7` 中设置该菜单键并记录归属，保留原有绑定（包括同值绑定）。遇到已占用或手动更改的绑定会报告冲突。安装时请关闭系统快捷键编辑面板；重启 Lightroom 后在当前模块检查菜单并按键验证。单独移除快捷键会保留插件，配合 `--uninstall` 可同时移除两者。单独卸载插件会保留快捷键。


1. **首次印放。** 选择 RAW，执行 **Develop in Spectral Film Simulation (RAW)...**。在中性灰暗房中选择胶片与相纸，按需开启 **Film Edge** 添加片边字样和齿孔，然后点击 **Save to Lightroom**。
2. **二次编辑。** 选中返回的 TIFF，执行 **Re-edit in Spectral Film Simulation...**。调整这次印放的配方后，可新建堆叠版本，也可覆盖所选 TIFF。
3. **批量保存。** 选中多张 RAW，执行首次显影命令。调好一张后点击 **Sync to All…**，选择是否一并同步曝光，再点击 **Batch Save to Lightroom**。

在元数据面板中选择 **Spectral Film Simulation** 标签集，即可查看 Film、Paper、Film Edge、Recipe Key 和 Revision。

## 为兼容保留的名称

Lightroom 菜单、元数据标签集及桥接窗口均显示 **Spectral Film Simulation**。为兼容已有安装和目录，保留以下标识。

| 组件 | 名称或标识 |
| --- | --- |
| 桥接应用 · Bundle ID | `SpektraLab LR Bridge.app` · `com.spektralab.mac.lrbridge` |
| 活动监视器进程 | **SpektraLab LR Bridge** |
| 插件目录 · 工具包 ID | `SpektraLRBridge.lrplugin` · `com.spektralab.lrbridge` |
| TIFF 文件名后缀 | `-spektra.tif` |

## 已知边界

原地覆盖要求像素尺寸一致，磁盘上的 TIFF 和 Revision 会立即更新。Lightroom Classic 15.2 的图库缩略图仍可能显示旧图。选中 TIFF，执行「图库 → 预览 → 构建标准大小预览」，或重启 Lightroom Classic。因此，默认保存方式为 **New Stacked Version**。桥接仅支持 Apple Silicon Mac。

## 仓库结构与测试

外层主仓（`main`）包含 Lua 插件、安装脚本与测试。`SpektraLab` 子模块固定到 `feat/lr-bridge` 分支的具体提交。插件负责更新目录，桥接负责渲染 TIFF 和保存配方修订。请求与返回结果的格式见[会话协议](docs/session-protocol.md)。

如果只需构建与使用插件，可跳过以下测试。

```sh
scripts/test_plugin.sh
scripts/build_bridge.sh
python3 scripts/test_bridge.py
scripts/test_plugin.sh --contract
```

第一条命令检查 Lua 5.1 插件、Swift 会话清单读取器及安装场景。后续命令依次构建 Debug 桥接应用、在临时用户目录中运行桥接测试，并验证 Lua 与桥接之间的协议。桥接测试会下载并校验协议测试所用的 Nikon 样片。

## 上游致谢与开源协议

感谢 [JamesQiu2005/SpektraLab](https://github.com/JamesQiu2005/SpektraLab) 提供 C++20/Metal GPU 引擎、胶片控制、Film Edge 片边渲染与桌面暗房框架。

感谢 Andrea Volpato 的 [andreavolpato/spektrafilm](https://github.com/andreavolpato/spektrafilm) 提供 81 波长物理光谱模型、胶片与相纸实测特性数据，以及印放与扫描模型。

插件与 SpektraLab 桥接引擎采用 **GPL-3.0-or-later**，协议全文见 [LICENSE](LICENSE)。spektrafilm 特性数据及其衍生物采用 **CC BY-SA 4.0**，详见[上游授权说明 · `SpektraLab/license/NOTICE.md`](https://github.com/Tianming-Liu/SpektraLab/blob/379f599dc101f5b9e1c0159d77d1d58389941cb7/license/NOTICE.md)。
