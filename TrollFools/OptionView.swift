//
//  OptionView.swift
//  TrollFools
//
//  Created by Lessica on 2024/7/19.
//

import SwiftUI

struct OptionView: View {
    let app: App

    @Environment(\.verticalSizeClass) var verticalSizeClass

    @State var isImporterPresented = false
    @State var isImporterSelected = false

    @State var isWarningPresented = false
    @State var temporaryResult: Result<[URL], any Error>?

    @State var isSettingsPresented = false
    @State var importerResult: Result<[URL], any Error>?

    @State var numberOfPlugIns: Int = 0

    @AppStorage("isWarningHidden")
    var isWarningHidden: Bool = false

    init(_ app: App) {
        self.app = app
    }

    var body: some View {
        if #available(iOS 15, *) {
            wrappedContent
                .alert(
                    NSLocalizedString("Notice", comment: ""),
                    isPresented: $isWarningPresented,
                    presenting: temporaryResult
                ) { result in
                    Button {
                        importerResult = result
                        isImporterSelected = true
                    } label: {
                        Text(NSLocalizedString("Continue", comment: ""))
                    }
                    Button(role: .destructive) {
                        importerResult = result
                        isImporterSelected = true
                        isWarningHidden = true
                    } label: {
                        Text(NSLocalizedString("Continue and Don’t Show Again", comment: ""))
                    }
                    Button(role: .cancel) {
                        temporaryResult = nil
                        isWarningPresented = false
                    } label: {
                        Text(NSLocalizedString("Cancel", comment: ""))
                    }
                } message: {
                    if case let .success(urls) = $0 {
                        Text(Self.warningMessage(urls))
                    }
                }
        } else {
            wrappedContent
        }
    }

    var wrappedContent: some View {
        content.toolbar { toolbarContent }
    }

    var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                appSummaryCard

                HStack(spacing: 12) {
                    Button {
                        isImporterPresented = true
                    } label: {
                        OptionActionCard(
                            title: NSLocalizedString("Inject", comment: ""),
                            subtitle: NSLocalizedString("Pick files to inject", comment: ""),
                            systemImage: "arrow.down.doc",
                            isPrimary: true
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(NSLocalizedString("Inject", comment: ""))

                    NavigationLink {
                        EjectListView(app)
                    } label: {
                        OptionActionCard(
                            title: NSLocalizedString("Manage", comment: ""),
                            subtitle: numberOfPlugIns == 0
                                ? NSLocalizedString("No Plug-Ins", comment: "")
                                : String(format: NSLocalizedString("%d Plug-Ins", comment: ""), numberOfPlugIns),
                            systemImage: "square.grid.2x2",
                            isPrimary: false
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        numberOfPlugIns == 0
                            ? NSLocalizedString("Manage", comment: "")
                            : String(format: NSLocalizedString("Manage %d Plug-Ins", comment: ""), numberOfPlugIns)
                    )
                }

                sectionCaption(NSLocalizedString("Application Info", comment: ""))

                VStack(spacing: 0) {
                    infoRow(NSLocalizedString("Bundle ID", comment: ""), app.bid)
                    divider
                    infoRow(NSLocalizedString("Version", comment: ""), app.version ?? "—")
                    divider
                    infoRow(NSLocalizedString("Installation", comment: ""),
                            app.isUser ? NSLocalizedString("User App", comment: "") : NSLocalizedString("System App", comment: ""))
                }
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )

                if verticalSizeClass == .regular {
                    Button {
                        isSettingsPresented = true
                    } label: {
                        HStack(spacing: 11) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.accentColor)
                                    .frame(width: 28, height: 28)

                                Image(systemName: "gearshape.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.white)
                            }

                            Text(NSLocalizedString("Advanced Settings", comment: ""))
                                .font(.system(size: 15))
                                .foregroundColor(.accentColor)

                            Spacer()

                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Color(.tertiaryLabel))
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 48)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(NSLocalizedString("Advanced Settings", comment: ""))
                }

                Spacer(minLength: 8)
            }
            .padding(14)
        }
        .background(Color(.systemGroupedBackground).edgesIgnoringSafeArea(.all))
        .navigationTitle(app.name)
        .background(Group {
            NavigationLink(isActive: $isImporterSelected) {
                if let result = importerResult {
                    switch result {
                    case let .success(urls):
                        InjectView(app, urlList: urls
                            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }))
                    case let .failure(error):
                        FailureView(
                            title: NSLocalizedString("Error", comment: ""),
                            error: error
                        )
                    }
                }
            } label: { }
        })
        .onAppear {
            recalculatePlugInCount()
        }
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [
                .init(filenameExtension: "dylib")!,
                .init(filenameExtension: "deb")!,
                .bundle,
                .framework,
                .package,
                .zip,
            ],
            allowsMultipleSelection: true
        ) {
            result in
            switch result {
            case let .success(theSuccess):
                if #available(iOS 15, *) {
                    if !isWarningHidden && theSuccess.contains(where: { $0.pathExtension.lowercased() == "deb" }) {
                        temporaryResult = result
                        isWarningPresented = true
                        return
                    }
                }
                fallthrough
            case .failure:
                importerResult = result
                isImporterSelected = true
            }
        }
        .sheet(isPresented: $isSettingsPresented) {
            if #available(iOS 16, *) {
                SettingsView(app)
                    .presentationDetents([.medium, .large])
            } else {
                SettingsView(app)
            }
        }
    }

    @ToolbarContentBuilder
    var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if verticalSizeClass == .compact {
                Button {
                    isSettingsPresented = true
                } label: {
                    Label(NSLocalizedString("Advanced Settings", comment: ""),
                          systemImage: "gear")
                }
            }
        }
    }

    private var appSummaryCard: some View {
        HStack(spacing: 14) {
            Image(uiImage: app.alternateIcon ?? app.icon ?? UIImage())
                .resizable()
                .frame(width: 46, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(app.name)
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)

                Text(app.bid)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if numberOfPlugIns > 0 {
                        statusPill(
                            String(format: NSLocalizedString("%d Plug-Ins", comment: ""), numberOfPlugIns),
                            tint: .accentColor
                        )
                    }
                    if app.isAdvancedInjectionEnabled {
                        statusPill(
                            NSLocalizedString("Advanced Injection", comment: ""),
                            tint: Color(.systemPurple)
                        )
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func statusPill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.12))
            )
    }

    private func sectionCaption(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundColor(.secondary)
            .padding(.horizontal, 4)
            .padding(.top, 4)
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 15))

            Spacer(minLength: 8)

            Text(value)
                .font(.system(size: 15))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
    }

    private var divider: some View {
        Divider()
            .padding(.leading, 14)
    }

    static func warningMessage(_ urls: [URL]) -> String {
        guard let firstDylibName = urls.first(where: { $0.pathExtension.lowercased() == "deb" })?.lastPathComponent else {
            fatalError("No debian package found.")
        }
        return String(format: NSLocalizedString("You’ve selected at least one Debian Package “%@”. We’re here to remind you that it will not work as it was in a jailbroken environment. Please make sure you know what you’re doing.", comment: ""), firstDylibName)
    }

    private func recalculatePlugInCount() {
        var urls = [URL]()
        urls += InjectorV3.main.injectedAssetURLsInBundle(app.url)
        let enabledNames = urls.map { $0.lastPathComponent }
        urls += InjectorV3.main.persistedAssetURLs(bid: app.bid)
            .filter { !enabledNames.contains($0.lastPathComponent) }
        numberOfPlugIns = urls.count
    }
}

/// 详情页的主操作卡：主色那块是「注入」，另一块是「管理」。
private struct OptionActionCard: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let isPrimary: Bool

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isPrimary ? Color.white.opacity(0.18) : Color.accentColor.opacity(0.12))
                    .frame(width: 38, height: 38)

                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(isPrimary ? .white : .accentColor)
            }

            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(isPrimary ? .white : .primary)

            Text(subtitle)
                .font(.system(size: 11))
                .foregroundColor(isPrimary ? Color.white.opacity(0.78) : .secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isPrimary ? Color.accentColor : Color(.secondarySystemGroupedBackground))
        )
    }
}
