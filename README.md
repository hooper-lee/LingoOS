# 🌐 LingoOS — 让整个 Mac，都说你的语言

在 Mac 上读双语网页、划词翻译，写消息时先核对译文再写回原应用。

**[下载 Mac 版（Apple Silicon / Intel）](https://github.com/hooper-lee/LingoOS/releases/latest)** · [模型配置](#模型配置) · [快捷键](#默认快捷键) · [权限与排障](#权限与排障) · [English](README_EN.md)

![macOS 15+](https://img.shields.io/badge/macOS-15%2B-000000?style=flat-square&logo=apple)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
[![Release](https://img.shields.io/github/v/release/hooper-lee/LingoOS?style=flat-square&color=blue)](https://github.com/hooper-lee/LingoOS/releases)
![License](https://img.shields.io/badge/License-MIT-2ea44f?style=flat-square)
![GitHub Stars](https://img.shields.io/github/stars/hooper-lee/LingoOS?style=flat-square&logo=github)

## 安装并完成第一次翻译

1. **安装**　在 macOS 15+ 上解压 `macOS-universal` ZIP，把 `LingoOS.app` 拖进「应用程序」并打开。
2. **配置**　在「引擎与语言」填写[模型服务](#模型配置)的 Base URL、模型名，按需填入 API Key。
3. **试译**　完成指引后，打开「阅读与写作 → 阅读翻译」，点「填入示例」再点「翻译」。

默认设置下，左侧显示英文原句，右侧显示简体中文译文。试译无需辅助功能或录屏权限。

想在网页里对照阅读？[开启浏览器权限](#权限与排障)后，打开一篇外文文章，按 **⌥⌘B**，在页内工具条选择「双语」。

![网页原位双语阅读，示例文章同时显示英文、中文和 LingoOS 语言工具条](docs/web-bilingual-preview.png)

## 模型配置

在首次指引或「设置 → 翻译后端」选择以下任一配置。使用本机模型时，先启动服务并准备好模型。

- **[Ollama](https://docs.ollama.com/api/openai-compatibility)**　Base URL 填 `http://localhost:11434/v1`，模型名从 `ollama list` 的结果中复制。
- **[LM Studio](https://lmstudio.ai/docs/developer/openai-compat)**　Base URL 示例为 `http://localhost:1234/v1`，端口和模型标识以本机服务显示的为准。
- **云端服务**　使用服务商提供的 OpenAI 兼容地址、模型名和 API Key。OpenAI 的 Base URL 为 `https://api.openai.com/v1`。

本机服务未启用认证时，使用 `localhost` 或 `127.0.0.1` 可留空 API Key。LingoOS 会自动在 Base URL 后追加 `/chat/completions`，填写时请省略这段路径。

点「测试连接与模型能力」，先检查「文本生成」是否通过。普通文本翻译无需视觉能力。若示例的原文和译文相同，检查「翻译成」是否选了英语。

## 使用场景

- **读网页**　在 Safari、Chrome、Edge 或 Arc 中直接切换原文、悬停译文、双语、模糊学习和整页译文。工具条可以切换目标语言或打开页面总结，也可以为常用站点开启自动翻译。
- **划词与写作**　在备忘录等应用中选中一句话，点工具条的「翻译」。工具条没有自动出现时按 **⌥T**。选中英文单词可查音标、释义和例句。工具条也支持自定义 AI 动作。在可编辑的选区中，点「替换」可[预览并修改译文](docs/selection-writeback-preview.png)，确认后再写回。
- **编辑 WPS 文档**　在 WPS 文字里悬停阅读当前可见页。应用能确认选区边界时，可替换选中内容或在其后插入译文，原文和译文各限 2,000 字。表格和演示文稿的选区只支持预览和复制。
- **翻译整份文件**　把文件拖进「文件翻译」，可另存 DOCX、XLSX、PPTX 译本、双语 PDF 或逐段对照的 TXT，保留原文件。
- **处理截图和剪贴板**　框选后可以标注、打码、贴图、提字、翻译或识别二维码。剪贴板历史可按文本、链接或图片筛选，支持搜索、分组、置顶和粘贴回原应用。
- **实时字幕与 AI 助手**　实时字幕（预览）支持麦克风和系统声音，可复制双语记录或总结会话。AI 助手支持围绕文本连续追问，使用支持视觉的模型时也可带上截图。
- **从桌面进入**　单击菜单栏图标打开快捷操作，右键点击回到完整工作台。也可把文档或图片拖到贴边胶囊或桌面宠物上。

## 默认快捷键

| 想做什么 | 默认操作 | 会发生什么 |
|---|---|---|
| 翻译选区 | ⌥T | 打开划词工具条，点「翻译」查看结果 |
| 截图与标注 | ⌥S | 框选画面，打开截图工具栏 |
| 截图仅提字 | ⌥⇧S | 框选后将识别文字复制到剪贴板 |
| 查剪贴板历史 | ⇧⌘V | 搜索记录，按回车粘贴回原应用 |
| 翻译输入框，先预览 | ⌥↩ | 查看译文、调整语气，可开启回译校验，再确认写回 |
| 网页原位翻译 | ⌥⌘B | 翻译当前网页，显示页内语言工具条 |
| 整窗 OCR 翻译 | ⌥⇧⌘O | 识别并翻译前台窗口中的文字 |
| 总结页面 | ⌥⌘S | 在侧边卡片查看网页或文档摘要 |

可在「设置 → 快捷键」修改这八项组合键或检查冲突。LingoOS 位于前台时，按 **⌘0** 回到工作台。

「设置 → 通用」中还有两个默认开启的手势。

- **连按三次空格** 会在支持写回的输入框里直接替换原文。想先看译文请用 **⌥↩**。需要撤销时，在原应用按 **⌘Z**。
- **连按两次 ⌘C** 会翻译剪贴板里的文字并弹出结果卡片。

## 界面预览

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshot-studio-preview.png" alt="⌥S 框选画面并标注" width="100%"/><br/><sub>⌥S 框选画面并标注</sub></td>
    <td width="50%" valign="top"><img src="docs/clipboard-history-preview.png" alt="⇧⌘V 查找剪贴板记录，回车粘贴" width="100%"/><br/><sub>⇧⌘V 查找剪贴板记录，回车粘贴</sub></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/office-unified-panel-preview.png" alt="在 WPS 文字中编辑译文并确认写回" width="100%"/><br/><sub>在 WPS 文字中编辑译文并确认写回</sub></td>
    <td width="50%" valign="top"><img src="docs/live-captions-sentence-preview.png" alt="系统声音双语字幕（示例记录）" width="100%"/><br/><sub>系统声音双语字幕（示例记录）</sub></td>
  </tr>
</table>

## 权限与排障

**第一次打不开？** GitHub 发布的应用使用临时签名，未经 Apple 公证。若 macOS 提示无法验证开发者，请先确认下载来源可信，再参考 [Apple 的说明](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)，到「系统设置 → 隐私与安全性」确认打开。

| 功能 | 需要开启什么 |
|---|---|
| 划词、输入框翻译、粘贴回原应用 | 在「系统设置 → 隐私与安全性 → 辅助功能」允许 LingoOS |
| 网页原位翻译 | 允许 LingoOS 自动化控制浏览器。在 Safari 的「开发」或 Chrome、Edge 的「视图 → 开发者」菜单中开启「允许 Apple 事件中的 JavaScript」 |
| 截图、文档可见页识别、系统声音字幕 | 允许屏幕与系统音频录制。字幕还需语音识别权限 |
| 麦克风字幕 | 允许麦克风与语音识别，并选择与讲话一致的语言 |

**覆盖升级后仍提示未授权？** 先确认运行的是「应用程序」中的 LingoOS。若辅助功能开关已开，点击桌面胶囊中的「一键修复权限」，按提示在系统设置中重新勾选，再点「重启 App」。也可从「设置 → 权限与关于」重置旧版权限记录。

## 模型与本地数据

翻译、总结与 AI 助手使用你配置的模型。使用云端接口时，待处理的文字或主动提交的图片会发给该服务。实时字幕在设备上识别语音，字幕翻译仍使用所选模型。API Key 与模型配置保存在本机应用偏好设置（`UserDefaults`）中。

以下数据分别存放在 `~/Library/Application Support/LingoOS/` 下，清除其中一项不会清空另外两项。

- **最近翻译**　`history-v1.json` 最多保存 50 条原文和译文片段。在「工作台 → 最近翻译」点「清空」。
- **翻译缓存**　`lingo-cache-v2.json` 按接口、模型、风格和术语表区分缓存。在「设置 → 通用」点「清除翻译缓存」。
- **剪贴板历史**　`ClipboardHistory/` 最多保留 150 条未置顶记录。按 **⇧⌘V** 调出历史，在筛选菜单里选择「清空未置顶历史」。

应用启动后会记录剪贴板变化。带有临时、隐匿、自动生成或已识别密码管理器标记的内容会被过滤。没有这些标记的敏感文本也可能被记录。

## v2.0.5 更新

- 修复 AI 助手发送消息后窗口超出屏幕的问题，小屏 Mac 上也能看到消息和输入框。
- 划词缺少辅助功能权限时，胶囊会说明原因，并提供权限修复与重启入口。[完整版本记录](https://github.com/hooper-lee/LingoOS/releases)

## 从源码构建

LingoOS 使用 SwiftUI 和 AppKit 开发。构建需要 macOS 15 或更高版本，以及 Xcode 或 Command Line Tools 提供的 Swift 6.0+ 工具链。项目使用 Swift 5 语言模式。

```bash
git clone https://github.com/hooper-lee/LingoOS.git
cd LingoOS
./scripts/build.sh
```

构建结果为 `dist/LingoOS.app` 和带时间戳的 ZIP。可直接打开这个 App 试用。若打算反复安装调试，可先运行 `./scripts/setup-signing.sh`，在登录钥匙串中创建本地签名证书，减少重复授权。

| 目的 | 在仓库根目录执行 |
|---|---|
| 重新构建、替换「应用程序」中的 LingoOS 并启动 | `./scripts/install.sh` |
| 打包 Apple Silicon 和 Intel 通用 ZIP | `mkdir -p tmp && ./scripts/package-share.sh` |
| 编译调试版并运行离线回归测试 | `swift build && .build/debug/LingoOS --regression` |
| 编译调试版并运行系统自检 | `swift build && .build/debug/LingoOS --selftest` |

回归测试覆盖模型路由、翻译缓存、剪贴板、快捷键、截图、Office 副本和网页还原。系统自检还会检查 Apple 离线语言包。模型连接请在「设置 → 翻译后端」测试，App 的权限请在「设置 → 权限与关于」查看，终端自检可能显示终端自己的权限。

## 📂 目录结构

```text
LingoOS/
├── Package.swift                 # SwiftPM 工程定义（macOS 15+, Swift 5 语言模式）
├── Resources/                    # Info.plist、Entitlements、应用图标与桌面宠物素材
├── Sources/PageTranslator/
│   ├── App/                      # 生命周期、设置、剪贴板持久化存储、历史记录、自定义动作与回归测试
│   ├── Capture/                  # AX / Apple Events / ScreenCaptureKit / Vision OCR / Office 与 PDF 导出
│   ├── Hotkey/                   # Carbon 全局热键中心与动态快捷键定义
│   ├── Translate/                # LLM-only 路由、分块、词典查询与缓存
│   ├── UI/                       # 主工作台、贴边胶囊/宠物、截图工作台与桌面贴图、剪贴板浮窗、实时字幕
│   └── Util/                     # 浏览器 JS 权限辅助与进程重启工具
├── docs/                         # 界面预览图与交互设计文档
└── scripts/                      # 构建、签名、本地安装、通用分发打包脚本
```

---

## 📄 开源协议

本项目基于 [MIT License](LICENSE) 开源。
