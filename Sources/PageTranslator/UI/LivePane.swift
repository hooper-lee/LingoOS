import SwiftUI
import AppKit

struct LivePane: View {
    @ObservedObject var captions = LiveCaptionsController.shared
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                WorkspaceHeading(eyebrow: "LIVE CAPTIONS · PREVIEW", title: "让每一句话，都被理解。", subtitle: "麦克风语音识别与双语字幕，悬浮显示在当前工作界面。")
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        if captions.isStarting { ProgressView().controlSize(.small) }
                        Label(captions.statusTitle, systemImage: captions.issue == nil ? "waveform" : "exclamationmark.circle")
                            .font(.headline)
                        Spacer()
                        Button(captions.actionTitle) { captions.toggle() }
                            .buttonStyle(.borderedProminent)
                    }
                    Picker("语音语言", selection: $captions.sourceLocale) {
                        Text("英语").tag("en-US")
                        Text("普通话").tag("zh-CN")
                        Text("日语").tag("ja-JP")
                        Text("韩语").tag("ko-KR")
                        Text("法语").tag("fr-FR")
                    }.disabled(captions.isRunning || captions.isStarting)
                    Picker("字幕语言", selection: $captions.targetLanguageCode) {
                        ForEach(TargetLanguage.catalog) { Text($0.name).tag($0.code) }
                    }
                    Text("语音语言要与实际说话一致：讲中文请选择「普通话」，听英语请选择「英语」。")
                        .font(.caption).foregroundStyle(.secondary)
                    if captions.sameLanguage {
                        HStack(alignment: .top, spacing: 12) {
                            Label("语音与字幕同为\(captions.targetLanguage.name)，当前显示原文字幕。选择其他字幕语言即可翻译。", systemImage: "info.circle")
                                .font(.callout).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            let suggested = captions.sourceLanguage.code == "en" ? "zh-Hans" : "en"
                            Button("翻译为\(TargetLanguage.find(suggested)!.name)") { captions.targetLanguageCode = suggested }
                                .buttonStyle(.bordered)
                        }.padding(12).background(LingoTheme.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                    }
                    if let issue = captions.issue {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(issue.message)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                            if let pane = issue.settingsPane {
                                Button { Permissions.openSettings(pane: pane) } label: {
                                    Label(issue.settingsLabel, systemImage: "gearshape")
                                }.buttonStyle(.bordered)
                            }
                            if let details = issue.details {
                                DisclosureGroup("错误详情") {
                                    Text(details).font(.caption).foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }.font(.caption)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    }
                    Text("当前版本接收麦克风声音，暂未接入系统音频。语音识别在本机进行；译文按所选翻译引擎处理。")
                        .font(.caption).foregroundStyle(.secondary)
                }.lingoCard()
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("字幕记录").font(.headline)
                        Spacer()
                        Button("清空记录") { captions.clearHistory() }
                            .disabled(captions.lines.isEmpty || captions.isRunning || captions.isStarting)
                        Button("复制字幕记录") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(captions.lines.map(\.recordText).joined(separator: "\n\n"), forType: .string)
                        }.disabled(captions.lines.isEmpty)
                    }
                    if captions.lines.isEmpty { Text("开启后，识别到的语音与译文会出现在这里。").foregroundStyle(.secondary).padding(.vertical, 30) }
                    ForEach(captions.lines) { line in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(line.state == .sourceOnly ? "\(line.sourceLanguage.name) · 原文字幕" : "\(line.sourceLanguage.name) → \(line.targetLanguage.name)")
                                .font(.caption).foregroundStyle(.secondary)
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
                                        Button("重试翻译") { captions.retryTranslation(line.id) }.font(.caption)
                                    }
                                }
                            }
                        }.textSelection(.enabled)
                        Divider()
                    }
                }.lingoCard()
            }.padding(28)
        }
    }
}
