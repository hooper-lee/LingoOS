# 🌐 LingoOS — 让整个 Mac，都说你的语言

> 原生 macOS AI 翻译与跨应用效率工作台 — 无 Electron 等第三方运行时，覆盖网页原位翻译、交互式截图工作台、悬浮剪贴板历史、文档阅读与写回、划词工具条、输入框原地译、文件拖拽与双语实时字幕

![macOS](https://img.shields.io/badge/macOS-15%2B-000000?style=flat-square&logo=apple)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
[![Release](https://img.shields.io/github/v/release/hooper-lee/LingoOS?style=flat-square&color=blue)](https://github.com/hooper-lee/LingoOS/releases)
![License](https://img.shields.io/badge/License-MIT-2ea44f?style=flat-square)
[![GitHub Stars](https://img.shields.io/github/stars/hooper-lee/LingoOS?style=flat-square&logo=github)](https://github.com/hooper-lee/LingoOS/stargazers)

🌐 [English](README_EN.md) | 🇨🇳 **中文**

---

## ✨ 核心特性

- **桌面贴边极简胶囊 & 外星人桌面宠物**：提供可一键切换的两种桌面悬浮形态——紧贴屏幕左/右边缘并带有机圆弧的**极简胶囊**（自动磁吸贴边，点击图标翻译或 `+` 展开简版工作台），以及支持空闲漫游的**外星人宠物**；**点击或右键桌面/其他窗口自动收起展开面板**；**支持将文件或图片直接拖入浮窗立即翻译**；关闭或最小化主工作台后再打开会精确还原上次操作的页面与设置子页。
- **交互式截图工作台（Screenshot Studio）**：通过 `ScreenCaptureKit` 定屏框选并实时显示 `W × H` 尺寸气泡，支持 **8 控点缩放与选区拖拽移动**；底部悬浮玻璃工具栏内置**矩形 / 椭圆 / 直线 / 箭头 / 自由画笔 / 行内文字 / 荧光笔标注**、**马赛克与高斯模糊**、**自动递增序号**、**贴图到桌面（📌，支持滚轮缩放、透明度调节与右键 OCR/翻译）**、**截图翻译（支持下拉切换目标语言）**、**OCR 纯提字**、**二维码 / 条形码识别**、**发送到 AI 助手提问**、**撤销/重做**、**保存 PNG** 与**一键复制**。
- **悬浮剪贴板历史工作台（Clipboard History）**：随时按 `⇧⌘V`（或从菜单栏 / 胶囊打开）唤出悬浮剪贴板窗口，内置顶部分组胶囊栏（`1 全部`、`2 剪贴板`、`+` 新建自定义分组）、实时关键词搜索、按文本 / 链接 / 图片筛选、来源应用图标与图片缩略图预览，支持键盘 `↑/↓` 选择、`↩`/单击直接粘贴回原应用、`⌘C` 复制、`⌘T` 一键翻译、`⌘1-9` 切分组、置顶保护与右键 OCR/发往 AI 助手，本地持久化上限 150 条未置顶记录。
- **免扩展浏览器原位网页翻译**：基于 Apple Events 直接驱动 Safari / Chrome / Edge / Arc 的页面 DOM，无需安装浏览器扩展即可切换「查看原文 / 悬停看译文 / 双语对照 / 模糊学习 / 整页译文」，支持站点自动规则、`MutationObserver` 动态增量与侧边网页总结浮层，并保留事件监听与表单状态；首次使用时会清晰区分浏览器 JS 开关与 macOS 自动化权限并提供快捷引导。
- **高频顺手快捷触发**：
  - **输入框连按 3 次空格**：在任意外部输入框末尾连敲 3 下空格，自动原地替换为译文（原应用可用 `⌘Z` 撤销）；
  - **双击 `⌘C`**：快速翻译剪贴板或当前选区并弹出译文卡片；
  - **全功能快捷键自定义**：划词、截图、提字、输入翻译、网页对照、整窗 OCR、总结与剪贴板历史共 **8 项全局快捷键**均可在「设置 → 快捷键」点击录制修改，带冲突检测与一键恢复默认；
  - **输入翻译 & 回译校验**：翻译后同步附带回译校验，支持自然/商务/礼貌/简洁/客服多种语气。
- **专业深耕与纯 LLM 翻译架构**：
  - **单词自动词典模式**：选中英文单词自动展示美/英音标、词性释义、高频词组、双语例句与近义词；
  - **纯大模型路由**：所有翻译、总结与 AI 助手均直接调用所配置的 OpenAI 兼容 LLM（云端或本机 `localhost` Ollama / LM Studio），移除本地离线系统兜底，确保译文风格、术语表与上下文一致；
  - **自定义划词 AI 动作**：在选区工具条自定义 Prompt 动作，一键执行解释、总结、润色或定制处理。
- **WPS / Office 文档阅读与写回**：基于 ScreenCaptureKit + Vision 预读当前可见页，支持轻量悬停气泡、当前页只读覆盖与页面总结；选中文字可编辑译文并经前后校验安全写回（表格与演示文稿保持只读），也支持导出保留排版的 DOCX/XLSX/PPTX 译本与双语 PDF。
- **双语实时字幕（预览）**：支持麦克风与系统音频捕获，整句稳定识别后翻译并叠加悬浮双语字幕条，支持会话总结与记录复制。

---

## ⌨️ 场景与默认快捷键

> 以下全局快捷键均可在 **设置 → 快捷键** 中自由更换，菜单栏与使用指引会自动同步显示你的自定义按键。

| 场景 | 默认快捷键 / 触发方式 | 说明 |
|---|---|---|
| **划词阅读与 AI 操作** | 选中文字自动工具条 / `⌥T` | 选区附近弹出翻译、解释、总结、词典或自定义 AI 动作 |
| **交互式截图工作台** | `⌥S` / 胶囊「截图」 | 定屏框选、8 控点微调、标注、马赛克、贴图、翻译、提字与二维码识别 |
| **截图仅提字（纯 OCR）** | `⌥⇧S` | 框选区域识别文字并自动复制到剪贴板 |
| **悬浮剪贴板历史** | `⇧⌘V` / 胶囊「剪贴板」 | 分组、搜索、粘贴回原应用、图片/文本翻译与发往 AI 助手 |
| **输入框原地翻译** | 输入框连按 3 次空格 / `⌥↩` | 原地替换为目标语言（支持原应用 `⌘Z` 撤销与回译校验） |
| **网页原位翻译** | 悬浮入口 / `⌥⌘B` | 在 Chrome / Safari / Edge / Arc 原网页切换 5 种阅读模式 |
| **整窗 OCR 翻译** | `⇧⌥⌘O` | 截取前台窗口画面进行 OCR 翻译 |
| **总结当前页面** | `⌥⌘S` | 在右侧侧边卡片生成结构化页面/文档总结 |
| **双击复制查译** | 任意应用连按两次 `⌘C` | 弹出译文卡片（单词自动切为词典视图） |
| **文件拖拽翻译** | 将文件拖至极简胶囊 / 宠物 | 支持 DOCX、XLSX、PPTX、PDF、TXT/MD/RTF 与常见图片 |
| **打开主工作台** | 点击菜单栏 / `⌘0` | 自动恢复上次操作页面，管理引擎、规则、快捷键与环境自检 |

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

## 📝 更新日志

### `v2.0.5`
- **修复 AI 助手发送消息后窗口溢出屏幕**：为工作台主窗口 `NSHostingController` 关闭动态窗口尺寸联动（`sizingOptions = []`）并钳制屏幕可见区，优化 `AIPane` 上下文折起、顶部 7 项动作栏横向滚动、消息气泡最大宽度与底部输入框约束，彻底解决发送消息后界面被撑大并滑出屏幕的问题。
- **修复划词翻译每次重复弹窗索要辅助功能权限**：未授权时不再每次静默重复弹出系统权限框，改为在桌面胶囊明确诊断原因（例如覆盖更新导致旧版授权失效、未重启或运行在临时/非「应用程序」目录），并直接提供**「一键修复权限」**与**「重启 App」**快捷按钮；同时支持授权变更激活后自动热恢复事件监听。

### `v2.0.4`
- **修复模型配置卡顿与重影**：`AppDelegate` 仅在快捷键变更时重建全局热键（不再每次输入字符都重新注册 Carbon 热键），后端配置与引导页改用防抖本地草稿 + 分栏圆角输入框 + API Key 明暗切换按钮，输入流畅不重影。
- **修复设置页文字折行与对齐**：优化「划词自定义 Prompt 动作」与「站点规则」表单排版，图标下拉改为可读中文名称。
- **新增覆盖升级权限一键恢复**：针对临时签名包覆盖安装新版后 macOS 系统设置开关仍显示“未授权”的问题，在「设置 → 权限与关于」及首次指引中新增「一键重置旧版权限记录」（通过 `tccutil reset` 清理旧版签名关联后重新授权生效）。

### `v2.0.3`
- **新增悬浮剪贴板历史工作台（`⇧⌘V`）**：支持顶部数字编号分组与新建自定义分组、关键词搜索、按文本/链接/图片筛选、来源应用图标与图片缩略图预览、直接粘贴回原应用、右键翻译/OCR 提字/发往 AI 助手与 150 条本地持久化。
- **全功能全局快捷键自定义**：支持在「设置 → 快捷键」点击更换全部 8 项全局功能快捷键，录制期间自动暂停热键防冲突，菜单栏与使用指引同步展示最新按键。
- **纯 LLM 翻译路由**：移除本地 Apple 离线回退与本地模式，所有翻译统一交由配置的大语言模型处理。
- **简版工作台点击外部自动隐藏**：展开桌面胶囊后点击/右键其他应用或桌面，或按 `Esc` 即可自动收起。

### `v2.0.2`
- **全新交互式截图工作台**：新增定屏框选、`W × H` 尺寸气泡、8 控点拉伸、矩形/椭圆/直线/箭头/画笔/行内文字/荧光笔标注、马赛克与高斯模糊、自动递增序号、桌面贴图（滚轮缩放/透明度/右键操作）、目标语言下拉翻译、二维码扫描、发送 AI 助手、撤销/重做与保存 PNG。
- **首次网页翻译引导优化**：明确区分浏览器 JS 开关与自动化权限，不再静默抓取浏览器工具栏文本；截图结果与胶囊窗口自动去重；重新打开工作台保留上次页面位置。

---

## 🚀 快速开始

### 环境要求

- **操作系统**：macOS 15.0 (Sequoia) 或更高版本（支持 Apple Silicon 与 Intel Mac）
- **编译工具**：Xcode 或 Apple Command Line Tools（Swift 6.0+ 工具链，工程使用 Swift 5 语言模式；Xcode 16+ / SwiftPM，仅源码编译时需要）

### 直接下载安装包（推荐）

1. 前往 [GitHub Releases](https://github.com/hooper-lee/LingoOS/releases/latest) 下载最新的通用安装包 `LingoOS-2.0.5-macOS-universal-*.zip`（同时兼容 Apple Silicon 与 Intel Mac）。
2. 解压后将 `LingoOS.app` 拖入「应用程序（`/Applications`）」文件夹。
3. 开源分发包使用临时签名、未经 Apple 公证：首次启动请右键 `LingoOS.app` → 选择「打开」并确认；或在终端执行 `xattr -cr /Applications/LingoOS.app` 后直接双击启动。首次启动会自动进入 **4 步交互式使用指引**，覆盖核心能力、系统权限一键检测授权、LLM 翻译模型配置以及快捷键速查；也可从首页「使用指引」、菜单栏或顶部菜单随时重开。
4. **覆盖升级提示**：如果之前装过旧版并已开启权限，覆盖升级后系统设置开关虽开着但 App 仍提示未授权时，请在「设置 → 权限与关于」点击**「一键重置旧版权限记录」**清理旧条目后重新勾选，再点**「重启 App 使权限生效」**即可。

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

> 说明：`--regression` 不依赖 XCTest（仅需 Command Line Tools），离线使用内存 fixture 与 WebKit 校验语言识别、缓存隔离、LLM-only 路由、剪贴板历史存储与热键编码、截图渲染与二维码扫描、Office 副本与 DOM 还原等核心行为。

---

## 🔐 系统权限说明

LingoOS 仅在实际使用对应功能时按需请求 macOS 权限：

| 权限 | 用途 | 系统设置位置 |
|---|---|---|
| **辅助功能** | 读取外应用选区文字、连按 3 空格监控、剪贴板自动粘贴与确认写回 | 系统设置 → 隐私与安全性 → 辅助功能 |
| **屏幕与系统音频录制** | 交互式截图工作台、WPS/Office 可见页识别、系统音频字幕 | 系统设置 → 隐私与安全性 → 屏幕录制与系统音频录音 |
| **自动化** | 控制 Chrome / Safari / Edge / Arc 注入原位译文 | 首次触发网页翻译时点击「好」（浏览器需开启「允许 Apple 事件中的 JavaScript」） |
| **麦克风与语音识别** | 麦克风实时双语字幕 | 系统设置 → 隐私与安全性 → 麦克风 / 语音识别 |

---

## 🛡️ 翻译引擎与隐私

- **纯 LLM 引擎**：支持任意 OpenAI 兼容接口（OpenAI / DeepSeek / Qwen / Kimi 或本机 `localhost` 的 Ollama / LM Studio 等，本机地址允许免 Key），不使用系统离线翻译兜底，所有能力实测可检测文本生成、视觉理解、结构化输出与关闭推理。
- **翻译缓存与剪贴板历史**：翻译缓存保存在 `~/Library/Application Support/LingoOS/lingo-cache-v2.json`（按接口、模型、风格与术语表隔离键空间，可在设置随时清空）；剪贴板历史保存在 `~/Library/Application Support/LingoOS/ClipboardHistory/`（自动跳过密码管理器及临时/隐匿剪贴板标记）。

---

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
