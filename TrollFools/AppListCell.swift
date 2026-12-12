//
//  AppListCell.swift
//  TrollFools
//
//  Created by 82Flex on 2024/10/30.
//

import CocoaLumberjackSwift
import SwiftUI
import UIKit

struct AppListCell: View {
    @EnvironmentObject var appList: AppListModel

    @StateObject var app: App

    @ObservedObject private var pinnedStore = PinnedAppsStore.shared

    /// 已注入的插件数量，用于行尾的胶囊。只在后台算一次，避免滚动时反复读目录。
    @State private var plugInCount: Int = 0

    @available(iOS 15, *)
    var highlightedName: AttributedString {
        let name = app.name
        var attributedString = AttributedString(name)
        if let range = attributedString.range(of: appList.filter.searchKeyword, options: [.caseInsensitive, .diacriticInsensitive]) {
            attributedString[range].foregroundColor = .accentColor
        }
        return attributedString
    }

    @available(iOS 15, *)
    var highlightedId: AttributedString {
        let bid = app.bid
        var attributedString = AttributedString(bid)
        if let range = attributedString.range(of: appList.filter.searchKeyword, options: [.caseInsensitive, .diacriticInsensitive]) {
            attributedString[range].foregroundColor = .accentColor
        }
        return attributedString
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(uiImage: app.alternateIcon ?? app.icon ?? UIImage())
                .resizable()
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if #available(iOS 15, *) {
                        Text(highlightedName)
                            .font(.system(size: 14.5, weight: .semibold))
                            .lineLimit(1)
                    } else {
                        Text(app.name)
                            .font(.system(size: 14.5, weight: .semibold))
                            .lineLimit(1)
                    }

                    if pinnedStore.isPinned(app.bid) {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundColor(.accentColor)
                            .accessibilityLabel(NSLocalizedString("Pinned", comment: ""))
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut, value: combines(
                    app.isInjected,
                    app.hasPersistedAssets
                ))

