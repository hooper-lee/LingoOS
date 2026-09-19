import Foundation
import AppKit

/// Diagnostics for the pieces that depend on system permissions, downloaded language packs
/// and third-party credentials — the things that silently fail in production.
///
/// Reachable from Settings → 权限与关于 → 「运行自检」, or from a terminal:
///
///     dist/LingoOS.app/Contents/MacOS/LingoOS --selftest
enum SelfTest {

    struct Line: Identifiable {
        let id = UUID()
        let name: String
        let ok: Bool
        let detail: String
    }

    // MARK: - Runner

    static func runAll() async -> [Line] {
        var lines: [Line] = []
        lines.append(languageDetectionCheck())
        lines.append(chunkerCheck())
        lines.append(numberedParserCheck())
        lines.append(frontAppCheck())
        // CAVEAT: when this binary is launched from a terminal, TCC attributes the check to the
        // *responsible* process (the terminal), so these two lines can show the terminal's grants
        // instead of PageTranslator's. The in-app 设置 → 权限与关于 pane is the source of truth.
        let fromShell = ProcessInfo.processInfo.environment["__PT_LAUNCHED_BY_APP"] == nil
        let caveat = fromShell ? "（从终端运行，反映的是终端的授权；以 App 内设置页为准）" : ""
        lines.append(Line(name: "辅助功能权限",
                          ok: Permissions.accessibilityGranted,
                          detail: (Permissions.accessibilityGranted ? "已授权" : "未授权（AX 抓取不可用）") + caveat))
        lines.append(Line(name: "屏幕录制权限",
                          ok: Permissions.screenRecordingGranted,
                          detail: (Permissions.screenRecordingGranted ? "已授权" : "未授权（OCR 不可用）") + caveat))
        lines.append(await appleTranslationCheck())
        return lines
    }

    // MARK: - Pure-logic checks

    static func languageDetectionCheck() -> Line {
        let cases: [(String, String)] = [
            ("The quick brown fox jumps over the lazy dog.", "en"),
            ("这是一段用于测试语言识别的简体中文文本。", "zh-Hans"),
            ("これは言語認識をテストするための日本語の文章です。", "ja"),
        ]
        var bad: [String] = []
        for (text, expected) in cases {
            let got = LanguageDetector.detect(from: [text])?.code ?? "nil"
            if got != expected { bad.append("\(expected)→\(got)") }
        }
        return Line(name: "语言识别", ok: bad.isEmpty,
                    detail: bad.isEmpty ? "中/英/日 均正确" : "误判: " + bad.joined(separator: ", "))
    }

    static func chunkerCheck() -> Line {
        let limits = Chunker.Limits(maxLines: 3, maxChars: 40, maxLineChars: 20)
        let input = ["short one", "another short line here", "x", String(repeating: "长", count: 60)]
        let (lines, mapping) = Chunker.splitOversized(input, limits: limits)
        let chunks = Chunker.chunks(lines, limits: limits)
        let flat = chunks.flatMap(\.texts)
        guard flat == lines else {
            return Line(name: "分块器", ok: false, detail: "分块后内容丢失")
        }
        let rejoined = Chunker.rejoin(translated: lines.map { "[" + $0 + "]" }, mapping: mapping)
        guard rejoined.count == input.count else {
            return Line(name: "分块器", ok: false, detail: "重组后条数不匹配 \(rejoined.count)/\(input.count)")
        }
        return Line(name: "分块器", ok: true,
                    detail: "\(input.count) 段 → \(lines.count) 行 → \(chunks.count) 次请求，重组正确")
    }

    static func numberedParserCheck() -> Line {
        let cases: [(String, [String])] = [
            ("1. Hello\n2. World", ["Hello", "World"]),
            ("```text\n1) Bonjour\n2) Monde\n```", ["Bonjour", "Monde"]),
            ("1、你好\n2、世界", ["你好", "世界"]),
            ("1. First line\n   continued here\n2. Second", ["First line continued here", "Second"]),
        ]
        for (raw, expected) in cases {
            let got = try? OpenAICompatibleProvider.parseNumbered(raw, expected: expected.count)
            if got != expected {
                return Line(name: "LLM 编号解析", ok: false,
                            detail: "输入「\(raw.prefix(30))」解析为 \(String(describing: got))")
            }
        }
        return Line(name: "LLM 编号解析", ok: true, detail: "4 种常见回复格式均正确")
    }

    // MARK: - System checks

    static func frontAppCheck() -> Line {
        guard let front = CaptureRouter.frontApp() else {
            return Line(name: "前台应用识别", ok: false, detail: "取不到前台应用")
        }
        let browser = front.browser.map { "，可用浏览器脚本（\($0.displayName)）" } ?? "，将走辅助功能/OCR"
        return Line(name: "前台应用识别", ok: true,
                    detail: "\(front.name) (\(front.bundleID))\(browser)")
    }

    static func appleTranslationCheck() async -> Line {
        let name = "Apple 离线翻译"
        guard #available(macOS 26.0, *) else {
            return Line(name: name, ok: false,
                        detail: "当前系统低于 macOS 26，将使用 SwiftUI translationTask 通道（首次会提示下载语言包）")
        }
        guard let en = TargetLanguage.find("en"), let zh = TargetLanguage.find("zh-Hans") else {
            return Line(name: name, ok: false, detail: "语言表缺失")
        }
        let availability = await AppleTranslateProvider.availability(
            source: en.localeLanguage, target: zh.localeLanguage)

