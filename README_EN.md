# 🌐 LingoOS — Your Mac, in Your Language

Translate a web page where you are reading it, check a sentence in another app, or write a translation back into a document. LingoOS is a native macOS app built with SwiftUI and AppKit.

![macOS](https://img.shields.io/badge/macOS-15%2B-000000?style=flat-square&logo=apple)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
[![Release](https://img.shields.io/github/v/release/hooper-lee/LingoOS?style=flat-square&color=blue)](https://github.com/hooper-lee/LingoOS/releases)
![License](https://img.shields.io/badge/License-MIT-2ea44f?style=flat-square)
[![GitHub Stars](https://img.shields.io/github/stars/hooper-lee/LingoOS?style=flat-square&logo=github)](https://github.com/hooper-lee/LingoOS/stargazers)

🌐 **English** | 🇨🇳 [中文](README.md)

> **🚀 Want zero-config cloud models, Apple-notarized updates, and advanced workflows? Try [LingoOS Pro](https://lingoos.app/?utm_source=github-community)**
>
> **LingoOS Pro** is an independent Apple-notarized app with seamless Sparkle updates (no Gatekeeper warnings or lost macOS permissions on upgrade). It adds **managed LingoOS Cloud models (7-day free trial, no card required) or a one-time BYOK Lifetime license**, **hold-to-speak voice shortcuts with custom single or combo keys**, **live cloud meeting interpreting (15 min per trial / 120 min per month on Pro)**, **a built-in Safari full-page & bilingual extension**, **Pages / Word / Google Docs write-back**, **side-by-side PDF reading**, **glossary & translation memory**, and **timestamped AI meeting minutes with bilingual SRT export**. Installs side by side with the Community Edition with separate settings.
> 👉 [Download Notarized DMG](https://lingoos.app/download?utm_source=github-community) · [Compare Plans](https://lingoos.app/pricing?utm_source=github-community)

![An article in bilingual mode with its original English, Chinese translation and the LingoOS toolbar](docs/web-bilingual-preview.png)

## Install and translate your first sentence

1. Download the ZIP with `macOS-universal` in its name from [GitHub Releases](https://github.com/hooper-lee/LingoOS/releases/latest). It runs on Apple Silicon and Intel Macs with macOS 15 or later. Unzip it and move `LingoOS.app` to Applications before opening it. Community builds are ad-hoc signed. If macOS blocks the first launch, confirm the app under **System Settings → Privacy & Security**.
2. In onboarding or **Settings → Translation Backend**, enter the base URL, model name and API key for an OpenAI-compatible service. Run the connection and model capability test. You can also use Ollama or LM Studio on your Mac and leave the key blank for a `localhost` endpoint.
3. Allow LingoOS under **System Settings → Privacy & Security → Accessibility**. Select a sentence in Notes and press **⌥T** to open the selection toolbar, then click **Translate**. To try the view above, open an article in Safari or Chrome, press **⌥⌘B**, then select bilingual mode in the page toolbar.

## What you can do

- **Read a web page.** In Safari, Chrome, Edge or Arc, switch between the original, hover translations, bilingual text, blur-to-learn and full translation. Change the target language, open a page summary or enable automatic translation for a site.
- **Read and edit a document.** Hover over text on the visible page in WPS Writer. Select a sentence to edit its translation in the same panel, then confirm a replacement or insertion. Spreadsheets and presentations support read-only viewing. For a separate deliverable, export a translated DOCX, XLSX or PPTX, or a bilingual PDF.
- **Write a message or look up a word.** Open the input translation panel to adjust tone and check a back-translation before writing back. Select an English word for pronunciation, definitions and examples, or add your own AI actions to the selection toolbar.
- **Work with screenshots and clipboard history.** Mark up, redact or pin a screen region, extract or translate text, or scan a QR code. Search clipboard history by text, link or image, organize items into groups, pin them and paste them back into the previous app.
- **Follow captions or ask the assistant.** Live Captions (preview) accepts microphone or system audio. Copy the bilingual transcript or summarize the session. The AI assistant supports follow-up questions about text and, with a vision-capable model, screenshots.
- **Start from the desktop.** Use the menu bar, edge-docked capsule or desktop pet to reach common actions. Drop a document or image onto the floating control to process it.

## Default shortcuts

| Action | Shortcut | Result |
|---|---|---|
| Translate a selection | ⌥T | Open the selection toolbar, then click Translate |
| Capture and annotate | ⌥S | Select a region and open the screenshot toolbar |
| Extract text from a region | ⌥⇧S | Copy the recognized text to the clipboard |
| Open clipboard history | ⇧⌘V | Search items and press Return to paste into the previous app |
| Preview an input translation | ⌥↩ | Review the translation, adjust tone or check a back-translation before writing back |
| Translate a web page | ⌥⌘B | Open the in-page translation toolbar |
| Translate a whole window | ⇧⌥⌘O | Read and translate text in the frontmost window using OCR |
| Summarize a page | ⌥⌘S | Show a web page or document summary in a side panel |

Reassign these eight global shortcuts in **Settings → Shortcuts**. Two gestures are also available. **Press Space three times** at the end of a supported text field to replace its contents directly. Use ⌘Z in the original app to undo. **Press ⌘C twice** for a quick lookup. When LingoOS is active, ⌘0 opens the workspace.

## Interface previews

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshot-studio-preview.png" alt="Select and annotate a region with ⌥S" width="100%"/><br/><sub>Select and annotate a region with ⌥S</sub></td>
    <td width="50%" valign="top"><img src="docs/clipboard-history-preview.png" alt="Find a clipboard item with ⇧⌘V and press Return to paste" width="100%"/><br/><sub>Find a clipboard item with ⇧⌘V and press Return to paste</sub></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/office-unified-panel-preview.png" alt="Edit and confirm a translation in WPS Writer" width="100%"/><br/><sub>Edit and confirm a translation in WPS Writer</sub></td>
    <td width="50%" valign="top"><img src="docs/live-captions-sentence-preview.png" alt="Bilingual captions from system audio (sample transcript)" width="100%"/><br/><sub>Bilingual captions from system audio (sample transcript)</sub></td>
  </tr>
</table>

## Permissions and troubleshooting

| Feature | What to enable |
|---|---|
| Selection, input translation and pasting back | Allow LingoOS under **System Settings → Privacy & Security → Accessibility** |
| In-page translation | Allow LingoOS to control the browser under Automation and enable **Allow JavaScript from Apple Events** in the browser's developer menu |
| Screenshots, visible document pages and system audio captions | Allow Screen & System Audio Recording. Captions also require Speech Recognition |
| Microphone captions | Allow Microphone and Speech Recognition, then select the language being spoken |

**Still seeing a permission prompt after upgrading?** Check that you are running LingoOS from Applications. If Accessibility already appears enabled, click **Fix Permissions** (一键修复权限) in the desktop capsule, re-enable the requested permissions in System Settings, then click **Relaunch App** (重启 App). You can also reset old permission records in **Settings → Permissions & About**.

## Models and local data

Translations, summaries and assistant conversations use your configured model. When you select a cloud endpoint, the text or images you submit are sent to that service. Choose a compatible model running on your Mac for local processing. Caption speech recognition runs on the device.

- The translation cache is stored at `~/Library/Application Support/LingoOS/lingo-cache-v2.json`. Entries are separated by endpoint, model, style and glossary. Clear the cache in Settings.
- Clipboard history is stored at `~/Library/Application Support/LingoOS/ClipboardHistory/` with up to 150 unpinned items. LingoOS filters entries carrying recognized transient, concealed, autogenerated or password-manager pasteboard types. Unmarked plain text can enter history.

## Changes in v2.0.5

- Fixed the AI assistant window extending beyond the screen after sending a message, keeping the conversation and input visible on smaller Macs.
- The capsule now explains missing Accessibility permission for selection translation and provides controls to repair permissions and relaunch. [Full release history](https://github.com/hooper-lee/LingoOS/releases)

## Build from source

Use Xcode or the Apple Command Line Tools with a Swift 6.0+ toolchain. The project builds in Swift 5 language mode.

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

The system self-test also checks Apple offline language packs. To verify your configured LLM, use the connection test in Settings.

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
