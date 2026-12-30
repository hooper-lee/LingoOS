# 🌐 LingoOS — Your Mac, in Your Language

Read bilingual web pages, translate selections, and preview edits before writing them back to your Mac apps.

**[Download for Mac (Apple Silicon & Intel)](https://github.com/hooper-lee/LingoOS/releases/latest)** · [Model setup](#model-setup) · [Shortcuts](#default-shortcuts) · [Permissions](#permissions-and-troubleshooting) · [中文](README.md)

![macOS 15+](https://img.shields.io/badge/macOS-15%2B-000000?style=flat-square&logo=apple)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
[![Release](https://img.shields.io/github/v/release/hooper-lee/LingoOS?style=flat-square&color=blue)](https://github.com/hooper-lee/LingoOS/releases)
![License](https://img.shields.io/badge/License-MIT-2ea44f?style=flat-square)
![GitHub Stars](https://img.shields.io/github/stars/hooper-lee/LingoOS?style=flat-square&logo=github)

## Install and translate your first sentence

1. **Install.** On macOS 15+, extract the `macOS-universal` ZIP. Move `LingoOS.app` to Applications and open it.
2. **Connect.** In **引擎与语言**, enter the [base URL and model name](#model-setup). Add an API key if required.
3. **Translate.** After setup, go to **阅读与写作 → 阅读翻译**. Click **填入示例** (Load sample), then **翻译** (Translate).

By default, English appears on the left and Simplified Chinese on the right. This example needs no Accessibility or Screen Recording access.

To read a bilingual page, [enable browser access](#permissions-and-troubleshooting), open an article, press **⌥⌘B**, and choose **双语** (Bilingual) in the page toolbar.

![An article in bilingual mode with its original English, Chinese translation and the LingoOS toolbar](docs/web-bilingual-preview.png)

## Model setup

Use one of these configurations during setup or in **设置 → 翻译后端** (Settings → Translation Backend). For local models, start the server and make sure the model is available.

- **[Ollama](https://docs.ollama.com/api/openai-compatibility)** uses `http://localhost:11434/v1`. Copy a model name from `ollama list`.
- **[LM Studio](https://lmstudio.ai/docs/developer/openai-compat)** can use `http://localhost:1234/v1`. Match the port and model ID shown by your server.
- **Hosted models** require your provider's OpenAI-compatible base URL, model name, and API key. For OpenAI, use `https://api.openai.com/v1`.

If your local server runs on `localhost` or `127.0.0.1` without authentication, leave the API key blank. LingoOS appends `/chat/completions` to the base URL, so leave that part out.

Click **测试连接与模型能力** (Test connection and model capabilities) and check **文本生成** (Text generation). Text translation works without vision support. If the English sample comes back unchanged, check that the target language is different from English.

## What you can do

- **Read a web page.** In Safari, Chrome, Edge or Arc, switch between the original, hover translations, bilingual text, blur-to-learn and full translation. Change the target language, open a page summary or enable automatic translation for a site.
- **Translate a selection.** Select a sentence in Notes and click **翻译** (Translate). Press **⌥T** if the toolbar doesn't appear. Select an English word for pronunciation, definitions, and examples. You can also add custom AI actions to the toolbar. In editable text, choose **替换** (Replace) to [review the translation](docs/selection-writeback-preview.png) before confirming.
- **Edit in WPS Writer.** Hover to read the visible page. When LingoOS can verify the selection boundaries, you can replace the selection or insert a translation after it. The original and translation are each limited to 2,000 characters for this operation. In spreadsheets and presentations, you can preview and copy the translation.
- **Translate a file.** Drop a file into **文件翻译** (File Translation) to save a translated DOCX, XLSX, or PPTX, a bilingual PDF, or a TXT file with each translation below its source paragraph. The original file stays intact.
- **Work with screenshots and clipboard history.** Mark up, redact, pin, or translate a screenshot. You can also extract text or scan a QR code. Search, group, and pin copied text, links, and images, then paste an item back into the previous app.
- **Follow captions or ask the assistant.** Live Captions (preview) accepts microphone or system audio. Copy the bilingual transcript or summarize the session. The AI assistant supports follow-up questions about text and, with a vision-capable model, screenshots.
- **Start from the desktop.** Click the menu bar icon for quick actions or right-click it to open the workspace. You can also drop a document or image onto the floating capsule or desktop pet.

## Default shortcuts

| Action | Shortcut | Result |
|---|---|---|
| Translate a selection | ⌥T | Open the selection toolbar, then click Translate |
| Capture and annotate | ⌥S | Select a region and open the screenshot toolbar |
| Extract text from a region | ⌥⇧S | Copy the recognized text to the clipboard |
| Open clipboard history | ⇧⌘V | Search items and press Return to paste into the previous app |
| Preview an input translation | ⌥↩ | Review the translation, adjust tone or check a back-translation before writing back |
| Translate a web page | ⌥⌘B | Translate the page and show the in-page toolbar |
| Translate a whole window | ⌥⇧⌘O | Read and translate text in the frontmost window using OCR |
| Summarize a page | ⌥⌘S | Show a web page or document summary in a side panel |

Change these eight shortcuts or check for conflicts in **设置 → 快捷键** (Settings → Shortcuts). Press **⌘0** while LingoOS is active to return to the workspace.

Two gestures are on by default in **设置 → 通用** (Settings → General).

- **Press Space three times** at the end of a supported input field to replace its contents immediately. Use **⌥↩** to preview first, or **⌘Z** in the original app to undo a replacement.
- **Press ⌘C twice** to translate the text on the clipboard and open a result card.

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

**Can't open the app?** The GitHub build uses an ad hoc signature and hasn't been notarized by Apple. If macOS can't verify the developer, confirm that you trust the download before following [Apple's instructions](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac) in **System Settings → Privacy & Security**.

| Feature | What to enable |
|---|---|
| Selection, input translation and pasting back | Allow LingoOS under **System Settings → Privacy & Security → Accessibility** |
| In-page translation | Allow LingoOS to control the browser under Automation. Enable **Allow JavaScript from Apple Events** under **Develop** in Safari or **View → Developer** in Chrome and Edge. |
| Screenshots, visible document pages and system audio captions | Allow Screen & System Audio Recording. Captions also require Speech Recognition |
| Microphone captions | Allow Microphone and Speech Recognition, then select the language being spoken |

**Still seeing a permission prompt after upgrading?** Check that you are running LingoOS from Applications. If Accessibility already appears enabled, click **Fix Permissions** (一键修复权限) in the desktop capsule, re-enable the requested permissions in System Settings, then click **Relaunch App** (重启 App). You can also reset old permission records in **Settings → Permissions & About**.

## Models and local data

Translations, summaries, and AI conversations use the model you configure. A cloud provider receives the text or images you submit. For live captions, speech recognition runs on your Mac and the selected model translates the transcript. LingoOS saves your API key and model settings in local app preferences (`UserDefaults`).

The following data is stored under `~/Library/Application Support/LingoOS/`. You can clear each category separately.

- **Recent translations.** `history-v1.json` keeps up to 50 pairs of source and translated text snippets. Go to **Workspace → Recent translations** and click **清空** (Clear).
- **Translation cache.** `lingo-cache-v2.json` separates entries by endpoint, model, style, and glossary. Go to **Settings → General** and click **清除翻译缓存** (Clear translation cache).
- **Clipboard history.** `ClipboardHistory/` keeps up to 150 unpinned items. Press **⇧⌘V**, open the filter menu, and select **清空未置顶历史** (Clear unpinned history).

Clipboard monitoring starts when LingoOS launches. It skips items marked as transient, concealed, autogenerated, or from a recognized password manager. Sensitive text without those markers can still enter the history.

## Changes in v2.0.5

- Fixed the AI assistant window extending beyond the screen after sending a message, keeping the conversation and input visible on smaller Macs.
- The capsule now explains missing Accessibility permission for selection translation and provides controls to repair permissions and relaunch. [Full release history](https://github.com/hooper-lee/LingoOS/releases)

## Build from source

LingoOS uses SwiftUI and AppKit. To build it, use macOS 15 or later and a Swift 6.0+ toolchain from Xcode or the Command Line Tools. The package uses Swift 5 language mode.

```bash
git clone https://github.com/hooper-lee/LingoOS.git
cd LingoOS
./scripts/build.sh
```

Open `dist/LingoOS.app` to try the build. The script also creates a timestamped ZIP. For repeated local installs, you can run `./scripts/setup-signing.sh` first to create a stable signing identity in your login keychain and reduce repeated permission prompts.

| Task | Run from the repository root |
|---|---|
| Rebuild, replace LingoOS in Applications, and launch it | `./scripts/install.sh` |
| Package a universal ZIP for Apple Silicon and Intel | `mkdir -p tmp && ./scripts/package-share.sh` |
| Build and run offline regression tests | `swift build && .build/debug/LingoOS --regression` |
| Build and run system diagnostics | `swift build && .build/debug/LingoOS --selftest` |

Regression tests cover model routing, caching, clipboard history, shortcuts, screenshots, Office copies, and web page restoration. Diagnostics also check Apple offline language packs. Test your model in **Settings → Translation Backend**. Check app permissions in **设置 → 权限与关于** (Settings → Permissions & About), since command-line diagnostics can reflect Terminal's permissions.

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
