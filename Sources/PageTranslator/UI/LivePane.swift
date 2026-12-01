import SwiftUI
import AppKit

struct LivePane: View {
    @ObservedObject var captions = LiveCaptionsController.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                WorkspaceHeading(
                    eyebrow: "LIVE CAPTIONS · PREVIEW",
                    title: "实时字幕",
                    subtitle: "本地语音识别与双语字幕，支持麦克风及系统声音采集。"
                )

                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        if captions.isStarting { ProgressView().controlSize(.small) }
                        Label(captions.statusTitle, systemImage: captions.issue == nil ? "waveform" : "exclamationmark.circle")
                            .font(.headline)
                        Spacer()
                        Button(captions.actionTitle) { captions.toggle() }
                            .buttonStyle(.borderedProminent)
                    }

                    HStack(spacing: 16) {
                        Picker("音频来源", selection: $captions.audioSource) {
                            ForEach(LiveCaptionsController.AudioSource.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .frame(width: 220)
                        .disabled(captions.isRunning || captions.isStarting)

                        Picker("语音语言", selection: $captions.sourceLocale) {
                            Text("英语").tag("en-US")
                            Text("普通话").tag("zh-CN")
                            Text("日语").tag("ja-JP")
                            Text("韩语").tag("ko-KR")
                            Text("法语").tag("fr-FR")
                        }
                        .disabled(captions.isRunning || captions.isStarting)

                        Picker("字幕语言", selection: $captions.targetLanguageCode) {
                            ForEach(TargetLanguage.catalog) { Text($0.name).tag($0.code) }
                        }
                    }

                    HStack(spacing: 16) {
                        HStack(spacing: 8) {
                            Text("悬浮字号")
                                .font(.callout)
                            Picker("悬浮字号", selection: $captions.captionFontSize) {
                                ForEach(LiveCaptionsController.CaptionFontSize.allCases) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 132)
                        }

                        Toggle("允许拖动字幕条位置", isOn: $captions.captionDraggable)
                        Button("重置位置") { captions.resetWindowPosition() }
                            .buttonStyle(.borderless)
                            .font(.caption)

                        Spacer()
                    }

                    Toggle("停止字幕后自动总结", isOn: $captions.autoSummarizeOnStop)

                    Text("语音语言需与实际说话一致：讲中文请选择「普通话」，听英语请选择「英语」。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if captions.sameLanguage {
                        HStack(alignment: .top, spacing: 12) {
                            Label("语音与字幕同为\(captions.targetLanguage.name)，当前显示原文字幕。选择其他字幕语言即可翻译。", systemImage: "info.circle")
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            let suggested = captions.sourceLanguage.code == "en" ? "zh-Hans" : "en"
                            Button("翻译为\(TargetLanguage.find(suggested)!.name)") {
                                captions.targetLanguageCode = suggested
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(12)
                        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.20), lineWidth: 1)
                        )
                    }

                    if let issue = captions.issue {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(issue.message)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                            if let pane = issue.settingsPane {
                                Button { Permissions.openSettings(pane: pane) } label: {
                                    Label(issue.settingsLabel, systemImage: "gearshape")
                                }
                                .buttonStyle(.bordered)
                            }
                            if let details = issue.details {
                                DisclosureGroup("错误详情") {
                                    Text(details)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .font(.caption)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    Text("支持麦克风及系统声音（需授予屏幕与系统音频录制权限）。语音识别在本机进行；译文与总结按所选引擎处理。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lingoCard()

                if !captions.lines.isEmpty || captions.summaryState != .idle {
                    summaryCard
                }

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("字幕记录").font(.headline)
                        Spacer()
                        Button("清空记录") { captions.clearHistory() }
                            .buttonStyle(.bordered)
                            .disabled(captions.lines.isEmpty || captions.isRunning || captions.isStarting)
                        CopyActionButton(title: "复制字幕记录", style: .bordered, font: .body) {
                            captions.lines.map(\.recordText).joined(separator: "\n\n")
                        }
                        .disabled(captions.lines.isEmpty)
                    }
                    if captions.lines.isEmpty {
                        Text("开启后，识别到的语音与译文会出现在这里。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 24)
                    }
                    ForEach(captions.lines) { line in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(line.state == .sourceOnly ? "\(line.sourceLanguage.name) · 原文字幕" : "\(line.sourceLanguage.name) → \(line.targetLanguage.name)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if line.showsTranslation {
                                Text(line.source).font(.callout).foregroundStyle(.secondary)
                                Text(line.translation).font(.body)
                            } else {
                                Text(line.source).font(.body)
                            }
                            if line.state != .sourceOnly && !line.status.isEmpty {
                                HStack {
                                    Text(line.status).font(.caption).foregroundStyle(.secondary)
                                    if line.state == .failed || line.state == .paused {
                                        Button("重试翻译") { captions.retryTranslation(line.id) }
                                            .font(.caption)
                                            .buttonStyle(.borderless)
                                    }
                                }
                            }
                        }
                        .textSelection(.enabled)
                        Divider()
                    }
                }
                .lingoCard()
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label("字幕总结", systemImage: "sparkles")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                switch captions.summaryState {
                case .waitingForTranslations, .summarizing:
                    ProgressView().controlSize(.small)
                    Button("取消") { captions.cancelSummary() }
                        .buttonStyle(.bordered)
                case .ready:
                    CopyActionButton(title: "复制总结", style: .bordered, font: .callout) {
                        captions.summaryText
                    }
                    Button("在 AI 助手中继续追问") {
                        AIAssistantModel.shared.loadConversationContext(
                            subject: captions.summaryInputText,
                            assistantSummary: captions.summaryText
                        )
                        AppState.shared.mainPane = .ai
                    }
                    .buttonStyle(.borderedProminent)
                    Button("重新总结") {
                        captions.summarizeTranscript()
                    }
                    .buttonStyle(.bordered)
                    .disabled(captions.isRunning || captions.isStarting)
                case .idle, .failed:
                    Button("总结本次字幕") {
                        captions.summarizeTranscript()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(captions.lines.isEmpty || captions.isRunning || captions.isStarting)
                }
            }

            switch captions.summaryState {
            case .idle:
                Text("点击「总结本次字幕」，或开启上方开关在停止字幕后自动提炼要点。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .waitingForTranslations:
                Text("正在等待最后几句翻译完成，随后自动生成总结…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .summarizing:
                if captions.summaryText.isEmpty {
                    Text("正在总结本次字幕要点…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Text(captions.summaryText)
                        .font(.body)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .ready:
                Text(captions.summaryText)
                    .font(.body)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            case .failed:
                VStack(alignment: .leading, spacing: 10) {
                    Label(captions.summaryError ?? "总结失败", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                    HStack(spacing: 8) {
                        Button("重试") { captions.summarizeTranscript() }
                            .buttonStyle(.bordered)
                        Button("打开后端设置") {
                            AppState.shared.settingsTab = .backend
                            AppState.shared.mainPane = .settings
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
        .lingoCard()
    }
}