                if #available(iOS 15, *) {
                    Text(highlightedId)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(app.isAdvertisement ? 2 : 1)
                } else {
                    Text(app.bid)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(app.isAdvertisement ? 2 : 1)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                if let badge = trailingBadge {
                    trailingBadgeView(badge)
                }

                if let version = app.version {
                    if app.isUser && app.isDetached {
                        HStack(spacing: 3) {
                            Image(systemName: "lock")
                                .font(.system(size: 11))
                                .foregroundColor(.red)
                                .accessibilityLabel(NSLocalizedString("Pinned Version", comment: ""))

                            Text(version)
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    } else {
                        Text(version)
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                } else if app.isAdvertisement {
                    Image("badge-ad")
                        .foregroundColor(.secondary)
                        .scaleEffect(1.2)
                        .accessibilityLabel(NSLocalizedString("This is an advertisement.", comment: ""))
                }
            }
        }
        .contextMenu {
            if !appList.isSelectorMode && !app.isAdvertisement {
                cellContextMenuWrapper
            }
        }
        .background(cellBackground)
        .onAppear(perform: recalculatePlugInCount)
    }

    /// 行尾状态胶囊：已注入显示数量，注入后被停用显示提示。
    private enum TrailingBadge {
        case injected(Int)
        case disabled
    }

    private var trailingBadge: TrailingBadge? {
        if app.isInjected {
            return .injected(plugInCount)
        }
        if app.hasPersistedAssets {
            return .disabled
        }
        return nil
    }

    @ViewBuilder
    private func trailingBadgeView(_ badge: TrailingBadge) -> some View {
        switch badge {
        case let .injected(count):
            Text(count > 0 ? String(format: "%d 个插件", count) : NSLocalizedString("Patched", comment: ""))
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundColor(.accentColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.accentColor.opacity(0.12))
                )
                .accessibilityLabel(count > 0
                    ? String(format: NSLocalizedString("%d Plug-Ins", comment: ""), count)
                    : NSLocalizedString("Patched", comment: ""))
        case .disabled:
            Text(NSLocalizedString("Includes Disabled PlugIns", comment: ""))
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundColor(Color(.systemOrange))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color(.systemOrange).opacity(0.14))
                )
                .accessibilityLabel(NSLocalizedString("Includes Disabled PlugIns", comment: ""))
        }
    }

    private func recalculatePlugInCount() {
        guard app.isInjected || app.hasPersistedAssets else {
            plugInCount = 0
            return
        }
        let bid = app.bid
        DispatchQueue.global(qos: .utility).async {
            // 持久化副本就是注入时留下的那一份，数量与插件数一致，且只是列目录。
            let count = InjectorV3.main.persistedAssetURLs(bid: bid).count
            DispatchQueue.main.async {
                plugInCount = count
            }
        }
    }

    @ViewBuilder
    var cellContextMenu: some View {
        if !app.isAdvertisement {
            Button {
                pinnedStore.toggle(app.bid)
            } label: {
                if pinnedStore.isPinned(app.bid) {
                    Label(NSLocalizedString("Unpin", comment: ""), systemImage: "pin.slash")
                } else {
                    Label(NSLocalizedString("Pin to Top", comment: ""), systemImage: "pin")
                }
            }
        }

        Button {
            launch()
        } label: {
            Label(NSLocalizedString("Launch", comment: ""), systemImage: "command")
        }

        if app.isUser, !app.isAdvertisement, app.hasPersistedAssets, !app.isInjected {
            Button {
                appList.reinjectSingle(app)
            } label: {
                Label(NSLocalizedString("Re-inject Saved PlugIns", comment: ""), systemImage: "arrow.triangle.2.circlepath")
            }
        }

        if AppListModel.hasTrollStore && app.isAllowedToAttachOrDetach {
            if app.isDetached {
                Button {
                    do {
                        try InjectorV3(app.url).setMetadataDetached(false)
                        app.reload()
                        appList.isRebuildNeeded = true
                    } catch { DDLogError("\(error)", ddlog: InjectorV3.main.logger) }
                } label: {
                    Label(NSLocalizedString("Unlock Version", comment: ""), systemImage: "lock.open")
                }
            } else {
                Button {
                    do {
                        try InjectorV3(app.url).setMetadataDetached(true)
                        app.reload()
                        appList.isRebuildNeeded = true
                    } catch { DDLogError("\(error)", ddlog: InjectorV3.main.logger) }
                } label: {
                    Label(NSLocalizedString("Lock Version", comment: ""), systemImage: "lock")
                }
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

    @ViewBuilder
    var cellContextMenuWrapper: some View {
        if #available(iOS 16, *) {
            // iOS 16
            cellContextMenu
        } else {
            if #available(iOS 15, *) { }
            else {
                // iOS 14
                cellContextMenu
            }
        }
    }

    @ViewBuilder
    var cellBackground: some View {
        if #available(iOS 15, *) {
            if #available(iOS 16, *) { }
            else {
                // iOS 15
                Color.clear
                    .contextMenu {
                        if !appList.isSelectorMode {
                            cellContextMenu
                        }
                    }
                    .id(app.isDetached)
            }
        }
    }

    private func launch() {
        LSApplicationWorkspace.default().openApplication(withBundleID: app.bid)
    }

    var isFilzaInstalled: Bool { appList.isFilzaInstalled }

    private func openInFilza() {
        appList.openInFilza(app.url)
    }
}

/// 磨砂玻璃行背景。List 的分割线和底色都在 UIKit 层，配合 `separatorStyle = .none`
/// 与透明 tableView 背景，卡片就会透出底下的渐变。
struct GlassRowBackground: UIViewRepresentable {
    var style: UIBlurEffect.Style = .systemThinMaterial

    func makeUIView(context: Context) -> UIVisualEffectView {
        let view = UIVisualEffectView(effect: UIBlurEffect(style: style))
        view.clipsToBounds = true
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIVisualEffectView, context: Context) {
        uiView.effect = UIBlurEffect(style: style)
    }
}

/// 列表底下的淡色渐变，让玻璃有东西可以「磨」。
struct GlassListBackdrop: View {
    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
            LinearGradient(
                colors: [
                    Color.accentColor.opacity(0.12),
                    Color.accentColor.opacity(0.03),
                    Color.clear,
                ],
                startPoint: .topLeading,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}

/// iOS 16 起 List 自己画底色，需要显式关掉才能露出渐变。
struct GlassScrollBackgroundModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 16, *) {
            content.scrollContentBackground(.hidden)
        } else {
            content
        }
    }
}
