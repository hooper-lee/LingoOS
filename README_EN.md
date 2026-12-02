# 🌐 LingoOS — Your Mac, in Your Language

> Native macOS AI translation & cross-app reading assistant — no Electron or other third-party runtime, covering in-page browser translation, document reading & writeback, selection toolbar, inline input translation, screenshot OCR, drag-and-drop file translation, and live bilingual captions

![macOS](https://img.shields.io/badge/macOS-15%2B-000000?style=flat-square&logo=apple)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
[![Release](https://img.shields.io/github/v/release/hooper-lee/LingoOS?style=flat-square&color=blue)](https://github.com/hooper-lee/LingoOS/releases)
![License](https://img.shields.io/badge/License-MIT-2ea44f?style=flat-square)
[![GitHub Stars](https://img.shields.io/github/stars/hooper-lee/LingoOS?style=flat-square&logo=github)](https://github.com/hooper-lee/LingoOS/stargazers)

🌐 **English** | 🇨🇳 [中文](README.md)

---

## ✨ Key Features

- **Screen-Edge Docked Pill & Desktop Pet**: Switch between two floating styles on your desktop — an organic **edge-docked vertical pill** with magnetic left/right screen-edge snapping (one-click contextual translate & `+` quick-panel toggle), or an interactive **alien desktop pet**. **Drag any supported document or image directly onto the floating capsule to translate it immediately.**
- **Extension-Free In-Page Browser Translation**: Drives Safari, Chrome, Edge, and Arc directly via Apple Events without installing a browser extension. Switch seamlessly between *Original*, *Hover*, *Bilingual*, *Blur Learning*, and *Full-Page Translation*, with side-panel page summaries, per-site auto rules, `MutationObserver` dynamic updates, and full preservation of event listeners and form values.
- **High-Frequency Power Triggers**:
  - **Triple-Space Inline Translate**: Press Space 3 times in any external input box to replace text in-place with the target language (undoable via `⌘Z` in the host app);
  - **Double `⌘C` Lookup**: Double-tap `⌘C` anywhere to pop open a translation card (or rich dictionary view for single words);
  - **Drag-to-Pin Overlays**: Drag any floating toolbar or result card to automatically pin it on screen;
  - **Writing Mode & Back-Translation Check**: `⌥Enter` input translation with selectable tones and automatic back-translation verification.
- **Deep Reading & Productivity Tools**:
  - **Automatic Dictionary Mode**: Displays US/UK phonetics, parts of speech, collocations, bilingual examples, and synonyms for single-word lookups;
  - **Multi-Engine Parallel Comparison**: Compare Apple Translate, DeepL, and LLM outputs side by side;
  - **Custom Selection Prompts**: Define custom AI actions directly on the selection toolbar.
- **WPS / Office Reading & Verified Writeback**: Captures the currently visible page via ScreenCaptureKit + Vision OCR for hover bubbles, read-only page overlays, and page summaries. Selecting text transitions the same panel into verified editing with post-write confirmation (spreadsheets and presentations stay safely read-only). Also exports structure-preserving DOCX/XLSX/PPTX copies and bilingual PDFs.
- **Screenshot OCR (Smart Unwrap & Extract-Only)**: Select any screen region (`⇧⌥⌘O`) for offline Vision OCR with smart paragraph unwrapping; press `Tab` to toggle between translation and plain text extraction.
- **Live Bilingual Captions (Preview)**: Supports both microphone and system audio capture, sentence-stabilized translation, a floating caption bar, and session summaries.
- **Privacy First**: Dedicated **Local-Only Mode** restricts translation strictly to on-device Apple Translation; local `localhost` LLMs are supported without an API key; translation cache stores only hashed keys and outputs without plaintext sources.

---

## ⌨️ Workflows & Shortcuts

| Workflow | Trigger / Entry | Behavior |
|---|---|---|
| **Selection Reading & AI** | Auto selection toolbar / `⌥T` (compat) | Shows Translate, Explain, Summarize, Dictionary, or custom AI prompts near the selection |
| **Double-Copy Lookup** | Press `⌘C` twice anywhere | Pops up a translation card (switches to dictionary view for single words) |
| **Inline Input Translation** | Triple-Space / `⌥Enter` | Replaces text in-place (`⌘Z` undoable) with tone options & back-translation |
| **In-Page Web Translation** | Floating capsule / `⌥⌘B` | Switches across 5 display modes directly inside Chrome / Safari / Edge / Arc |
| **Screenshot OCR / Extract** | `⇧⌥⌘O` (`Tab` toggles mode, `Esc` cancels) | Local Vision OCR with inline overlay or plain text auto-copy |
| **Drag-and-Drop Files** | Drop file onto pill or desktop pet | Translates DOCX, XLSX, PPTX, PDF, TXT/MD/RTF, or OCRs dropped images |
| **WPS / Office Reading** | Floating capsule ("Translate Document") | Reads visible page via ScreenCaptureKit + Vision; hover, summarize, or write back |
| **Main Workspace** | Menu bar / `⌘0` / expand panel | Engine settings, site rules, history, live captions, and self-diagnostics |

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

## 🚀 Getting Started

### Requirements

- **OS**: macOS 15.0 (Sequoia) or later (Apple Silicon & Intel supported)
- **Toolchain**: Xcode or Apple Command Line Tools (Swift 6.0+ toolchain, project uses Swift 5 language mode; Xcode 16+ / SwiftPM, required only when building from source)

### Download Release (Recommended)

1. Download the latest universal package `LingoOS-2.0.1-macOS-universal-*.zip` from [GitHub Releases](https://github.com/hooper-lee/LingoOS/releases/latest) (supports both Apple Silicon and Intel Macs).
2. Unzip and drag `LingoOS.app` into your `/Applications` folder.
3. Since community builds are ad-hoc signed without Apple notarization, on first launch **Control-click → Open** `LingoOS.app`, or run `xattr -cr /Applications/LingoOS.app` in Terminal before opening normally. First launch automatically opens a **4-step interactive onboarding guide** covering core capabilities, one-click system permission checks, translation engine and target-language setup, and a quick reference for frequent shortcuts; you can reopen it anytime from Home, the menu bar, or the app menu.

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

> Note: `--regression` runs without XCTest (works with Command Line Tools alone) using offline fixtures and WebKit to verify language detection, cache isolation, privacy guards, Office copy rewriting, DOM restoration, edge-docked capsule hit-testing/snapping, and file drop support.

---

## 🔐 macOS Permissions

LingoOS requests permissions on demand only when you use the corresponding feature:

| Permission | Purpose | Where to Enable |
|---|---|---|
| **Accessibility** | Read selected text in external apps, triple-space monitor, verified writeback | System Settings → Privacy & Security → Accessibility |
| **Screen & System Audio Recording** | Screenshot OCR, WPS/Office visible-page reading, system audio captions | System Settings → Privacy & Security → Screen & System Audio Recording |
| **Automation** | Control Chrome / Safari / Edge / Arc DOM via Apple Events | Approve prompt on first run (enable *Allow JavaScript from Apple Events* in browser) |
| **Microphone & Speech Recognition** | Microphone live bilingual captions | System Settings → Privacy & Security → Microphone / Speech Recognition |

---

## 🛡️ Translation Engines & Privacy

- **Supported Engines**: Apple Translation (offline language packs), DeepL API (Free / Pro), and any OpenAI-compatible endpoint (including local `localhost` servers such as Ollama / LM Studio without requiring an API key).
- **Local-Only Mode**: Restricts all translation strictly to on-device Apple Translation and blocks all cloud fallbacks and LLM calls.
- **Translation Cache**: Stored at `~/Library/Application Support/LingoOS/lingo-cache-v2.json`, partitioned by language pair, provider, model, style, and glossary hash without storing plaintext source segments. Clearable anytime in Settings.

---

## 📂 Project Structure

```text
LingoOS/
├── Package.swift                 # SwiftPM manifest (macOS 15+, Swift 5 language mode)
├── Resources/                    # Info.plist, entitlements, app icon & desktop pet artwork
├── Sources/PageTranslator/
│   ├── App/                      # Lifecycle, settings, history, custom actions, regression tests
│   ├── Capture/                  # AX, Apple Events, ScreenCaptureKit, Vision OCR, Office & PDF exporters
│   ├── Hotkey/                   # Carbon global hotkeys
│   ├── Translate/                # Apple / DeepL / OpenAI routing, chunking, dictionary lookup & cache
│   ├── UI/                       # Main workspace, edge-docked pill/pet, web/Office bars & live captions
│   └── Util/                     # Browser JS switch helper & relaunch utility
├── docs/                         # UI preview screenshots and interaction design notes
└── scripts/                      # Build, local cert signing, install, and universal packaging scripts
```

---

## 📄 License

This project is open-sourced under the [MIT License](LICENSE).
