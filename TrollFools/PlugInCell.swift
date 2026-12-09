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
    private var annotation: PlugInAnnotation {
        annotationStore.read(appID: ejectList.app.bid, fileName: plugIn.url.lastPathComponent)
    }
    private var displayName: String { annotation.alias.isEmpty ? plugIn.url.lastPathComponent : annotation.alias }
    @State private var versionLabel: String?
    @State private var versionHistory: [PlugInVersionObservation] = []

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
            HStack(spacing: 12) {
                if verticalSizeClass == .compact {
                    Image(systemName: iconName)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 24, height: 24)
                        .foregroundColor(.accentColor)
                }

                VStack(alignment: .leading) {
                    if #available(iOS 15, *) {
                        Text(highlightedName)
                            .font(.headline)
                            .lineLimit(2)
                    } else {
                        Text(displayName)
                            .font(.headline)
                            .lineLimit(2)
                    }
                    if !annotation.alias.isEmpty {
                        Text(plugIn.url.lastPathComponent).font(.caption).foregroundColor(.secondary)
                    }
                    if !annotation.note.isEmpty {
                        Text(annotation.note).font(.caption).foregroundColor(.secondary).lineLimit(2)
                    }

                    if let versionLabel = versionLabel {
                        Text("版本：\(versionLabel)")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    if !versionHistory.isEmpty {
                        DisclosureGroup("版本记录（首次发现时间）") {
                            ForEach(versionHistory) { record in
                                Text("\(record.version) · \(gDateFormatter.string(from: record.observedAt))")
                                    .font(.caption)
                            }
                        }
                    }
                    Text(gDateFormatter.string(from: plugIn.createdAt))
                        .font(.subheadline)
                        .lineLimit(1)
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
            DispatchQueue.global(qos: .utility).async {
                let details = PlugInInspector.inspect(url)
                let history = PlugInVersionHistory.observe(url, details: details)
                DispatchQueue.main.async {
                    versionLabel = details.version
                    versionHistory = history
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
    @State private var details: PlugInDetails?
    @State private var isCopied = false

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

    private func load() {
        guard details == nil else { return }

        let url = plugIn.url
        DispatchQueue.global(qos: .userInitiated).async {
            let result = PlugInInspector.inspect(url)
            DispatchQueue.main.async {
                self.details = result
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
