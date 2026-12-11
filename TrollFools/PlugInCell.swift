//
//  PlugInCell.swift
//  TrollFools
//
//  Created by 82Flex on 2024/10/30.
//

import QuickLook
import SwiftUI
import UIKit

private let gDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    return formatter
}()

/// The locale's medium date style (`2026年12月9日 22:22`) leaves no room for the
/// version on a compact row, so the summary uses a fixed short pattern.
private let gCompactDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy/M/d HH:mm"
    return formatter
}()

struct PlugInAnnotation: Codable {
    var alias = ""
    var note = ""
}

final class PlugInAnnotationStore: ObservableObject {
    static let shared = PlugInAnnotationStore()
    @Published private(set) var revision = 0

    private func key(appID: String, fileName: String) -> String {
        let identity = appID + "\n" + fileName
        return "PlugInAnnotation.v1." + Data(identity.utf8).base64EncodedString()
    }

    func read(appID: String, fileName: String) -> PlugInAnnotation {
        guard let data = UserDefaults.standard.data(forKey: key(appID: appID, fileName: fileName)),
              let value = try? JSONDecoder().decode(PlugInAnnotation.self, from: data)
        else { return PlugInAnnotation() }
        return value
    }

    func save(_ value: PlugInAnnotation, appID: String, fileName: String) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        let storageKey = key(appID: appID, fileName: fileName)
        UserDefaults.standard.set(data, forKey: storageKey)
        guard UserDefaults.standard.data(forKey: storageKey) == data else { return false }
        revision += 1
        return true
    }
}

struct PlugInCell: View {
    @EnvironmentObject var ejectList: EjectListModel
    @Environment(\.verticalSizeClass) var verticalSizeClass

    @Binding var quickLookExport: URL?
    @State var isEnabled: Bool = false
    @State private var isShowingDetails = false
    @ObservedObject private var annotationStore = PlugInAnnotationStore.shared
    @ObservedObject private var hostStore = PlugInHostMapStore.shared
    private var annotation: PlugInAnnotation {
        annotationStore.read(appID: ejectList.app.bid, fileName: plugIn.url.lastPathComponent)
    }
    private var displayName: String { annotation.alias.isEmpty ? plugIn.url.lastPathComponent : annotation.alias }

    /// 扫描结果回来之前先按「自动挑的框架」显示，回来后换成真实名字。
    private var resolvedHost: PlugInInjectionHost? {
        guard let status = injectionStatus else { return nil }
        if case .framework(let name) = status.host, name.isEmpty,
           let scanned = hostStore.host(forFile: plugIn.url.lastPathComponent, appID: ejectList.app.bid)
        {
            return .framework(scanned)
        }
        return status.host
    }
    @State private var versionLabel: String?
    @State private var injectionStatus: PlugInInjectionStatus?

    /// `v1.2.3 · 2026/12/9 22:22`, or just the date when the plug-in carries no version.
    private var summaryLine: String {
        let date = gCompactDateFormatter.string(from: plugIn.createdAt)
        guard let versionLabel, !versionLabel.isEmpty else { return date }
        return "v\(versionLabel) · \(date)"
    }

    let plugIn: InjectedPlugIn

    init(_ plugIn: InjectedPlugIn, quickLookExport: Binding<URL?>) {
        self.plugIn = plugIn
        _quickLookExport = quickLookExport
    }

    @available(iOS 15, *)
    var highlightedName: AttributedString {
        let name = displayName
        var attributedString = AttributedString(name)
        if let range = attributedString.range(of: ejectList.filter.searchKeyword, options: [.caseInsensitive, .diacriticInsensitive]) {
            attributedString[range].foregroundColor = .accentColor
        }
        return attributedString
    }

    var iconName: String { plugInIconName(plugIn.url) }

