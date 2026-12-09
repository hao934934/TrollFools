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

struct PlugInCell: View {
    @EnvironmentObject var ejectList: EjectListModel
    @Environment(\.verticalSizeClass) var verticalSizeClass

    @Binding var quickLookExport: URL?
    @State var isEnabled: Bool = false
    @State private var isShowingDetails = false
    @State private var versionLabel: String?
    @State private var versionHistory: [PlugInVersionObservation] = []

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
            PlugInDetailView(plugIn: plugIn)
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
