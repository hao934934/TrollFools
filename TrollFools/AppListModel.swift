//
//  AppListModel.swift
//  TrollFools
//
//  Created by 82Flex on 2024/10/30.
//

import CocoaLumberjackSwift
import notify
import Combine
import Foundation
import OrderedCollections
import SwiftUI

// MARK: - Pinned Apps Store

/// Persists the user's pinned (favourited) applications.
/// Only bundle identifiers are stored, in pin order (first pinned first).
final class PinnedAppsStore: ObservableObject {
    static let shared = PinnedAppsStore()

    private static let storageKey = "PinnedAppIdentifiers"

    @Published private(set) var identifiers: [String]

    private init() {
        identifiers = Self.loadFromDisk()
    }

    private static func loadFromDisk() -> [String] {
        guard let raw = UserDefaults.standard.string(forKey: storageKey), !raw.isEmpty else {
            return []
        }
        return raw
            .components(separatedBy: "\n")
            .filter { !$0.isEmpty }
    }

    func isPinned(_ bid: String) -> Bool {
        identifiers.contains(bid)
    }

    /// Toggles the pinned state and returns whether the app is pinned afterwards.
    @discardableResult
    func toggle(_ bid: String) -> Bool {
        if let index = identifiers.firstIndex(of: bid) {
            identifiers.remove(at: index)
            persist()
            return false
        }
        identifiers.append(bid)
        persist()
        return true
    }

    func remove(_ bid: String) {
        guard let index = identifiers.firstIndex(of: bid) else { return }
        identifiers.remove(at: index)
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(identifiers.joined(separator: "\n"), forKey: Self.storageKey)
    }
}

// MARK: - Disabled Plug-Ins Store

/// Remembers plug-ins the user switched off from the plug-in list.
///
/// A disabled plug-in keeps its copy under `PersistentPlugins/<bundle-id>/`,
/// because switching it off only detaches it from the host app. Without this
/// record the automatic re-injection would silently switch it back on the next
/// time the host app gets updated.
///
/// The record is a marker file shipped next to the plug-in itself: switching off
/// `Foo.dylib` drops an empty `Foo.dylib.disabled` beside it. Living on disk means
/// it survives a TrollFools reinstall (UserDefaults does not) and it can never
/// drift away from the plug-in it describes.
final class DisabledPlugInsStore {
    static let shared = DisabledPlugInsStore()

    private static let markerSuffix = ".disabled"
    private static let legacyStorageKey = "DisabledPlugInNamesByApp"

    private let lock = NSLock()

    private init() {
        migrateLegacyRecordsIfNeeded()
    }

    // MARK: - Reads

    func isDisabled(bid: String, name: String) -> Bool {
        FileManager.default.fileExists(atPath: markerURL(bid: bid, name: name).path)
    }

    func disabledNames(bid: String) -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return disabledNamesLocked(bid: bid)
    }

    // MARK: - Writes

    func setDisabled(_ disabled: Bool, bid: String, names: [String]) {
        guard !names.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }

        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: directoryURL(bid: bid), withIntermediateDirectories: true)

        for name in names {
            let url = markerURL(bid: bid, name: name)
            if disabled {
                if !fileManager.fileExists(atPath: url.path) {
                    fileManager.createFile(atPath: url.path, contents: Data())
                }
            } else {
                try? fileManager.removeItem(at: url)
            }
        }
    }

    func removeAll(bid: String) {
        lock.lock()
        defer { lock.unlock() }

        for name in disabledNamesLocked(bid: bid) {
            try? FileManager.default.removeItem(at: markerURL(bid: bid, name: name))
        }
    }

    // MARK: - Helpers

    private func directoryURL(bid: String) -> URL {
        InjectorV3.persistentPlugInsRootURL.appendingPathComponent(bid, isDirectory: true)
    }

    private func markerURL(bid: String, name: String) -> URL {
        directoryURL(bid: bid).appendingPathComponent(name + Self.markerSuffix)
    }

    /// Must be called with `lock` held.
    private func disabledNamesLocked(bid: String) -> Set<String> {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directoryURL(bid: bid).path) else {
            return []
        }
        return Set(names
            .filter { $0.hasSuffix(Self.markerSuffix) }
            .map { String($0.dropLast(Self.markerSuffix.count)) })
    }

    /// Earlier builds kept the list in `UserDefaults`, which is wiped when TrollFools
    /// is reinstalled. Move those records to marker files once, then drop the old key.
    private func migrateLegacyRecordsIfNeeded() {
        guard let data = UserDefaults.standard.data(forKey: Self.legacyStorageKey),
              let raw = try? JSONDecoder().decode([String: [String]].self, from: data)
        else {
            return
        }

        for (bid, names) in raw {
            setDisabled(true, bid: bid, names: names)
        }

        UserDefaults.standard.removeObject(forKey: Self.legacyStorageKey)
    }
}