    var body: some View {
        HStack(spacing: 12) {
            // 手动指定宿主才挂紫色竖条；自动回落到框架的仍算默认注入，不标紫。
            RoundedRectangle(cornerRadius: 2)
                .fill(injectionStatus?.isManualHost == true ? Color.purple : Color.clear)
                .frame(width: 3)
                .padding(.vertical, 4)

            HStack(spacing: 12) {
                if verticalSizeClass == .compact {
                    Image(systemName: iconName)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 24, height: 24)
                        .foregroundColor(.accentColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    if #available(iOS 15, *) {
                        Text(highlightedName)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    } else {
                        Text(displayName)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }

                    // Host badge, version and date share one line so a row stays two
                    // lines tall even after the host indicator was added.
                    // 只有手动指定宿主的才挂「高级注入」胶囊；自动回落到框架的
                    // 不加标签，免得列表里一半条目都在喊注入方式。
                    HStack(spacing: 6) {
                        if let host = resolvedHost, injectionStatus?.isManualHost == true {
                            PlugInHostBadge(host: host, isManual: true, compact: true)
                                .layoutPriority(1)
                            Spacer(minLength: 4)
                        }
                        Text(summaryLine)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .layoutPriority(2)
                    }

                    if !annotation.note.isEmpty {
                        Text(annotation.note)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    if !annotation.alias.isEmpty {
                        Text(plugIn.url.lastPathComponent)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())

            Button {
                isShowingDetails = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.body)
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.borderless)

            Toggle("", isOn: $isEnabled)
                .labelsHidden()
                .accessibilityLabel(plugIn.url.lastPathComponent)
        }
        .disabled(ejectList.processingPlugIn != nil)
        .onAppear {
            isEnabled = plugIn.isEnabled
            let url = plugIn.url
            let appURL = ejectList.app.url
            let appID = ejectList.app.bid
            PlugInHostMapStore.shared.ensureLoaded(appID: appID, appURL: appURL)
            DispatchQueue.global(qos: .utility).async {
                let details = PlugInInspector.inspect(url)
                // Keep recording observations, but the history itself now lives in
                // the details sheet instead of taking a row of its own here.
                _ = PlugInVersionHistory.observe(url, details: details)
                let status = PlugInHostResolver.resolve(appURL: appURL, appID: appID, plugInName: url.lastPathComponent)
                DispatchQueue.main.async {
                    versionLabel = details.version
                    injectionStatus = status
                }
            }
        }
        .onChange(of: isEnabled) { value in
            ejectList.togglePlugIn(plugIn, isEnabled: value)
        }
        .onChange(of: plugIn.isEnabled) { value in
            // Keep the switch in sync with the bundle after an inject/eject pass,
            // so a failed toggle flips back instead of lying about the state.
            if isEnabled != value {
                isEnabled = value
            }
        }
        .contextMenu {
            Button {
                isShowingDetails = true
            } label: {
                Label(NSLocalizedString("Details", comment: ""), systemImage: "info.circle")
            }

            if #available(iOS 16.4, *) {
                ShareLink(item: plugIn.url) {
                    Label(NSLocalizedString("Export", comment: ""), systemImage: "square.and.arrow.up")
                }
            } else {
                Button {
                    exportPlugIn()
                } label: {
                    Label(NSLocalizedString("Export", comment: ""), systemImage: "square.and.arrow.up")
                }
            }

            Button {
                openInFilza()
            } label: {
                if isFilzaInstalled {
                    Label(NSLocalizedString("Show in Filza", comment: ""), systemImage: "scope")
                } else {
                    Label(NSLocalizedString("Filza (URL Scheme) Not Installed", comment: ""), systemImage: "xmark.octagon")
                }
            }
            .disabled(!isFilzaInstalled)
        }
        .sheet(isPresented: $isShowingDetails) {
            PlugInDetailView(plugIn: plugIn, appID: ejectList.app.bid, appURL: ejectList.app.url)
        }
    }

    private func exportPlugIn() {
        quickLookExport = plugIn.url
    }

    var isFilzaInstalled: Bool { ejectList.app.appList?.isFilzaInstalled ?? false }

