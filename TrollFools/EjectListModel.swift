//
//  EjectListModel.swift
//  TrollFools
//
//  Created by 82Flex on 2024/10/30.
//

import Combine
import SwiftUI

final class EjectListModel: ObservableObject {
    let app: App
    private(set) var injectedPlugIns: [InjectedPlugIn] = []

    @Published var filter = FilterOptions()
    @Published var filteredPlugIns: [InjectedPlugIn] = []
    /// file name -> host resolution, filled in off the main thread right after `reload()`.
    @Published private(set) var hostStatuses: [String: PlugInInjectionStatus] = [:]
    /// True while the host resolution pass is still running, so the list can say
    /// "identifying" instead of flashing "no plug-ins" in advanced mode.
    @Published private(set) var isResolvingHosts = false

    @Published var isOkToEnableAll = false
    @Published var isOkToDisableAll = false

    @Published var processingPlugIn: InjectedPlugIn?

    /// Bumped so the v1 value (which defaulted to "all") does not override the new default.
    private static let injectionModeKey = "PlugInListInjectionModeV2"
    private var cancellables = Set<AnyCancellable>()
    private var resolveToken = UUID()

    init(_ app: App) {
        self.app = app

        if let raw = UserDefaults.standard.string(forKey: Self.injectionModeKey),
           let mode = PlugInInjectionMode(rawValue: raw)
        {
            filter.injectionMode = mode
        }

        reload()

        $filter
            .throttle(for: 0.5, scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] filter in
                UserDefaults.standard.set(filter.injectionMode.rawValue, forKey: Self.injectionModeKey)
                self?.performFilter()
            }
            .store(in: &cancellables)
    }

    func reload() {
        var plugIns = [InjectedPlugIn]()
        plugIns += InjectorV3.main.injectedAssetURLsInBundle(app.url)
            .map { InjectedPlugIn(url: $0, isEnabled: true) }

        let enabledNames = plugIns.map { $0.url.lastPathComponent }
        plugIns += InjectorV3.main.persistedAssetURLs(bid: app.bid)
            .filter { !enabledNames.contains($0.lastPathComponent) }
            .map { InjectedPlugIn(url: $0, isEnabled: false) }

        injectedPlugIns = plugIns
            .sorted { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending }

        resolveHosts()
        performFilter()
    }

    /// Resolving a host reads the main binary's load commands and the stored host
    /// preferences, so it runs once per plug-in in the background. Until it finishes
    /// the list shows nothing in advanced mode, rather than flashing everything.
    private func resolveHosts() {
        let token = UUID()
        resolveToken = token
        let appURL = app.url
        let appID = app.bid
        let names = injectedPlugIns.map { $0.url.lastPathComponent }

        hostStatuses = [:]
        isResolvingHosts = !names.isEmpty
        guard !names.isEmpty else { return }

        DispatchQueue.global(qos: .utility).async {
            var result: [String: PlugInInjectionStatus] = [:]
            for name in names {
                result[name] = PlugInHostResolver.resolve(appURL: appURL, appID: appID, plugInName: name)
            }
            DispatchQueue.main.async {
                guard self.resolveToken == token else { return }
                self.hostStatuses = result
                self.isResolvingHosts = false
                self.performFilter()
            }
        }
    }

    func performFilter() {
        var filteredPlugIns = injectedPlugIns

        if !filter.searchKeyword.isEmpty {
            filteredPlugIns = filteredPlugIns.filter {
                $0.url.lastPathComponent.localizedCaseInsensitiveContains(filter.searchKeyword)
            }
        }

        switch filter.injectionMode {
        case .all:
            break
        case .advanced:
            // 「高级注入」只认手动指定宿主的那批；注入器自己回落到框架的算默认。
            // 宿主还没解析完的插件先不显示，免得全量刷一遍再收缩。
            filteredPlugIns = filteredPlugIns.filter { plugIn in
                guard let status = hostStatuses[plugIn.url.lastPathComponent] else { return false }
                return status.isManualHost
            }
        }

        self.filteredPlugIns = filteredPlugIns
        isOkToEnableAll = filteredPlugIns.contains { !$0.isEnabled }
        isOkToDisableAll = filteredPlugIns.contains { $0.isEnabled }
    }

    func togglePlugIn(_ plugIn: InjectedPlugIn, isEnabled: Bool) {
        guard plugIn.isEnabled != isEnabled else {
            return
        }
        processingPlugIn = plugIn
    }

    // MARK: - Grouping

    var enabledPlugIns: [InjectedPlugIn] {
        filteredPlugIns.filter(\.isEnabled)
    }

    var disabledPlugIns: [InjectedPlugIn] {
        filteredPlugIns.filter { !$0.isEnabled }
    }
}