final class AppListModel: ObservableObject {
    enum Scope: Int, CaseIterable {
        case all
        case injected
        case unmodified

        /// Whether the scope narrows the list down by plug-in state.
        var filtersByPlugInState: Bool { self != .all }

        var localizedShortName: String {
            switch self {
            case .all:
                NSLocalizedString("All", comment: "")
            case .injected:
                NSLocalizedString("Injected", comment: "")
            case .unmodified:
                NSLocalizedString("Uninjected", comment: "")
            }
        }

        var localizedName: String {
            switch self {
            case .all:
                NSLocalizedString("All Applications", comment: "")
            case .injected:
                NSLocalizedString("Injected Applications", comment: "")
            case .unmodified:
                NSLocalizedString("Uninjected Applications", comment: "")
            }
        }
    }

    /// Section key of the pinned group. It is excluded from the alphabetical index.
    static let pinnedSectionKey = "★"

    static let isLegacyDevice: Bool = { UIScreen.main.fixedCoordinateSpace.bounds.height <= 736.0 }()
    static let hasTrollStore: Bool = { LSApplicationProxy(forIdentifier: "com.opa334.TrollStore") != nil }()
    private var _allApplications: [App] = []

    let selectorURL: URL?
    var isSelectorMode: Bool { selectorURL != nil }

    @Published var filter = FilterOptions()
    @Published var activeScope: Scope = .all
    @Published var activeScopeApps: OrderedDictionary<String, [App]> = [:]

    @Published var unsupportedCount: Int = 0

    lazy var isFilzaInstalled: Bool = {
        if let filzaURL {
            UIApplication.shared.canOpenURL(filzaURL)
        } else {
            false
        }
    }()
    private let filzaURL = URL(string: "filza://view")

    @Published var isRebuildNeeded: Bool = false

    // MARK: - Automatic Re-injection

    /// UserDefaults key controlling whether persisted plug-ins are re-applied automatically.
    static let autoReinjectDefaultsKey = "AutoReinjectPersistedPlugIns"

