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

private enum PlugInSheet: String, Identifiable {
    case details
    case targets

    var id: String { rawValue }
}

struct PlugInCell: View {
    @EnvironmentObject var ejectList: EjectListModel
    @Environment(\.verticalSizeClass) var verticalSizeClass

    @Binding var quickLookExport: URL?
    @State var isEnabled: Bool = false
    @State private var activeSheet: PlugInSheet?
    @State private var isTargetHintPresented = false
    @State private var targetName: String?

    let plugIn: InjectedPlugIn

    init(_ plugIn: InjectedPlugIn, quickLookExport: Binding<URL?>) {
        self.plugIn = plugIn
        _quickLookExport = quickLookExport
    }

    @available(iOS 15, *)
    var highlightedName: AttributedString {
        let name = plugIn.url.lastPathComponent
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
                        Text(plugIn.url.lastPathComponent)
                            .font(.headline)
                            .lineLimit(2)
                    }

                    Text(gDateFormatter.string(from: plugIn.createdAt) + (targetName.map { "  ·  → \($0)" } ?? ""))
                        .font(.subheadline)
                        .lineLimit(1)
                        .foregroundColor(targetName == nil ? .secondary : .accentColor)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                isEnabled.toggle()
            }

            Button {
                activeSheet = .details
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
            refreshTargetName()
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
                activeSheet = .details
            } label: {
                Label(NSLocalizedString("Details", comment: ""), systemImage: "info.circle")
            }

            Button {
                activeSheet = .targets
            } label: {
                Label(NSLocalizedString("Advanced Injection…", comment: ""), systemImage: "arrow.triangle.branch")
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
        .sheet(item: $activeSheet, onDismiss: {
            let previous = targetName
            refreshTargetName()
            if previous != targetName {
                // The sheet is still finishing its dismissal animation; asking for
                // an alert in the same run loop tends to be dropped on older iOS.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    isTargetHintPresented = true
                }
            }
        }) { sheet in
            switch sheet {
            case .details:
                PlugInDetailView(plugIn: plugIn)
            case .targets:
                InjectionTargetPicker(app: ejectList.app, plugInURL: plugIn.url)
            }
        }
        .alert(isPresented: $isTargetHintPresented) {
            Alert(
                title: Text(NSLocalizedString("Injection Target Saved", comment: "")),
                message: Text(NSLocalizedString("If this plug-in is currently enabled, turn it off and on again to apply the new target.", comment: "")),
                dismissButton: .default(Text(NSLocalizedString("OK", comment: "")))
            )
        }
    }

    private func refreshTargetName() {
        targetName = InjectionTargetStore.shared.displayName(
            bid: ejectList.app.bid,
            plugInName: plugIn.url.lastPathComponent
        )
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

// MARK: - Details

struct PlugInDetailView: View {
    let plugIn: InjectedPlugIn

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
        .onAppear(perform: load)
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

// MARK: - Advanced Injection

struct InjectionTargetCandidate: Identifiable {
    let id: String
    let url: URL
    let displayName: String
    let subtitle: String
    let isEncrypted: Bool
    let isMain: Bool
}

/// Lists the binaries inside the app bundle that can carry a load command.
///
/// Only the top level of `Frameworks/` is walked: that is where every framework
/// and stand-alone dylib of a normal app lives, and going deeper would turn a
/// long list into an unusable one. Sizes are the file's own size, not the
/// recursive size of the framework directory — this list is about targets, and
/// stat-ing every nested resource would make scanning hundreds of frameworks
/// take seconds on device.
enum InjectionTargetScanner {
    static func scan(bundleURL: URL) -> [InjectionTargetCandidate] {
        let fm = FileManager.default
        var candidates: [InjectionTargetCandidate] = []

        if let executable = Bundle(url: bundleURL)?.executableURL {
            candidates.append(makeCandidate(url: executable, bundleURL: bundleURL, isMain: true))
        }

        let frameworksURL = bundleURL.appendingPathComponent("Frameworks", isDirectory: true)
        if let entries = try? fm.contentsOfDirectory(
            at: frameworksURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for entry in entries {
                switch entry.pathExtension.lowercased() {
                case "framework":
                    if let executable = Bundle(url: entry)?.executableURL {
                        candidates.append(makeCandidate(url: executable, bundleURL: bundleURL, isMain: false))
                    }
                case "dylib":
                    candidates.append(makeCandidate(url: entry, bundleURL: bundleURL, isMain: false))
                default:
                    break
                }
            }
        }

        return candidates.sorted { lhs, rhs in
            if lhs.isMain != rhs.isMain { return lhs.isMain }
            if lhs.isEncrypted != rhs.isEncrypted { return !lhs.isEncrypted }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }
    }

    private static func makeCandidate(url: URL, bundleURL: URL, isMain: Bool) -> InjectionTargetCandidate {
        let relativePath = url.path.hasPrefix(bundleURL.path + "/")
            ? String(url.path.dropFirst(bundleURL.path.count + 1))
            : url.lastPathComponent

        let probe = PlugInInspector.probe(url)
        let size = ((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize) ?? 0

        var parts: [String] = []
        if !probe.architectures.isEmpty {
            parts.append(probe.architectures.joined(separator: " · "))
        }
        if size > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
        }

        let displayName: String
        if isMain {
            displayName = NSLocalizedString("Main Executable", comment: "")
        } else if relativePath.hasPrefix("Frameworks/") {
            displayName = String(relativePath.dropFirst("Frameworks/".count))
        } else {
            displayName = relativePath
        }

        return InjectionTargetCandidate(
            id: relativePath,
            url: url,
            displayName: displayName,
            subtitle: parts.joined(separator: "  ·  "),
            isEncrypted: probe.isEncrypted,
            isMain: isMain
        )
    }
}

struct InjectionTargetPicker: View {
    let app: App
    let plugInURL: URL

    @Environment(\.presentationMode) private var presentationMode
    @State private var candidates: [InjectionTargetCandidate] = []
    @State private var isLoading = true
    @State private var selectedPath: String?
    @State private var showsEncrypted = false
    @State private var didLoad = false

    private var visibleCandidates: [InjectionTargetCandidate] {
        showsEncrypted ? candidates : candidates.filter { !$0.isEncrypted }
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    Button(action: { selectedPath = nil }) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(NSLocalizedString("Automatic", comment: ""))
                                    .foregroundColor(.primary)
                                Text(NSLocalizedString("Let TrollFools choose the safest target", comment: ""))
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            if selectedPath == nil {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.accentColor)
                            }
                        }
                    }
                    .buttonStyle(PlainButtonStyle())
                }

                if isLoading {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(NSLocalizedString("Scanning…", comment: ""))
                                .foregroundColor(.secondary)
                        }
                    }
                } else {
                    Section(header: Text(NSLocalizedString("Mach-O Targets", comment: ""))) {
                        ForEach(visibleCandidates) { candidate in
                            Button(action: { select(candidate) }) {
                                candidateRow(candidate)
                            }
                            .buttonStyle(PlainButtonStyle())
                            .disabled(candidate.isEncrypted)
                        }
                    }

                    Section {
                        Toggle(NSLocalizedString("Show encrypted binaries", comment: ""), isOn: $showsEncrypted)
                    }
                }
            }
            .listStyle(GroupedListStyle())
            .navigationBarTitle(NSLocalizedString("Advanced Injection", comment: ""), displayMode: .inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(NSLocalizedString("Done", comment: "")) { save() }
                }
            }
            .onAppear(perform: load)
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private func candidateRow(_ candidate: InjectionTargetCandidate) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(candidate.displayName)
                    .font(.subheadline)
                    .foregroundColor(candidate.isEncrypted ? .secondary : .primary)
                    .lineLimit(2)
                Text(candidate.subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if candidate.isEncrypted {
                Text(NSLocalizedString("Encrypted", comment: ""))
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else if selectedPath == candidate.id {
                Image(systemName: "checkmark")
                    .foregroundColor(.accentColor)
            }
        }
    }

    private func select(_ candidate: InjectionTargetCandidate) {
        guard !candidate.isEncrypted else { return }
        selectedPath = candidate.id
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true

        selectedPath = InjectionTargetStore.shared.relativePath(
            bid: app.bid,
            plugInName: plugInURL.lastPathComponent
        )

        let bundleURL = app.url
        DispatchQueue.global(qos: .userInitiated).async {
            let scanned = InjectionTargetScanner.scan(bundleURL: bundleURL)
            DispatchQueue.main.async {
                candidates = scanned
                isLoading = false
            }
        }
    }

    private func save() {
        InjectionTargetStore.shared.setRelativePath(
            selectedPath,
            bid: app.bid,
            plugInName: plugInURL.lastPathComponent
        )
        presentationMode.wrappedValue.dismiss()
    }
}