        guard availability.hasPrefix("已下载") else {
            return Line(name: name, ok: false,
                        detail: """
                        英语 → 简体中文：\(availability)。
                        App 内首次翻译时系统会自动提示下载；也可到「系统设置 → 通用 → 语言与地区 → 翻译语言」手动下载。
                        """)
        }

        do {
            let result: String = try await withTimeout(25) {
                try await AppleTranslateProvider().translate(
                    ["Hello, this is a smoke test."],
                    source: en, target: zh,
                    config: ProviderConfig(deepLKey: "", deepLUsesFreeTier: true,
                                           openAIBaseURL: "", openAIKey: "", openAIModel: "",
                                           glossary: "", llmStyle: .faithful)
                ).first ?? ""
            }
            return Line(name: name, ok: !result.isEmpty,
                        detail: result.isEmpty ? "返回空结果" : "en→zh: \(result)")
        } catch {
            return Line(name: name, ok: false, detail: error.localizedDescription)
        }
    }

    /// Prints the injected JavaScript so it can be syntax-checked outside a browser:
    ///
    ///     LingoOS --dump-js > /tmp/all.js && jsc /tmp/all.js
    static func dumpJS() {
        // Placeholder token so the dumped script can be driven from an external test harness.
        let sample = "__PT_PAYLOAD_B64__"
        print("// ---- extract ----")
        print(JS.extract(maxBlocks: 400))
        print("// ---- collect ----")
        print(JS.collectForInjection(maxBlocks: 400))
        print("// ---- apply ----")
        print(JS.applyInjection(payloadB64: sample))
        print("// ---- restore ----")
        print(JS.restore)
    }

    /// Emits the generated AppleScript so it can be validated outside a browser:
    ///
    ///   * `osacompile` checks the syntax of each dialect wrapper
    ///   * the `roundtrip` section proves `ScriptEscape.appleScript` survives a real
    ///     AppleScript parse (`osascript -e … > out.js && diff out.js in.js`)
    ///
    /// Sections are delimited by `// ---- name ----` lines; drop those before compiling.
    static func dumpAppleScript() {
        let sample = ScriptEscape.base64Payload("{\"style\":\"inline\",\"translations\":[\"译文 A\",\"译文 B\"]}")
        let chromium = BrowserProfile.catalog.first { $0.dialect == .chromium }!
        let safari = BrowserProfile.catalog.first { $0.dialect == .safari }!

        for (name, profile, js) in [
            ("chromium-extract", chromium, JS.extract(maxBlocks: 400)),
            ("chromium-collect", chromium, JS.collectForInjection(maxBlocks: 400)),
            ("chromium-apply", chromium, JS.applyInjection(payloadB64: sample)),
            ("chromium-restore", chromium, JS.restore),
            ("safari-extract", safari, JS.extract(maxBlocks: 400)),
            ("safari-collect", safari, JS.collectForInjection(maxBlocks: 400)),
            ("safari-apply", safari, JS.applyInjection(payloadB64: sample)),
            ("safari-restore", safari, JS.restore),
        ] {
            print("// ---- \(name) ----")
            print(BrowserScriptCapture(profile: profile).scriptSource(forJavaScript: js))
        }

        // The CJK payload is the interesting case: quotes, newlines, backslashes and non-ASCII.
        print("// ---- roundtrip ----")
        let nasty = JS.applyInjection(payloadB64: sample) + "\n"
            + JS.extract(maxBlocks: 7) + "\n"
            + "quotes \" backslash \\ tab\there 中文 🎉 newline\nend"
        print("return \"" + ScriptEscape.appleScript(nasty) + "\"")
    }

    // MARK: - CLI entry point

    /// Runs the checks while keeping a run loop alive (Apple's translation daemon needs one),
    /// prints a report and exits.
    static func runCLI() {
        _ = NSApplication.shared

        var report: [Line] = []
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            report = await runAll()
            done.signal()
        }
        while done.wait(timeout: .now() + 0.1) == .timedOut {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.1))
        }

        let width = report.map(\.name.count).max() ?? 10
        print("\nLingoOS 自检报告")
        print(String(repeating: "─", count: 64))
        for line in report {
            let mark = line.ok ? "✅" : "❌"
            print("\(mark) \(line.name.padding(toLength: width + 2, withPad: " ", startingAt: 0)) \(line.detail)")
        }
        let failures = report.filter { !$0.ok }.count
        print(String(repeating: "─", count: 64))
        print(failures == 0 ? "全部通过" : "\(failures) 项未通过")

        // `--out <path>`: also write the report to a file. Used to probe the app's OWN TCC
        // identity when launched through LaunchServices (`open -n … --args --selftest --out …`),
        // where stdout is not observable. Terminal-launched runs inherit the terminal's grants,
        // so the LaunchServices route is the only honest measurement.
        if let idx = CommandLine.arguments.firstIndex(of: "--out"), idx + 1 < CommandLine.arguments.count {
            var text = ""
            for line in report { text += "\(line.ok ? "OK  " : "FAIL") \(line.name): \(line.detail)\n" }
            try? text.write(toFile: CommandLine.arguments[idx + 1], atomically: true, encoding: .utf8)
        }
        exit(failures == 0 ? 0 : 1)
    }
}