    /// Whether persisted plug-ins are automatically re-injected when their host app is no longer patched.
    var isAutoReinjectEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.autoReinjectDefaultsKey) as? Bool ?? true
    }

    @Published var isReinjecting: Bool = false
    @Published var reinjectTotal: Int = 0
    @Published var reinjectSummary: String?
    /// Name of the app currently being re-injected, shown in the progress row.
    @Published var reinjectCurrentName: String?
    /// Number of apps whose persisted plug-ins are waiting to be re-applied.
    @Published var pendingReinjectCount: Int = 0

    private var isAutoReinjectScheduled = false
    private var reinjectFailedIdentifiers: Set<String> = []

    private let applicationChanged = PassthroughSubject<Void, Never>()
    private var cancellables = Set<AnyCancellable>()
    private var darwinNotifyToken: Int32 = NOTIFY_TOKEN_INVALID

    init(selectorURL: URL? = nil) {
        self.selectorURL = selectorURL
        reload()

        Publishers.CombineLatest(
            $filter,
            $activeScope
        )
        .throttle(for: 0.5, scheduler: DispatchQueue.main, latest: true)
        .sink { [weak self] _ in
            self?.performFilter()
        }
        .store(in: &cancellables)

        // Regroup whenever the pinned list changes. @Published fires during willSet,
        // so hop to the next runloop tick to make sure the new value is readable.
        PinnedAppsStore.shared.$identifiers
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.performFilter()
            }
            .store(in: &cancellables)

        applicationChanged
            .throttle(for: 0.5, scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in
                self?.reload()
            }
            .store(in: &cancellables)

        // Uses notify_register_dispatch instead of CFNotificationCenterAddObserver to avoid
        // Unmanaged pointer management. Unlike CFNotificationCenterAddObserver with .coalesce,
        // notify_register_dispatch may deliver queued notifications individually upon app resume,
        // but the .throttle(for: 0.5, ...) on applicationChanged already coalesces rapid bursts.
        notify_register_dispatch("com.apple.LaunchServices.ApplicationsChanged", &darwinNotifyToken, .main) { [weak self] _ in
            self?.applicationChanged.send()
        }

        // `ApplicationsChanged` is not guaranteed to reach an app sitting in the
        // background, so rescan every time the UI comes back to the foreground.
        // Rebuilding the whole list here (hundreds of bundles, several reads each)
        // made the app feel sluggish; only the entries that carry backups need
        // their patch state recomputed.
        NotificationCenter.default
            .publisher(for: UIApplication.willEnterForegroundNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self._allApplications.filter { $0.hasPersistedAssets }.forEach { $0.reload() }
                self.refreshPendingReinjectCount()
                self.scheduleAutoReinject()
            }
            .store(in: &cancellables)

        scheduleAutoReinject()
    }

    deinit {
        if darwinNotifyToken != NOTIFY_TOKEN_INVALID {
            notify_cancel(darwinNotifyToken)
        }
    }

    func reload() {
        let allApplications = Self.fetchApplications(&unsupportedCount)
        allApplications.forEach { $0.appList = self }
        _allApplications = allApplications
        performFilter()
        refreshPendingReinjectCount()
        scheduleAutoReinject()
    }

    func performFilter() {
        var filteredApplications = _allApplications

        if !filter.searchKeyword.isEmpty {
            filteredApplications = filteredApplications.filter {
                $0.name.localizedCaseInsensitiveContains(filter.searchKeyword) || $0.bid.localizedCaseInsensitiveContains(filter.searchKeyword) ||
                    (
                        $0.latinName.localizedCaseInsensitiveContains(
                            filter.searchKeyword
                                .components(separatedBy: .whitespaces).joined()
                        )
                    )
            }
        }

        switch activeScope {
        case .all:
            activeScopeApps = groupedAppList(filteredApplications)
        case .injected:
            activeScopeApps = groupedAppList(filteredApplications.filter { $0.isInjected || $0.hasPersistedAssets })
        case .unmodified:
            activeScopeApps = groupedAppList(filteredApplications.filter { !$0.isInjected && !$0.hasPersistedAssets })
        }
    }

    // MARK: - Automatic Re-injection

    /// Apps whose persisted plug-ins are still on disk, but whose bundle is no longer patched.
    func applicationsAwaitingReinject(includeFailed: Bool = false) -> [App] {
        _allApplications.filter { app in
            app.isUser &&
                !app.isAdvertisement &&
                app.hasPersistedAssets &&
                !app.isInjected &&
                (includeFailed || !reinjectFailedIdentifiers.contains(app.bid)) &&
                !enabledPersistedAssetURLs(for: app).isEmpty
        }
    }

    /// Persisted plug-ins of the app that the user has not switched off.
    private func enabledPersistedAssetURLs(for app: App) -> [URL] {
        let allURLs = InjectorV3.main.persistedAssetURLs(bid: app.bid)
        let disabled = DisabledPlugInsStore.shared.disabledNames(bid: app.bid)
        guard !disabled.isEmpty else { return allURLs }
        return allURLs.filter { !disabled.contains($0.lastPathComponent) }
    }

    /// Debounces the automatic pass so the list can render first.
    func scheduleAutoReinject() {
        guard !isAutoReinjectScheduled else { return }
        isAutoReinjectScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.isAutoReinjectScheduled = false
            self?.autoReinjectIfNeeded()
        }
    }

    /// Re-applies persisted plug-ins to apps that lost their patch, usually after an App Store update.
    func autoReinjectIfNeeded() {
        // TrollFools installed via TrollStore runs as `mobile`, so `isPrivileged` is false even
        // though root-owned helper spawns still work. Only bail out when neither path is available.
        guard !isSelectorMode,
              isAutoReinjectEnabled,
              !isReinjecting,
              InjectorV3.main.isPrivileged || Self.hasTrollStore
        else {
            DDLogInfo(
                "Auto re-inject skipped: selector=\(isSelectorMode) enabled=\(isAutoReinjectEnabled) running=\(isReinjecting) privileged=\(InjectorV3.main.isPrivileged) trollStore=\(Self.hasTrollStore)",
                ddlog: InjectorV3.main.logger
            )
            return
        }

        let targets = applicationsAwaitingReinject()
        guard !targets.isEmpty else {
            let withBackups = _allApplications.filter { $0.hasPersistedAssets }
            DDLogInfo(
                "Auto re-inject: nothing to do. \(withBackups.count) app(s) have backups: \(withBackups.map { "\($0.name)(\($0.isInjected ? "injected" : "detached"))" })",
                ddlog: InjectorV3.main.logger
            )
            return
        }

        DDLogInfo("Auto re-inject: \(targets.count) app(s) — \(targets.map { $0.name })", ddlog: InjectorV3.main.logger)

        reinject(targets)
    }

    /// Joins app names into a short, readable list.
    private static func nameList(_ names: [String], limit: Int = 3) -> String {
        guard !names.isEmpty else { return "" }
        if names.count <= limit {
            return names.joined(separator: ", ")
        }
        let head = names.prefix(limit).joined(separator: ", ")
        return head + String(
            format: NSLocalizedString(" and %d more", comment: ""),
            names.count - limit
        )
    }

    /// Recomputes the number of apps awaiting re-injection so the UI can surface them.
    func refreshPendingReinjectCount() {
        pendingReinjectCount = applicationsAwaitingReinject(includeFailed: true).count
    }

    /// Runs a user-initiated pass, clearing previous failures so they get another chance.
    func performManualReinject() {
        reinjectFailedIdentifiers.removeAll()
        let targets = applicationsAwaitingReinject(includeFailed: true)
        guard !targets.isEmpty else { return }
        reinject(targets)
    }

    /// Re-applies the persisted plug-ins of a single app, used by the per-app context menu.
    func reinjectSingle(_ app: App) {
        reinjectFailedIdentifiers.remove(app.bid)
        reinject([app])
    }

    /// Same as `reinjectSingle`, but honours the preset host instead of the automatic one.
    ///
    /// "Preset" means the host recorded for this plug-in last time; when there is no record
    /// yet, it falls back to the ProtobufLite family as soon as the bundle carries one,
    /// which matches the default the host picker shows.
    func reinjectSingleWithPresetHost(_ app: App) {
        reinjectFailedIdentifiers.remove(app.bid)
        reinject([app], presetHosts: true)
    }

    /// Resolves the host every plug-in should land on when the preset strategy is used.
    private static func presetHostPreferences(for app: App, assetURLs: [URL]) -> [String: InjectorV3.HostPreference] {
        let stored = InjectorV3.storedHostPreferences(bid: app.bid)
        let hosts = Set(InjectorV3.availableDependencyHostNames(in: app.url))
        let carriesLiteHost = hosts.contains("ProtobufLite3.framework") || hosts.contains("ProtobufLite.framework")
        let fallback: InjectorV3.HostPreference = carriesLiteHost ? .liteFamily : .standard

        var preferences = [String: InjectorV3.HostPreference]()
        for url in assetURLs {
            let name = url.lastPathComponent
            preferences[name] = stored[name] ?? fallback
        }
        return preferences
    }

    /// Re-injects the persisted assets of the given apps on a background queue.
    func reinject(_ apps: [App], presetHosts: Bool = false) {
        guard !apps.isEmpty, !isReinjecting else { return }

        isReinjecting = true
        reinjectTotal = apps.count
        reinjectSummary = nil

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }

            var succeeded = 0
            var failed = 0
            var succeededNames: [String] = []
            var failedNames: [String] = []
            var firstError: String?

            for app in apps {
                let assetURLs = self.enabledPersistedAssetURLs(for: app)
                guard !assetURLs.isEmpty else {
                    DDLogInfo("Auto re-inject: skipped \(app.bid), every plug-in is switched off", ddlog: InjectorV3.main.logger)
                    continue
                }

                DispatchQueue.main.async { self.reinjectCurrentName = app.name }

                do {
                    let injector = try InjectorV3(app.url)
                    if injector.appID.isEmpty { injector.appID = app.bid }
                    if injector.teamID.isEmpty { injector.teamID = app.teamID }

                    // Patching an already patched bundle signs the Mach-Os a second
                    // time, which can leave them failing to load, so detach first.
                    //
                    // Only do it when the bundle really carries our patch, and only
                    // for the plug-ins we are about to re-apply. `ejectAll` enumerates
                    // every dylib under Frameworks/ and treats the app's own libraries
                    // as plug-ins: it used to throw on the first one it could not find
                    // a backup for, which made the whole pass fail silently.
                    if InjectorV3.main.checkIsInjectedAppBundle(app.url) {
                        let frameworksURL = app.url.appendingPathComponent("Frameworks", isDirectory: true)
                        let inBundleURLs = assetURLs.map {
                            frameworksURL.appendingPathComponent($0.lastPathComponent)
                        }
                        try? injector.eject(inBundleURLs, shouldDesist: false)
                    }

                    if presetHosts {
                        try injector.inject(
                            assetURLs,
                            shouldPersist: true,
                            hostPreferences: Self.presetHostPreferences(for: app, assetURLs: assetURLs)
                        )
                    } else {
                        try injector.inject(assetURLs, shouldPersist: true)
                    }
                    succeeded += 1
                    succeededNames.append(app.name)
                } catch {
                    DDLogError("Auto re-inject failed for \(app.bid): \(error)", ddlog: InjectorV3.main.logger)
                    failed += 1
                    failedNames.append(app.name)
                    if firstError == nil {
                        firstError = "\(app.name): \(error.localizedDescription)"
                    }
                    DispatchQueue.main.async {
                        self.reinjectFailedIdentifiers.insert(app.bid)
                    }
                }

                DispatchQueue.main.async { app.reload() }
            }

            DispatchQueue.main.async {
                self.isReinjecting = false
                self.reinjectCurrentName = nil

                if succeeded > 0 {
                    self.reinjectSummary = String(
                        format: NSLocalizedString("Re-injected: %@", comment: ""),
                        Self.nameList(succeededNames)
                    )
                }

                if failed > 0 {
                    var summary = String(
                        format: NSLocalizedString("Failed to re-inject %d application(s). Check the log for details.", comment: ""),
                        failed
                    )
                    if !failedNames.isEmpty {
                        summary = String(
                            format: NSLocalizedString("Failed to re-inject: %@", comment: ""),
                            Self.nameList(failedNames)
                        )
                    }
                    if let firstError {
                        summary += "\n" + firstError
                    }
                    self.reinjectSummary = summary
                }

                if self.reinjectSummary != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
                        self?.reinjectSummary = nil
                    }
                }

                self.reload()
            }
        }
    }

    private static func fetchApplications(_ unsupportedCount: inout Int) -> [App] {
        let allApps: [App] = LSApplicationWorkspace.default()
            .allApplications()
            .compactMap { proxy in
                guard let id = proxy.applicationIdentifier(),
                      let url = proxy.bundleURL(),
                      let teamID = proxy.teamID(),
                      let appType = proxy.applicationType(),
                      let localizedName = proxy.localizedName()
                else {
                    return nil
                }

                guard !id.hasPrefix("wiki.qaq.") && !id.hasPrefix("com.82flex.") && !id.hasPrefix("ch.xxtou.") else {
                    return nil
                }

                let shortVersionString: String? = proxy.shortVersionString()
                let app = App(
                    bid: id,
                    name: localizedName,
                    type: appType,
                    teamID: teamID,
                    url: url,
                    version: shortVersionString
                )

                if app.isUser && app.isFromApple {
                    return nil
                }

                guard app.isRemovable else {
                    return nil
                }

                return app
            }

        let filteredApps = allApps
            .filter { $0.isSystem || InjectorV3.main.checkIsEligibleAppBundle($0.url) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        unsupportedCount = allApps.count - filteredApps.count

        return filteredApps
    }
}