    private func openInFilza() {
        ejectList.app.appList?.openInFilza(plugIn.url)
    }
}

private func plugInIconName(_ url: URL) -> String {
    switch url.pathExtension.lowercased() {
    case "bundle": return "archivebox"
    case "dylib": return "bandage"
    case "framework": return "shippingbox"
    default: return "puzzlepiece"
    }
}

// MARK: - Read-only framework catalogue

struct FrameworkCatalogueView: View {
    let appURL: URL
    @State private var frameworks: [URL] = []
    @State private var status = "正在读取…"

    var body: some View {
        List {
            Section(footer: Text("这里只查看框架信息，不改变插件位置、注入目标或加载方式。")) {
                if frameworks.isEmpty { Text(status).foregroundColor(.secondary) }
                ForEach(frameworks, id: \.path) { url in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(url.lastPathComponent).font(.headline)
                        if let bundle = Bundle(url: url) {
                            if let identifier = bundle.bundleIdentifier {
                                Text(identifier).font(.caption).foregroundColor(.secondary)
                            }
                            if let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                                Text("版本：\(version)").font(.caption)
                            }
                        }
                        Text("Frameworks/" + url.lastPathComponent)
                            .font(.caption).foregroundColor(.secondary)
                        Button("复制框架路径") { UIPasteboard.general.string = url.path }
                            .buttonStyle(.borderless)
                    }.padding(.vertical, 4)
                }
            }
        }
        .navigationBarTitle("框架信息（只读）", displayMode: .inline)
        .onAppear {
            let directory = appURL.appendingPathComponent("Frameworks", isDirectory: true)
            do {
                frameworks = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                    .filter { $0.pathExtension.lowercased() == "framework" }
                    .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                status = "未找到 Frameworks 目录下的框架"
            } catch {
                status = FileManager.default.fileExists(atPath: directory.path) ? "无法读取框架目录" : "此应用没有 Frameworks 目录"
            }
        }
    }
}

// MARK: - Details

struct PlugInDetailView: View {
    let plugIn: InjectedPlugIn
    let appID: String
    let appURL: URL
    @State private var aliasDraft = ""
    @State private var noteDraft = ""
    @State private var annotationMessage = ""
    @State private var showAnnotationMessage = false

    @Environment(\.presentationMode) private var presentationMode
    @ObservedObject private var hostStore = PlugInHostMapStore.shared
    @State private var details: PlugInDetails?
    @State private var isCopied = false
    @State private var injectionStatus: PlugInInjectionStatus?
    @State private var isLocating = false
    @State private var locatedHosts: [String]?
    @State private var versionHistory: [PlugInVersionObservation] = []

    var body: some View {
        NavigationView {
            List {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: plugInIconName(plugIn.url))
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 32, height: 32)
                            .foregroundColor(.accentColor)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(plugIn.url.lastPathComponent)
                                .font(.headline)
                                .lineLimit(2)
                            Text(summaryLine)
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }

