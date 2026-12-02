# 🌐 LingoOS — 让整个 Mac，都说你的语言

> 原生 macOS AI 翻译与跨应用阅读助手 — 无 Electron 等第三方运行时，覆盖网页原位翻译、文档阅读与写回、划词工具条、输入框原地译、截图 OCR、文件拖拽与双语实时字幕

![macOS](https://img.shields.io/badge/macOS-15%2B-000000?style=flat-square&logo=apple)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
[![Release](https://img.shields.io/github/v/release/hooper-lee/LingoOS?style=flat-square&color=blue)](https://github.com/hooper-lee/LingoOS/releases)
![License](https://img.shields.io/badge/License-MIT-2ea44f?style=flat-square)
[![GitHub Stars](https://img.shields.io/github/stars/hooper-lee/LingoOS?style=flat-square&logo=github)](https://github.com/hooper-lee/LingoOS/stargazers)

🌐 [English](README_EN.md) | 🇨🇳 **中文**

---

## ✨ 核心特性

- **桌面贴边极简胶囊 & 外星人桌面宠物**：提供可一键切换的两种桌面悬浮形态——紧贴屏幕左/右边缘并带有机圆弧的**极简胶囊**（自动磁吸贴边，点击图标翻译或 `+` 展开快捷面板），以及支持空闲漫游的**外星人宠物**；**支持将文件或图片直接拖入浮窗立即翻译**。
- **免扩展浏览器原位网页翻译**：基于 Apple Events 直接驱动 Safari / Chrome / Edge / Arc 的页面 DOM，无需安装浏览器扩展即可切换「查看原文 / 悬停看译文 / 双语对照 / 模糊学习 / 整页译文」，支持站点自动规则、`MutationObserver` 动态增量与侧边网页总结浮层，并保留事件监听与表单状态。
- **高频顺手快捷触发**：
  - **输入框连按 3 次空格**：在任意外部输入框末尾连敲 3 下空格，自动原地替换为译文（原应用可用 `⌘Z` 撤销）；
  - **双击 `⌘C`**：快速翻译剪贴板或当前选区并弹出译文卡片；
  - **拖动浮窗自动 Pin**：拖动工具条或结果卡标题栏即可自动固定位置；
  - **输入翻译 & 回译校验**：翻译后同步附带回译校验，支持自然/商务/礼貌/简洁/客服多种语气。
- **专业深耕辅助**：
  - **单词自动词典模式**：选中英文单词自动展示美/英音标、词性释义、高频词组、双语例句与近义词；
  - **多引擎并行对比**：同步对比 Apple 离线翻译、DeepL 与 LLM 的翻译结果；
  - **自定义划词 AI 动作**：在选区工具条自定义 Prompt 动作，一键执行解释、总结、润色或定制处理。
- **WPS / Office 文档阅读与写回**：基于 ScreenCaptureKit + Vision 预读当前可见页，支持轻量悬停气泡、当前页只读覆盖与页面总结；选中文字可编辑译文并经前后校验安全写回（表格与演示文稿保持只读），也支持导出保留排版的 DOCX/XLSX/PPTX 译本与双语 PDF。
- **截图 OCR（智能合并断行 & 纯提字）**：框选屏幕任意区域本地识别（`⇧⌥⌘O`），智能合并英文/段落断行，按 `Tab` 可在「截图翻译」与「纯提字自动复制」间切换。
- **双语实时字幕（预览）**：支持麦克风与系统音频捕获，整句稳定识别后翻译并叠加悬浮双语字幕条，支持会话总结与记录复制。
- **隐私优先架构**：支持「仅本地模式」（严格使用离线 Apple Translation）与本地 `localhost` LLM；本地翻译缓存仅存译文哈希映射，不保存原文明文。

---

## ⌨️ 场景与快捷操作

| 场景 | 触发方式 / 入口 | 说明 |
|---|---|---|
| **划词阅读与 AI 操作** | 选中文字自动工具条 / `⌥T`（兼容支持） | 选区附近弹出翻译、解释、总结、词典或自定义 AI 动作 |
| **双击复制查译** | 任意应用连按两次 `⌘C` | 弹出译文卡片（单词自动切为词典视图） |
| **输入框原地翻译** | 输入框连按 3 次空格 / `⌥Enter` | 原地替换为目标语言（支持原应用 `⌘Z` 撤销与回译校验） |
| **网页原位翻译** | 悬浮入口 / `⌥⌘B` | 在 Chrome / Safari / Edge / Arc 原网页切换 5 种阅读模式 |
| **截图 OCR / 提字** | `⇧⌥⌘O`（`Tab` 切换模式，`Esc` 取消） | Vision 本地识别并原地浮层译文，或纯提取文字复制 |
| **文件拖拽翻译** | 将文件拖至极简胶囊 / 宠物 | 支持 DOCX、XLSX、PPTX、PDF、TXT/MD/RTF 与常见图片 |
| **WPS / Office 阅读** | 悬浮入口「翻译文档」 | 仅读取当前可见页并支持悬停看译文、总结与确认写回 |
| **返回主工作台** | 点击菜单栏 / ⌘0 / 展开面板入口 | 管理引擎设置、网站规则、翻译历史、实时字幕与环境自检 |

---

## 📸 界面预览

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/selection-writeback-preview.png" alt="划词与替换预览" width="100%"/>
      <br/><sub><b>划词结果与可编辑写回预览</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/office-unified-panel-preview.png" alt="统一文档控制与选区操作面板" width="100%"/>
      <br/><sub><b>Office 统一阅读与选区操作面板</b></sub>
    </td>
  </tr>
  <tr>
    <td align="center" colspan="2">
      <img src="docs/live-captions-sentence-preview.png" alt="双语实时字幕" width="82%"/>
      <br/><sub><b>实时字幕（整句识别与双语记录）</b></sub>
    </td>
  </tr>
</table>

---

## 🚀 快速开始

### 环境要求

- **操作系统**：macOS 15.0 (Sequoia) 或更高版本（支持 Apple Silicon 与 Intel Mac）
- **编译工具**：Xcode 或 Apple Command Line Tools（Swift 6.0+ 工具链，工程使用 Swift 5 语言模式；Xcode 16+ / SwiftPM，仅源码编译时需要）

### 直接下载安装包（推荐）

1. 前往 [GitHub Releases](https://github.com/hooper-lee/LingoOS/releases/latest) 下载最新的通用安装包 `LingoOS-2.0.1-macOS-universal-*.zip`（同时兼容 Apple Silicon 与 Intel Mac）。
2. 解压后将 `LingoOS.app` 拖入「应用程序（`/Applications`）」文件夹。
3. 开源分发包使用临时签名、未经 Apple 公证：首次启动请右键 `LingoOS.app` → 选择「打开」并确认；或在终端执行 `xattr -cr /Applications/LingoOS.app` 后直接双击启动。首次启动会自动进入 **4 步交互式使用指引**，覆盖核心能力、系统权限一键检测授权、翻译引擎与目标语言选择，以及高频快捷操作速查；也可从首页「使用指引」、菜单栏或顶部菜单随时重开。

### 本地构建与安装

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

> 说明：`--regression` 不依赖 XCTest（仅需 Command Line Tools），离线使用内存 fixture 与 WebKit 校验语言识别、缓存隔离、隐私拦截、Office 副本与 DOM 还原、悬浮交互及文件拖拽支持等核心行为。

---

## 🔐 系统权限说明

LingoOS 仅在实际使用对应功能时按需请求 macOS 权限：

| 权限 | 用途 | 系统设置位置 |
|---|---|---|
| **辅助功能** | 读取外应用选区文字、连按 3 空格监控与确认写回 | 系统设置 → 隐私与安全性 → 辅助功能 |
| **屏幕与系统音频录制** | 截图 OCR、WPS/Office 可见页识别、系统音频字幕 | 系统设置 → 隐私与安全性 → 屏幕录制与系统音频录音 |
| **自动化** | 控制 Chrome / Safari / Edge / Arc 注入原位译文 | 首次触发网页翻译时点击「好」（浏览器需开启「允许 Apple 事件中的 JavaScript」） |
| **麦克风与语音识别** | 麦克风实时双语字幕 | 系统设置 → 隐私与安全性 → 麦克风 / 语音识别 |

---

## 🛡️ 翻译引擎与隐私

- **支持的引擎**：Apple Translation（本机离线语言包）、DeepL API（Free / Pro）、任意 OpenAI 兼容接口（含本机 `localhost` 模型如 Ollama / LM Studio 等，允许免 Key）。
- **仅本地模式**：开启后只调用本机 Apple Translation，拦截一切云端大模型增强与云端回退。
- **翻译缓存**：保存在 `~/Library/Application Support/LingoOS/lingo-cache-v2.json`，以语言对、引擎、模型、风格与术语表隔离键空间，仅存储文本哈希对应的译文结果，不保留原文明文，可在设置中随时清空。

---

## 📂 目录结构

```text
LingoOS/
├── Package.swift                 # SwiftPM 工程定义（macOS 15+, Swift 5 语言模式）
├── Resources/                    # Info.plist、Entitlements、应用图标与桌面宠物素材
├── Sources/PageTranslator/
│   ├── App/                      # 生命周期、设置、历史记录、自定义动作与回归测试
│   ├── Capture/                  # AX / Apple Events / ScreenCaptureKit / Vision OCR / Office 与 PDF 导出
│   ├── Hotkey/                   # Carbon 全局热键（无障碍权限前也可生效）
│   ├── Translate/                # Apple / DeepL / OpenAI 兼容路由、分块、词典查询与缓存
│   ├── UI/                       # 主工作台、贴边胶囊/宠物、网页与文档控制条、划词工具条与实时字幕
│   └── Util/                     # 浏览器 JS 权限辅助与进程重启工具
├── docs/                         # 界面预览图与交互设计文档
└── scripts/                      # 构建、签名、本地安装、通用分发打包脚本
```

---

## 📄 开源协议

本项目基于 [MIT License](LICENSE) 开源。