extension AppListModel {
    func openInFilza(_ url: URL) {
        guard let filzaURL else {
            return
        }

        let fileURL: URL
        if #available(iOS 16, *) {
            fileURL = filzaURL.appending(path: url.path)
        } else {
            fileURL = URL(string: filzaURL.absoluteString + (url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""))!
        }

        UIApplication.shared.open(fileURL)
    }

    func rebuildIconCache() {
        // Sadly, we can't call `trollstorehelper` directly because only TrollStore can launch it without error.
        DispatchQueue.global(qos: .userInitiated).async {
            LSApplicationWorkspace.default().openApplication(withBundleID: "com.opa334.TrollStore")
        }
    }
}

extension AppListModel {
    static let allowedCharacters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ#"
    private static let allowedCharacterSet = CharacterSet(charactersIn: allowedCharacters)

    private func groupedAppList(_ apps: [App]) -> OrderedDictionary<String, [App]> {
        var groupedApps = OrderedDictionary<String, [App]>()

        // Hoist pinned apps into their own group, keeping the user-defined order,
        // and keep them out of the alphabetical sections below.
        let pinnedIdentifiers = PinnedAppsStore.shared.identifiers
        var pinnedSet = Set<String>()

        if !pinnedIdentifiers.isEmpty {
            var pinnedOrder: [String: Int] = [:]
            for (offset, bid) in pinnedIdentifiers.enumerated() where pinnedOrder[bid] == nil {
                pinnedOrder[bid] = offset
            }

            let pinnedApps = apps
                .filter { pinnedOrder[$0.bid] != nil }
                .sorted { (pinnedOrder[$0.bid] ?? Int.max) < (pinnedOrder[$1.bid] ?? Int.max) }

            if !pinnedApps.isEmpty {
                groupedApps[Self.pinnedSectionKey] = pinnedApps
                pinnedSet = Set(pinnedApps.map(\.bid))
            }
        }

        for app in apps where !pinnedSet.contains(app.bid) {
            var key = app.name
                .trimmingCharacters(in: .controlCharacters)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .applyingTransform(.stripCombiningMarks, reverse: false)?
                .applyingTransform(.toLatin, reverse: false)?
                .applyingTransform(.stripDiacritics, reverse: false)?
                .prefix(1).uppercased() ?? "#"

            if let scalar = UnicodeScalar(key) {
                if !Self.allowedCharacterSet.contains(scalar) {
                    key = "#"
                }
            } else {
                key = "#"
            }

            if groupedApps[key] == nil {
                groupedApps[key] = []
            }

            groupedApps[key]?.append(app)
        }

        groupedApps.sort { app1, app2 in
            if app1.key == Self.pinnedSectionKey { return app2.key != Self.pinnedSectionKey }
            if app2.key == Self.pinnedSectionKey { return false }
            if let c1 = app1.key.first,
               let c2 = app2.key.first,
               let idx1 = Self.allowedCharacters.firstIndex(of: c1),
               let idx2 = Self.allowedCharacters.firstIndex(of: c2)
            {
                return idx1 < idx2
            }
            return app1.key < app2.key
        }

        return groupedApps
    }
}