                Section(header: Text("注入位置"), footer: Text("「高级注入」是注入时手动指定了宿主；「自动注入」是注入器按主程序是否加密、链接了哪个框架自己决定的，落点同样可能在 Frameworks 里。卸载时会连同这份记录一起清掉。")) {
                    if let status = injectionStatus, let host = resolvedHost {
                        HStack(spacing: 8) {
                            Image(systemName: host.symbolName)
                                .foregroundColor(status.isManualHost ? host.tint : .secondary)
                            Text(host.detailTitle)
                                .foregroundColor(status.isManualHost ? host.tint : .primary)
                            Spacer(minLength: 8)
                            if host.isAdvanced {
                                Text(status.isManualHost ? "高级注入" : "自动注入")
                                    .font(.caption2)
                                    .fontWeight(.semibold)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .foregroundColor(.white)
                                    .background(Capsule().fill(status.isManualHost ? host.tint : Color.secondary))
                            }
                        }
                        .font(.subheadline)

                        Text(status.reason)
                            .font(.caption)
                            .foregroundColor(.secondary)

                        if host.isAdvanced, case .framework(let name) = host, name.isEmpty {
                            Button {
                                locate()
                            } label: {
                                HStack(spacing: 6) {
                                    if isLocating {
                                        ProgressView()
                                    } else {
                                        Image(systemName: "magnifyingglass")
                                    }
                                    Text(locateTitle)
                                }
                                .font(.subheadline)
                            }
                            .disabled(isLocating)
                        }
                    } else {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(NSLocalizedString("Reading…", comment: ""))
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Section {
                    NavigationLink(destination: FrameworkCatalogueView(appURL: appURL)) {
                        Label("查看应用框架（只读）", systemImage: "shippingbox")
                    }
                }

                Section(header: Text("别名与备注"), footer: Text("仅保存在本机。同一应用内同名插件更新后沿用；文件改名后需重新填写。同名文件不一定是同一插件，请确认后沿用。")) {
                    TextField("别名（留空显示原文件名）", text: $aliasDraft)
                    TextEditor(text: $noteDraft)
                        .frame(minHeight: 90)
                        .accessibilityLabel("插件备注")
                    Button("保存别名与备注") {
                        let value = PlugInAnnotation(alias: aliasDraft.trimmingCharacters(in: .whitespacesAndNewlines), note: noteDraft)
                        let ok = PlugInAnnotationStore.shared.save(value, appID: appID, fileName: plugIn.url.lastPathComponent)
                        annotationMessage = ok ? "已保存。插件更新后只要应用标识和文件名不变，就会沿用。" : "保存失败，请重试。"
                        showAnnotationMessage = true
                    }
                    Button("清空编辑内容（保存后生效）") {
                        aliasDraft = ""
                        noteDraft = ""
                    }
                }

                if versionHistory.count > 1 {
                    Section(header: Text("版本记录（首次发现时间）")) {
                        ForEach(versionHistory) { record in
                            HStack(alignment: .firstTextBaseline) {
                                Text(record.version)
                                    .font(.subheadline)
                                if let build = record.build, !build.isEmpty {
                                    Text("(\(build))")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Spacer(minLength: 8)
                                Text(gDateFormatter.string(from: record.observedAt))
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }

                if let details = details {
                    Section(header: Text(NSLocalizedString("Author", comment: ""))) {
                        if let author = details.author {
                            Text(author)
                                .font(.subheadline)
                        } else {
                            Text(NSLocalizedString("Not specified by the plug-in", comment: ""))
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                        if let copyright = details.copyright {
                            Text(copyright)
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                    }

                    if details.identifier != nil || details.version != nil {
                        Section(header: Text(NSLocalizedString("Package", comment: ""))) {
                            if let identifier = details.identifier {
                                row("Bundle ID", identifier)
                            }
                            if let name = details.displayName, !name.isEmpty {
                                row("Name", name)
                            }
                            if let version = details.version {
                                row("Version", version)
                            }
                            if let build = details.buildVersion {
                                row("Build", build)
                            }
                        }
                    }

                    Section(header: Text(NSLocalizedString("Binary", comment: ""))) {
                        if !details.architectures.isEmpty {
                            row("Architectures", details.architectures.joined(separator: " · "))
                        }
                        if let minOS = details.minimumOS {
                            row("Minimum iOS", minOS)
                        }
                        if let size = details.sizeDescription {
                            row("Size", size)
                        }
                        if let uuid = details.uuid {
                            row("UUID", uuid)
                        }
                        row("Encrypted", yesNo(details.isEncrypted))
                        row("Signed", yesNo(details.isSigned))
                    }

                    if !details.dependencies.isEmpty {
                        Section(header: Text(NSLocalizedString("Dependencies", comment: ""))) {
                            ForEach(details.dependencies, id: \.self) { dependency in
                                Text(dependency)
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }
                        }
                    } else {
                        Section(header: Text(NSLocalizedString("Dependencies", comment: ""))) {
                            Text(NSLocalizedString("None", comment: ""))
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                    }
                } else {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(NSLocalizedString("Reading…", comment: ""))
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Section {
                    Text(plugIn.url.path)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .listStyle(GroupedListStyle())
            .navigationBarTitle(NSLocalizedString("Plug-In Details", comment: ""), displayMode: .inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 18) {
                        Button {
                            copyAll()
                        } label: {
                            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        }

                        Button(NSLocalizedString("Done", comment: "")) {
                            presentationMode.wrappedValue.dismiss()
                        }
                    }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .onAppear {
            let value = PlugInAnnotationStore.shared.read(appID: appID, fileName: plugIn.url.lastPathComponent)
            aliasDraft = value.alias
            noteDraft = value.note
            load()
        }
        .alert(isPresented: $showAnnotationMessage) {
            Alert(title: Text("别名与备注"), message: Text(annotationMessage), dismissButton: .default(Text("好")))
        }
    }

    private var resolvedHost: PlugInInjectionHost? {
        guard let status = injectionStatus else { return nil }
        if case .framework(let name) = status.host, name.isEmpty,
           let scanned = hostStore.host(forFile: plugIn.url.lastPathComponent, appID: appID)
        {
            return .framework(scanned)
        }
        return status.host
    }

    private var summaryLine: String {
        var parts: [String] = []
        if let details = details {
            parts.append(details.kind)
            if let size = details.sizeDescription {
                parts.append(size)
            }
            if !details.architectures.isEmpty {
                parts.append(details.architectures.joined(separator: " · "))
            }
        } else {
            parts.append(NSLocalizedString("Reading…", comment: ""))
        }
        parts.append(plugIn.isEnabled
            ? NSLocalizedString("Enabled", comment: "")
            : NSLocalizedString("Inactive", comment: ""))
        return parts.joined(separator: " · ")
    }

    private var plainText: String {
        var lines = ["[\(plugIn.url.lastPathComponent)]"]

        if let details = details {
            if let value = details.identifier { lines.append("Bundle ID: \(value)") }
            if let value = details.displayName, !value.isEmpty { lines.append("Name: \(value)") }
            if let value = details.version { lines.append("Version: \(value)") }
            if let value = details.buildVersion { lines.append("Build: \(value)") }
            if let value = details.author { lines.append("Author: \(value)") }
            if let value = details.copyright { lines.append("Copyright: \(value)") }
            if !details.architectures.isEmpty {
                lines.append("Architectures: \(details.architectures.joined(separator: ", "))")
            }
            if let value = details.minimumOS { lines.append("Minimum iOS: \(value)") }
            if let value = details.sizeDescription { lines.append("Size: \(value)") }
            if let value = details.uuid { lines.append("UUID: \(value)") }
            lines.append("Encrypted: \(yesNo(details.isEncrypted))")
            lines.append("Signed: \(yesNo(details.isSigned))")
            if !details.dependencies.isEmpty {
                lines.append("Dependencies:")
                lines.append(contentsOf: details.dependencies.map { "  \($0)" })
            }
        }

        lines.append("State: \(plugIn.isEnabled ? "enabled" : "inactive")")
        lines.append("Path: \(plugIn.url.path)")
        return lines.joined(separator: "\n")
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(NSLocalizedString(title, comment: ""))
                .foregroundColor(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }

    private func yesNo(_ value: Bool) -> String {
        value ? NSLocalizedString("Yes", comment: "") : NSLocalizedString("No", comment: "")
    }

    private var locateTitle: String {
        if isLocating { return "正在扫描 Frameworks…" }
        if let hosts = locatedHosts {
            return hosts.isEmpty
                ? "扫完了，Frameworks 里没找到它"
                : "实际宿主：" + hosts.joined(separator: "、")
        }
        return "定位具体框架"
    }

    private func locate() {
        guard !isLocating else { return }
        isLocating = true

        let url = plugIn.url
        let appURL = self.appURL
        DispatchQueue.global(qos: .userInitiated).async {
            let hosts = PlugInHostResolver.locateFrameworkHosts(of: url.lastPathComponent, in: appURL)
            DispatchQueue.main.async {
                self.isLocating = false
                self.locatedHosts = hosts
                if let first = hosts.first {
                    self.injectionStatus = PlugInInjectionStatus(
                        host: .framework(first),
                        reason: "扫描 Frameworks 目录后，这个插件的加载命令出现在 \(first) 里。",
                        isManualHost: self.injectionStatus?.isManualHost == true
                    )
                }
            }
        }
    }

    private func load() {
        guard details == nil else { return }

        let url = plugIn.url
        let appURL = self.appURL
        let appID = self.appID
        PlugInHostMapStore.shared.ensureLoaded(appID: appID, appURL: appURL)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = PlugInInspector.inspect(url)
            let status = PlugInHostResolver.resolve(appURL: appURL, appID: appID, plugInName: url.lastPathComponent)
            let history = PlugInVersionHistory.observe(url, details: result)
            DispatchQueue.main.async {
                self.details = result
                self.injectionStatus = status
                self.versionHistory = history
            }
        }
    }

    private func copyAll() {
        UIPasteboard.general.string = plainText
        isCopied = true

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            self.isCopied = false
        }
    }
}

// MARK: - Injection host

/// 插件被写进了哪个二进制。
///
/// 除了主程序，注入器还可以把插件写进 `Frameworks/` 下的某个框架（HBB 这类插件
/// 会按自己被注在哪里决定功能开关）。列表里以前只有文件名和时间，两种结果长得
/// 一模一样，只能进详情页猜。
enum PlugInInjectionHost: Equatable {
    case mainExecutable
    /// 具体框架名；空字符串表示只知道「不是主程序」。
    case framework(String)
    case appBundle
    case unknown

    var isAdvanced: Bool {
        if case .framework = self { return true }
        return false
    }

    var symbolName: String {
        switch self {
        case .mainExecutable: return "app"
        case .framework: return "shippingbox.fill"
        case .appBundle: return "archivebox.fill"
        case .unknown: return "questionmark.circle"
        }
    }

    var tint: Color {
        switch self {
        case .mainExecutable: return Color.secondary
        case .framework: return Color.purple
        case .appBundle: return Color.blue
        case .unknown: return Color.orange
        }
    }

    var shortTitle: String {
        switch self {
        case .mainExecutable: return "主程序"
        case .framework: return "高级注入"
        case .appBundle: return "资源包"
        case .unknown: return "宿主未知"
        }
    }

    var detailTitle: String {
        switch self {
        case .mainExecutable:
            return "主程序"
        case .framework(let name):
            return name.isEmpty ? "Frameworks 下的某个框架" : "框架 · \(name)"
        case .appBundle:
            return "应用资源包（只复制，不写二进制）"
        case .unknown:
            return "未能判断"
        }
    }
}

/// 宿主判定结果，附带一句「凭什么这么判断」，省得用户以为标错了。
struct PlugInInjectionStatus: Equatable {
    let host: PlugInInjectionHost
    let reason: String
    /// 用户是否在注入时手动指定了宿主。注入器自己按主程序加密情况挑的框架不算，
    /// 否则「没动过任何设置」的插件也会被标成高级注入。
    var isManualHost = false
}

enum PlugInHostResolver {
    private static let lock = NSLock()
    /// 主程序的 load command 只跟二进制本身有关，注入后 mtime 会变，缓存自然失效。
    private static var cache: [String: (stamp: Date?, info: MainExecutableInfo?)] = [:]

    private struct MainExecutableInfo {
        let dependencies: Set<String>
        let isEncrypted: Bool
    }

    static func resolve(appURL: URL, appID: String, plugInName: String) -> PlugInInjectionStatus {
        if plugInName.lowercased().hasSuffix(".bundle") {
            return PlugInInjectionStatus(host: .appBundle, reason: "资源包只复制到应用根目录，不写进任何二进制。")
        }

        let info = mainExecutableInfo(appURL: appURL)
        if let info, info.dependencies.contains(where: { matches($0, plugInName: plugInName) }) {
            return PlugInInjectionStatus(host: .mainExecutable, reason: "主程序自己的加载命令里就有这个插件。")
        }

        // `.inject-hosts.json` 只记非默认宿主，命中即代表注入时指定过框架。
        switch InjectorV3.storedHostPreferences(bid: appID)[plugInName] {
        case .liteFamily:
            let name = InjectorV3.liteFamilyDisplayName(in: appURL)
            return PlugInInjectionStatus(
                host: .framework(name),
                reason: "注入时走的是 Lite 家族（\(name)），插件写进框架而不是主程序。",
                isManualHost: true
            )
        case .named(let name):
            return PlugInInjectionStatus(
                host: .framework(name),
                reason: "注入时手动选了 \(name)，插件写进的是框架而不是主程序。",
                isManualHost: true
            )
        case .standard, .none:
            break
        }

        if let info {
            let reason = info.isEncrypted
                ? "主程序已加密、写不进去，注入器自动挑了一个它直接链接的框架。想指定具体框架，重新注入时手动选一次宿主即可。"
                : "主程序里没有这个插件的加载命令，说明它被写到了 Frameworks 下的某个框架。"
            return PlugInInjectionStatus(host: .framework(""), reason: reason, isManualHost: false)
        }

        return PlugInInjectionStatus(host: .unknown, reason: "读不到主程序，无法判断。通常是没有该 App 的读取权限。", isManualHost: false)
    }

    /// 详情页按需调用：逐个读 `Frameworks/` 下的二进制，找出真正带着这个插件的那个。
    /// 只在「知道是框架、不知道是哪个」时才触发，不会拖慢列表。
    static func locateFrameworkHosts(of plugInName: String, in appURL: URL) -> [String] {
        let frameworksURL = appURL.appendingPathComponent("Frameworks", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: frameworksURL,
            includingPropertiesForKeys: [.isDirectoryKey]
        ) else {
            return []
        }

        var executables: [URL] = []
        for entry in entries {
            switch entry.pathExtension.lowercased() {
            case "dylib":
                executables.append(entry)
            case "framework":
                if let executable = Bundle(url: entry)?.executableURL {
                    executables.append(executable)
                }
            default:
                break
            }
        }

        var hosts: [String] = []
        for executable in executables {
            let details = PlugInInspector.inspect(executable)
            guard details.dependencies.contains(where: { matches($0, plugInName: plugInName) }) else { continue }
            let name = executable.path.contains(".framework/")
                ? executable.deletingLastPathComponent().lastPathComponent
                : executable.lastPathComponent
            if !hosts.contains(name) {
                hosts.append(name)
            }
        }
        return hosts
    }

    private static func mainExecutableInfo(appURL: URL) -> MainExecutableInfo? {
        guard let bundle = Bundle(url: appURL),
              let executable = bundle.executableURL
        else {
            return nil
        }

        let stamp = (try? executable.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate
        let cacheKey = executable.path

        lock.lock()
        if let cached = cache[cacheKey], cached.stamp == stamp {
            lock.unlock()
            return cached.info
        }
        lock.unlock()

        let details = PlugInInspector.inspect(executable)
        // 连架构都读不出来，说明没权限或者不是 Mach-O，不能据此判断「不在主程序里」。
        let info: MainExecutableInfo? = details.architectures.isEmpty
            ? nil
            : MainExecutableInfo(dependencies: Set(details.dependencies), isEncrypted: details.isEncrypted)

        lock.lock()
        cache[cacheKey] = (stamp, info)
        lock.unlock()

        return info
    }

    /// `@executable_path/Frameworks/Foo.dylib`、`@rpath/Foo.framework/Foo` 都要认。
    private static func matches(_ dependency: String, plugInName: String) -> Bool {
        let last = (dependency as NSString).lastPathComponent
        if last == plugInName { return true }
        if dependency.hasSuffix("/" + plugInName) { return true }
        if dependency.contains("/" + plugInName + "/") { return true }
        return false
    }
}

struct PlugInHostBadge: View {
    let host: PlugInInjectionHost
    /// 手动指定过宿主才算「高级注入」；注入器自己挑的框架只是「自动注入」。
    var isManual = false
    var compact = false

    private var title: String {
        guard host.isAdvanced else { return host.shortTitle }
        return isManual ? "高级注入" : "自动注入"
    }

    private var tint: Color {
        guard host.isAdvanced else { return host.tint }
        return isManual ? .purple : .secondary
    }

    var body: some View {
        HStack(spacing: compact ? 3 : 4) {
            Image(systemName: host.symbolName)
                .font(.system(size: compact ? 8 : 9, weight: .semibold))
            Text(title)
                .font(.system(size: compact ? 10 : 11, weight: .semibold))
            if case .framework(let name) = host {
                Text(name.isEmpty ? "自动挑的框架" : name)
                    .font(.system(size: compact ? 10 : 11))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, compact ? 5 : 7)
        .padding(.vertical, compact ? 1 : 2)
        .foregroundColor(tint)
        .background(Capsule().fill(tint.opacity(host.isAdvanced ? 0.16 : 0.10)))
        .overlay(Capsule().stroke(tint.opacity(host.isAdvanced ? 0.45 : 0.18), lineWidth: 0.7))
    }
}

// MARK: - Framework scan

/// 一个 App 的「插件 -> 宿主」映射。打开插件列表时后台扫一次，
/// 扫完把「自动挑的框架」换成真实名字，结果按 App 缓存在内存里。
final class PlugInHostMapStore: ObservableObject {
    static let shared = PlugInHostMapStore()

    @Published private(set) var revision = 0

    private let lock = NSLock()
    private var maps: [String: [String: String]] = [:]
    private var loading: Set<String> = []

    func host(forFile name: String, appID: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return maps[appID]?[name]
    }

    func ensureLoaded(appID: String, appURL: URL) {
        lock.lock()
        if maps[appID] != nil || loading.contains(appID) {
            lock.unlock()
            return
        }
        loading.insert(appID)
        lock.unlock()

        DispatchQueue.global(qos: .utility).async {
            let map = Self.scan(appURL: appURL)
            DispatchQueue.main.async {
                self.lock.lock()
                self.maps[appID] = map
                self.loading.remove(appID)
                self.lock.unlock()
                self.revision += 1
            }
        }
    }

    /// 把 `Frameworks/` 里每个宿主加载的 dylib 记下来。一个 dylib 被多个宿主加载时取第一个。
    private static func scan(appURL: URL) -> [String: String] {
        let frameworksURL = appURL.appendingPathComponent("Frameworks", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: frameworksURL,
            includingPropertiesForKeys: [.isDirectoryKey]
        ) else {
            return [:]
        }

        var map: [String: String] = [:]
        for entry in entries {
            let ext = entry.pathExtension.lowercased()
            guard ext == "dylib" || ext == "framework" || ext == "bundle" else { continue }

            let displayName: String
            if ext == "dylib" {
                displayName = entry.lastPathComponent
            } else {
                guard let executable = Bundle(url: entry)?.executableURL else { continue }
                displayName = executable.deletingLastPathComponent().lastPathComponent
            }

            for dependency in PlugInInspector.dependencies(of: entry) {
                let base = (dependency as NSString).lastPathComponent
                guard !base.isEmpty else { continue }
                if map[base] == nil {
                    map[base] = displayName
                }
                // `@rpath/Foo.framework/Foo` 这类写法，插件本身叫 Foo.framework。
                if dependency.contains(".framework/"), map[base + ".framework"] == nil {
                    map[base + ".framework"] = displayName
                }
            }
        }
        return map
    }
}
