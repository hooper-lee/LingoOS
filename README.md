# 🌐 LingoOS — 让整个 Mac，都说你的语言

在原网页读双语内容，在其他应用划词查译，也可以把确认过的译文写回文档。LingoOS 是用 SwiftUI 和 AppKit 开发的原生 macOS 应用。

![macOS](https://img.shields.io/badge/macOS-15%2B-000000?style=flat-square&logo=apple)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
[![Release](https://img.shields.io/github/v/release/hooper-lee/LingoOS?style=flat-square&color=blue)](https://github.com/hooper-lee/LingoOS/releases)
![License](https://img.shields.io/badge/License-MIT-2ea44f?style=flat-square)
[![GitHub Stars](https://img.shields.io/github/stars/hooper-lee/LingoOS?style=flat-square&logo=github)](https://github.com/hooper-lee/LingoOS/stargazers)

🌐 [English](README_EN.md) | 🇨🇳 **中文**

> **🚀 需要免配置即开即用、Apple 公证免拦截与更多专业工作流？试试 [LingoOS Pro](https://lingoos.app/zh-hans/?utm_source=github-community)**
>
> **LingoOS Pro** 是独立签名的 Apple 公证正式版（安装与 Sparkle 自动更新不再触发系统拦截或丢失辅助功能权限），额外提供：**免 API Key 的 LingoOS Cloud 托管模型（7 天免绑卡免费试用）或一次性 BYOK 买断授权**、**按住说话语音快捷指令（支持自定义单键/组合键）**、**云端实时会议同传（7 天试用含 15 分钟 / Pro 每月含 120 分钟）**、**随附 Safari 原生整页/双语扩展**、**Pages / Word / Google Docs 选区写回**、**PDF 双语对照阅读**、**专业术语库与翻译记忆**，以及**带发言人标注的 AI 会议纪要与双语 SRT 字幕导出**。可与社区版并排安装、各自保留独立配置。
> 👉 [下载 Apple 公证版 DMG](https://lingoos.app/zh-hans/download?utm_source=github-community) · [查看方案对比](https://lingoos.app/zh-hans/pricing?utm_source=github-community)

![网页原位双语阅读，示例文章同时显示英文、中文和 LingoOS 语言工具条](docs/web-bilingual-preview.png)

## 安装并完成第一次翻译

1. 在 [GitHub Releases](https://github.com/hooper-lee/LingoOS/releases/latest) 下载名称中带有 `macOS-universal` 的 ZIP。支持 macOS 15 及以上版本，兼容 Apple Silicon 和 Intel。解压后将 `LingoOS.app` 拖到「应用程序」再打开。社区包使用临时签名，若首次启动被系统拦下，可在「系统设置 → 隐私与安全性」中确认打开。
2. 在首次使用指引或「设置 → 翻译后端」填写 OpenAI 兼容服务的 Base URL、模型名和 API Key，再点「测试连接与模型能力」。也可连接本机运行的 Ollama 或 LM Studio，使用 `localhost` 地址时可留空密钥。
3. 在「系统设置 → 隐私与安全性 → 辅助功能」中允许 LingoOS。在备忘录中选中一句外文，按 **⌥T** 打开划词工具条，再点「翻译」查看结果。想试首图的效果，可以打开 Safari 或 Chrome 网页，按 **⌥⌘B**，再在页内工具条上点「双语」。

## 使用场景

- **读网页**　在 Safari、Chrome、Edge 或 Arc 中直接切换原文、悬停译文、双语、模糊学习和整页译文。工具条可以切换目标语言或打开页面总结，也可以为常用站点开启自动翻译。
- **读写文档**　在 WPS 文字里悬停阅读当前可见页。选中一句后，在同一面板编辑译文，再确认替换或插入。表格和演示文稿支持只读查看。要交付整个文件，可单独导出 DOCX、XLSX、PPTX 译本或双语 PDF。
- **写消息与查词**　在输入框中用翻译面板调整语气、核对回译，再写回原应用。选中英文单词可查音标、释义和例句。划词工具条还支持自定义 AI 动作。
- **处理截图和剪贴板**　框选后可以标注、打码、贴图、提字、翻译或识别二维码。剪贴板历史可按文本、链接或图片筛选，支持搜索、分组、置顶和粘贴回原应用。
- **听字幕、问 AI**　实时字幕（预览）支持麦克风和系统声音，可复制双语记录或总结会话。AI 助手支持围绕文本连续追问，使用支持视觉的模型时也可带上截图。
- **从桌面进入**　菜单栏、贴边胶囊和桌面宠物都能呼出常用操作。把文档或图片拖到悬浮入口即可开始处理。

## 默认快捷键

| 想做什么 | 默认操作 | 会发生什么 |
|---|---|---|
| 翻译选区 | ⌥T | 打开划词工具条，点「翻译」查看结果 |
| 截图与标注 | ⌥S | 框选画面，打开截图工具栏 |
| 截图仅提字 | ⌥⇧S | 框选后将识别文字复制到剪贴板 |
| 查剪贴板历史 | ⇧⌘V | 搜索记录，按回车粘贴回原应用 |
| 翻译输入框，先预览 | ⌥↩ | 查看译文、调整语气，可开启回译校验，再确认写回 |
| 网页原位翻译 | ⌥⌘B | 显示页内语言工具条 |
| 整窗 OCR 翻译 | ⇧⌥⌘O | 识别并翻译前台窗口中的文字 |
| 总结页面 | ⌥⌘S | 在侧边卡片查看网页或文档摘要 |

这八项全局快捷键可在「设置 → 快捷键」中更换。另有两个快捷手势：在支持写回的输入框末尾**连按三次空格**会直接替换为译文，可在原应用用 ⌘Z 撤销。**连按两次 ⌘C** 可快速查译。LingoOS 位于前台时，⌘0 打开主工作台。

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

| 功能 | 需要开启什么 |
|---|---|
| 划词、输入框翻译、粘贴回原应用 | 在「系统设置 → 隐私与安全性 → 辅助功能」允许 LingoOS |
| 网页原位翻译 | 允许 LingoOS 自动化控制浏览器，并在浏览器开发菜单开启「允许 Apple 事件中的 JavaScript」 |
| 截图、文档可见页识别、系统声音字幕 | 允许屏幕与系统音频录制。字幕还需语音识别权限 |
| 麦克风字幕 | 允许麦克风与语音识别，并选择与讲话一致的语言 |

**覆盖升级后仍提示未授权？** 先确认运行的是「应用程序」中的 LingoOS。若辅助功能开关已开，点击桌面胶囊中的「一键修复权限」，按提示在系统设置中重新勾选，再点「重启 App」。也可从「设置 → 权限与关于」重置旧版权限记录。

## 模型与本地数据

翻译、总结与 AI 助手使用你配置的模型。使用云端接口时，待处理的文字或主动提交的图片会发给该服务。需要在本机处理时，可选择本机运行的兼容模型。字幕的语音识别在设备上完成。

- 翻译缓存位于 `~/Library/Application Support/LingoOS/lingo-cache-v2.json`，按接口、模型、风格和术语表区分，可在设置中清空。
- 剪贴板历史位于 `~/Library/Application Support/LingoOS/ClipboardHistory/`，最多保留 150 条未置顶记录。应用按剪贴板标记过滤临时、隐匿、自动生成及已识别的密码管理器条目。无标记的普通文本可能进入历史。

## v2.0.5 更新

- 修复 AI 助手发送消息后窗口超出屏幕的问题，小屏 Mac 上也能看到消息和输入框。
- 划词缺少辅助功能权限时，胶囊会说明原因，并提供权限修复与重启入口。[完整版本记录](https://github.com/hooper-lee/LingoOS/releases)

## 从源码构建

使用 Xcode 或 Apple Command Line Tools 提供的 Swift 6.0+ 工具链。工程以 Swift 5 语言模式编译。

```bash
# 1. 克隆仓库
git clone https://github.com/hooper-lee/LingoOS.git
cd LingoOS

# 2. （推荐）创建本地自签名证书，使辅助功能/录屏权限在重编译后保持有效
./scripts/setup-signing.sh

# 3. 编译 Release 包、安装到 /Applications/LingoOS.app 并自动启动
./scripts/install.sh
```

常用开发与打包脚本：

```bash
./scripts/build.sh            # 构建、签名并生成 dist/LingoOS.app 与带构建号的 ZIP
./scripts/package-share.sh    # 构建 Apple Silicon + Intel 通用测试分享包（dist/）
swift build                   # 开发调试构建
.build/debug/LingoOS --selftest
.build/debug/LingoOS --regression
```

> 说明：`--regression` 不依赖 XCTest（仅需 Command Line Tools），离线使用内存 fixture 与 WebKit 校验语言识别、缓存隔离、LLM-only 路由、剪贴板历史存储与热键编码、截图渲染与二维码扫描、Office 副本与 DOM 还原等核心行为。

系统自检还会检查 Apple 离线语言包。要确认当前 LLM 能否翻译，请使用设置里的模型连接测试。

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
