import SwiftUI

struct WebsitesPane: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var state: AppState
    @ObservedObject private var target = TargetMonitor.shared
    @State private var rules = SiteRuleStore.rules
    @State private var domain = ""
    @State private var message = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                WorkspaceHeading(
                    eyebrow: "NATIVE WEB TRANSLATION",
                    title: "网页翻译",
                    subtitle: "切到浏览器后，通过胶囊或快捷键即可在原网页显示译文，无需输入网址。"
                )

                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label("当前网页", systemImage: "globe").font(.headline)
                        Spacer()
                        Button("还原原文", action: LingoActions.restoreWeb)
                            .buttonStyle(.bordered)
                        Button("总结当前网页", action: LingoActions.contextualSummary)
                            .buttonStyle(.bordered)
                        Button("翻译当前网页") { LingoActions.web() }
                            .buttonStyle(.borderedProminent)
                    }
                    Text(target.kind == .web ? target.contextTitle : "先切到浏览器，再点击翻译或使用快捷键 \(settings.hotkeyInject.displayString)。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)

                    HStack(spacing: 16) {
                        Picker("显示方式", selection: $settings.injectStyle) {
                            Text("译文").tag(InjectStyle.replace)
                            Text("双语").tag(InjectStyle.inline)
                            Text("悬停").tag(InjectStyle.hover)
                            Text("模糊").tag(InjectStyle.blur)
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 320)

                        Spacer()

                        Picker("阅读语言", selection: $settings.targetLanguageCode) {
                            ForEach(TargetLanguage.catalog) { Text($0.name).tag($0.code) }
                        }
                        .frame(width: 210)
                    }

                    Text("支持 Safari、Chrome、Edge、Arc 等浏览器。首次使用需允许自动化及浏览器的 Apple 事件 JavaScript。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lingoCard()

                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("自动翻译规则（可选）").font(.headline)
                        Spacer()
                        Text("\(rules.count) 个网站")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("以下域名仅用于自动翻译规则匹配；子域名优先匹配更具体的规则。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField("添加自动规则的域名，例如 github.com", text: $domain)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { add() }
                        Button("添加网站") { add() }
                            .buttonStyle(.bordered)
                            .disabled(domain.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if !message.isEmpty {
                        Text(message).font(.caption).foregroundStyle(.orange)
                    }
                    if rules.isEmpty {
                        Text("添加一次，之后访问该网站时自动翻译。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 10)
                    }
                    ForEach($rules) { $rule in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Toggle(rule.domain, isOn: $rule.auto).toggleStyle(.switch)
                                Spacer()
                                Picker("模式", selection: $rule.mode) {
                                    Text("译文").tag(InjectStyle.replace)
                                    Text("双语").tag(InjectStyle.inline)
                                    Text("悬停").tag(InjectStyle.hover)
                                    Text("模糊学习").tag(InjectStyle.blur)
                                    if rule.mode == .blockquote { Text("段落双语").tag(InjectStyle.blockquote) }
                                }
                                .labelsHidden()
                                .frame(width: 130)
                                Button {
                                    rules.removeAll { $0.id == rule.id }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(MacIconButtonStyle())
                            }
                            TextField("网站术语，例如 ASN = 预先发货通知", text: $rule.glossary)
                                .textFieldStyle(.roundedBorder)
                            Divider()
                        }
                    }
                }
                .lingoCard()

                Label("动态新增文字会自动增量翻译；在网页控制条点击「暂停新增」可停止处理新内容。", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .onChange(of: rules) { _, value in
            SiteRuleStore.rules = value
            WebSessionWatcher.shared.startMonitoring()
        }
    }

    private func add() {
        let raw = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let url = URL(string: raw.contains("://") ? raw : "https://" + raw),
              let host = url.host, host.contains("."), !host.contains(" "), url.user == nil else {
            message = "请输入有效域名或网页地址。"
            return
        }
        guard !rules.contains(where: { $0.domain == host }) else {
            message = "这个网站已经添加。"
            return
        }
        rules.append(SiteRule(domain: host, mode: settings.injectStyle))
        domain = ""
        message = ""
    }
}
