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

/// 磨砂玻璃行卡片。玻璃只做一层很薄的透感，底下仍压着分组卡片的底色，
/// 所以看起来还是白色卡片，只是没有分割线、边缘更柔和。
struct GlassRowBackground: UIViewRepresentable {
    var style: UIBlurEffect.Style = .systemThinMaterial
    var baseColor: UIColor = .secondarySystemGroupedBackground
    var baseAlpha: CGFloat = 0.88

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.clipsToBounds = true
        container.isUserInteractionEnabled = false
        container.backgroundColor = baseColor.withAlphaComponent(baseAlpha)

        let blur = UIVisualEffectView(effect: UIBlurEffect(style: style))
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.isUserInteractionEnabled = false
        container.addSubview(blur)
        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            blur.topAnchor.constraint(equalTo: container.topAnchor),
            blur.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        uiView.backgroundColor = baseColor.withAlphaComponent(baseAlpha)
        (uiView.subviews.first as? UIVisualEffectView)?.effect = UIBlurEffect(style: style)
    }
}
