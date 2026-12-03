# 🌐 LingoOS — Your Mac, in Your Language

> Native macOS AI translation & cross-app productivity workspace — zero Electron or third-party runtime, covering in-page browser translation, an interactive Screenshot Studio, floating Clipboard History, customizable global hotkeys, document reading & writeback, selection toolbar, inline input translation, drag-and-drop file translation, and live bilingual captions

![macOS](https://img.shields.io/badge/macOS-15%2B-000000?style=flat-square&logo=apple)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
[![Release](https://img.shields.io/github/v/release/hooper-lee/LingoOS?style=flat-square&color=blue)](https://github.com/hooper-lee/LingoOS/releases)
![License](https://img.shields.io/badge/License-MIT-2ea44f?style=flat-square)
[![GitHub Stars](https://img.shields.io/github/stars/hooper-lee/LingoOS?style=flat-square&logo=github)](https://github.com/hooper-lee/LingoOS/stargazers)

🌐 **English** | 🇨🇳 [中文](README.md)

---

## ✨ Key Features

- **Screen-Edge Docked Pill & Desktop Pet**: Switch between two floating forms on your desktop — an organic **edge-docked vertical pill** with magnetic left/right screen-edge snapping, or an interactive **alien desktop pet**. Clicking or right-clicking outside the expanded quick panel (or pressing `Esc`) automatically collapses it, **dragging any supported document or image onto the capsule translates it immediately**, and reopening the main window restores the exact pane and settings sub-tab you were working on.
- **Interactive Screenshot Studio**: Freezes displays via `ScreenCaptureKit` with a live `W × H` badge, **8-handle resizing**, and drag-to-move selection. Its floating toolbar includes **rectangle, ellipse, line, arrow, freehand pen, inline text, highlighter**, **mosaic & Gaussian blur**, **auto-incrementing step badges**, **Pin to Screen** (scroll zoom, opacity menu, right-click OCR/translate/AI), **Screenshot Translate** (with target-language switcher), **OCR Text Extraction**, **QR/Barcode Scanner**, **Send to AI Assistant**, **undo/redo (`⌘Z` / `⇧⌘Z`)**, **save PNG (`⌘S`)**, and **copy (`Enter` / `⌘C`)**.
- **Floating Clipboard History Manager**: Summon anytime with `⇧⌘V` (or from the menu bar / capsule). Features numbered category pills (`1 All`, `2 Clipboard`, `+` custom groups), instant keyword search, text/link/image filtering, source app icons and image thumbnails, click/`Return` direct pasteback, `⌘C` copy, `⌘T` translate, `⌘1-9` category switch, item pinning, right-click OCR/AI actions, and local persistence (up to 150 unpinned entries).
- **Extension-Free In-Page Browser Translation**: Drives Safari, Chrome, Edge, and Arc directly via Apple Events without installing a browser extension. Switch seamlessly between *Original*, *Hover*, *Bilingual*, *Blur Learning*, and *Full-Page Translation*, with side-panel page summaries, per-site auto rules, `MutationObserver` dynamic updates, and full preservation of event listeners and form values. Clear first-time setup guidance distinguishes Chrome's *Allow JavaScript from Apple Events* switch from macOS Automation permissions.
- **High-Frequency Power Triggers & Customizable Hotkeys**:
  - **Triple-Space Inline Translate**: Press Space 3 times in any external input box to replace text in-place (`⌘Z` undoable in the host app);
  - **Double `⌘C` Lookup**: Double-tap `⌘C` anywhere to pop open a translation card (or rich dictionary view for single words);
  - **Every Global Shortcut Customizable**: Customize all **8 global shortcuts** under **Settings → Shortcuts**, with live conflict checks, pause-during-recording, and dynamic sync across menus and onboarding.
- **LLM-Only Architecture**:
  - **Strict LLM Translation**: All translation, summarization, dictionary lookups, and AI chat run exclusively through your configured OpenAI-compatible LLM (cloud APIs or local `localhost` servers such as Ollama / LM Studio) — with **no local/Apple offline fallback**.
  - **Automatic Dictionary Mode & Custom Selection Prompts**: Rich US/UK phonetics, collocations, and bilingual examples for words, plus custom selection toolbar prompts.
- **WPS / Office Reading & Verified Writeback**: Captures the currently visible page via ScreenCaptureKit + Vision OCR for hover bubbles, read-only page overlays, and summaries; verified edit writeback for text documents plus layout-preserving DOCX/XLSX/PPTX and bilingual PDF exports.
- **Live Bilingual Captions (Preview)**: Supports microphone and system audio capture, sentence-stabilized translation, floating caption bar, and session summaries.

---

## ⌨️ Workflows & Default Shortcuts

> Every global shortcut below can be reassigned in **Settings → Shortcuts**; the menu bar and onboarding guide update dynamically.

| Workflow | Default Shortcut / Trigger | Behavior |
|---|---|---|
| **Selection Reading & AI** | Auto selection toolbar / `⌥T` | Shows Translate, Explain, Summarize, Dictionary, or custom AI prompts |
| **Interactive Screenshot Studio** | `⌥S` / Capsule *Screenshot* | Frozen selection, annotations, mosaic/blur, Pin, translate, OCR & QR scan |
| **Screenshot Extract Text** | `⌥⇧S` | Recognizes region text via OCR and copies it directly to the clipboard |
| **Clipboard History** | `⇧⌘V` / Capsule *Clipboard* | Search, categorize, paste back, translate, OCR, or send clipboard items to AI |
| **Inline Input Translation** | Triple-Space / `⌥↩` | Replaces text in-place (`⌘Z` undoable) with tone options & back-translation |
| **In-Page Web Translation** | Floating capsule / `⌥⌘B` | Switches across 5 display modes directly inside Chrome / Safari / Edge / Arc |
| **Window OCR Translation** | `⇧⌥⌘O` | Captures and translates the frontmost window via OCR |
| **Page Summary** | `⌥⌘S` | Distils the current page or document into a structured side card |
| **Double-Copy Lookup** | Press `⌘C` twice anywhere | Pops up a translation card (switches to dictionary view for single words) |
| **Drag-and-Drop Files** | Drop file onto pill or pet | Translates DOCX, XLSX, PPTX, PDF, TXT/MD/RTF, or OCRs dropped images |
| **Main Workspace** | Menu bar / `⌘0` | Restores your last active pane & settings tab |

---

## 📸 Previews

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/selection-writeback-preview.png" alt="Selection and writeback preview" width="100%"/>
      <br/><sub><b>Selection Card &amp; Editable Writeback Preview</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/office-unified-panel-preview.png" alt="Unified Office reading and selection panel" width="100%"/>
      <br/><sub><b>Unified Office Reading &amp; Selection Panel</b></sub>
    </td>
  </tr>
  <tr>
    <td align="center" colspan="2">
      <img src="docs/live-captions-sentence-preview.png" alt="Live bilingual captions" width="82%"/>
      <br/><sub><b>Live Bilingual Captions (Sentence Stabilization)</b></sub>
    </td>
  </tr>
</table>

---

## 📝 Changelog

### `v2.0.5`
- **Fix AI Assistant Window Overflow After Sending Messages**: Disabled `NSHostingController` dynamic window resizing (`sizingOptions = []`), clamped `MainWindowController` frames to `visibleFrame`, made the 7-button AI action bar horizontally scrollable, constrained message bubbles, and prevented `AIPane` from pushing the workspace or composer off-screen.
- **Stop Repeated Accessibility Prompts & Add Capsule Quick Repair**: Replaced silent repeated Accessibility popups on Selection Translate / Input Translate / Overlay with once-per-session prompting plus actionable capsule diagnostics (detecting App Translocation, non-`/Applications` launches, and stale ad-hoc TCC grants) with one-click **Fix Permissions** (`tccutil reset`) and **Relaunch App** buttons, plus automatic listener recovery upon activation.

### `v2.0.4`
- **Smooth LLM Config Input Without Ghosting**: Fixed `AppDelegate` re-registering all Carbon hotkeys on every keystroke, replaced grouped-form text fields with aligned `LabeledContent` rounded inputs + API key visibility toggle and debounced local drafts across Settings and Onboarding.
- **Settings Alignment & Readable Icon Names**: Aligned the custom selection prompt form rows and added readable Chinese labels for icon choices.
- **Upgrade Permission Recovery (`tccutil` Reset)**: Added a one-click **Reset Old Permission Records** action in Settings → Permissions & About and Onboarding for ad-hoc signed upgrades whose macOS TCC grant stays bound to an older build.

### `v2.0.3`
- **Floating Clipboard History (`⇧⌘V`)**: Numbered category pills & custom groups, keyword search, text/link/image filtering, app icons & image thumbnails, direct pasteback, right-click translate/OCR/AI actions, item pinning, and 150-item local persistence.
- **Customizable Hotkeys for All Features**: All 8 global shortcuts can now be recorded and changed under Settings → Shortcuts, synced automatically to the menu bar and onboarding guide.
- **LLM-Only Routing**: Removed Apple offline fallback and Local-Only mode; all translations run strictly through the configured LLM.
- **Capsule Auto-Dismiss**: Clicking or right-clicking outside the expanded capsule (or pressing `Esc`) automatically collapses it.

### `v2.0.2`
- **Interactive Screenshot Studio**: Frozen screen backdrop, `W × H` badge, 8-handle resize, annotations, mosaic/blur, auto-numbered badges, Pin to Screen, target-language switcher, QR scanner, AI assistant handoff, undo/redo, and PNG export.
- **First-Run Web Translation & Window Fixes**: Clear Chrome/Safari JS-switch guidance, automatic capsule collapse after screenshot OCR, and preserved workspace/settings pane on reopen.

---

## 🚀 Getting Started

### Requirements

- **OS**: macOS 15.0 (Sequoia) or later (Apple Silicon & Intel supported)
- **Toolchain**: Xcode or Apple Command Line Tools (Swift 6.0+ toolchain, Swift 5 language mode; Xcode 16+ / SwiftPM, required only when building from source)

### Download Release (Recommended)

1. Download the latest universal package `LingoOS-2.0.5-macOS-universal-*.zip` from [GitHub Releases](https://github.com/hooper-lee/LingoOS/releases/latest) (supports both Apple Silicon and Intel Macs).
2. Unzip and drag `LingoOS.app` into your `/Applications` folder.
3. Since community builds are ad-hoc signed without Apple notarization, on first launch **Control-click → Open** `LingoOS.app`, or run `xattr -cr /Applications/LingoOS.app` in Terminal before opening normally. First launch automatically opens a **4-step interactive onboarding guide** covering core capabilities, one-click system permission checks, LLM setup, and shortcuts.
4. **Upgrading from an older release**: Because community builds are ad-hoc signed, overwriting an older `LingoOS.app` can leave stale macOS TCC entries (System Settings still shows toggles ON while LingoOS reports ungranted). Open **Settings → Permissions & About**, click **Reset Old Permission Records** (`一键重置旧版权限记录`), re-enable the toggles, and click **Relaunch App** (`重启 App 使权限生效`).

### Build & Install Locally

```bash
# 1. Clone the repository
git clone https://github.com/hooper-lee/LingoOS.git
cd LingoOS

# 2. (Recommended) Create a stable local code-signing cert so TCC grants survive rebuilds
./scripts/setup-signing.sh

# 3. Build Release bundle, install to /Applications/LingoOS.app, and launch
./scripts/install.sh
```

Other build & verification commands:

```bash
./scripts/build.sh            # Build, sign, and output dist/LingoOS.app + stamped ZIP
./scripts/package-share.sh    # Build universal (arm64 + x86_64) distribution ZIP in dist/
swift build                   # Debug build
.build/debug/LingoOS --selftest
.build/debug/LingoOS --regression
```

> Note: `--regression` runs without XCTest (works with Command Line Tools alone) using offline fixtures and WebKit to verify language detection, cache isolation, LLM-only routing, clipboard history & hotkey persistence, Screenshot Studio rendering & QR scanning, Office rewriting, and DOM restoration.

---

## 🔐 macOS Permissions

LingoOS requests permissions on demand only when you use the corresponding feature:

| Permission | Purpose | Where to Enable |
|---|---|---|
| **Accessibility** | Read selected text in external apps, triple-space monitor, clipboard pasteback, verified writeback | System Settings → Privacy & Security → Accessibility |
| **Screen & System Audio Recording** | Screenshot Studio, WPS/Office visible-page reading, system audio captions | System Settings → Privacy & Security → Screen & System Audio Recording |
| **Automation** | Control Chrome / Safari / Edge / Arc DOM via Apple Events | Approve prompt on first run (enable *Allow JavaScript from Apple Events* in browser) |
| **Microphone & Speech Recognition** | Microphone live bilingual captions | System Settings → Privacy & Security → Microphone / Speech Recognition |

---

## 🛡️ Translation Engine & Privacy

- **LLM-Only Backend**: Works with any OpenAI-compatible API (OpenAI / DeepSeek / Qwen / Kimi or local `localhost` Ollama / LM Studio without requiring an API key), with built-in capability probing for text, vision, structured output, and thinking-disable flags.
- **Cache & Clipboard Storage**: Translation cache is stored at `~/Library/Application Support/LingoOS/lingo-cache-v2.json`; clipboard history is stored locally at `~/Library/Application Support/LingoOS/ClipboardHistory/` while automatically skipping transient and concealed/password-manager pasteboard types.

---

## 📂 Project Structure

```text
LingoOS/
├── Package.swift                 # SwiftPM manifest (macOS 15+, Swift 5 language mode)
├── Resources/                    # Info.plist, entitlements, app icon & desktop pet artwork
├── Sources/PageTranslator/
│   ├── App/                      # Lifecycle, settings, clipboard store, history, custom actions & regression tests
│   ├── Capture/                  # AX, Apple Events, ScreenCaptureKit, Vision OCR, Office & PDF exporters
│   ├── Hotkey/                   # Carbon global hotkey center & customizable HotkeySpec
│   ├── Translate/                # LLM-only routing, chunking, dictionary lookup & cache
│   ├── UI/                       # Workspace, edge-docked pill/pet, Screenshot Studio, Clipboard Manager & captions
│   └── Util/                     # Browser JS switch helper & relaunch utility
├── docs/                         # UI preview screenshots and interaction design notes
└── scripts/                      # Build, local cert signing, install, and universal packaging scripts
```

---

## 📄 License

This project is open-sourced under the [MIT License](LICENSE).
