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

    @Published var isOkToEnableAll = false
    @Published var isOkToDisableAll = false

    @Published var processingPlugIn: InjectedPlugIn?

    private static let injectionModeKey = "PlugInListInjectionMode"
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

        performFilter()
        resolveHosts()
    }

    /// Resolving a host reads the main binary's load commands and the stored host
    /// preferences, so it runs once per plug-in in the background. Until it finishes
    /// the list shows everything instead of flashing empty.
    private func resolveHosts() {
        let token = UUID()
        resolveToken = token
        let appURL = app.url
        let appID = app.bid
        let names = injectedPlugIns.map { $0.url.lastPathComponent }

        DispatchQueue.global(qos: .utility).async {
            var result: [String: PlugInInjectionStatus] = [:]
            for name in names {
                result[name] = PlugInHostResolver.resolve(appURL: appURL, appID: appID, plugInName: name)
            }
            DispatchQueue.main.async {
                guard self.resolveToken == token else { return }
                self.hostStatuses = result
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
            filteredPlugIns = filteredPlugIns.filter { plugIn in
                guard let status = hostStatuses[plugIn.url.lastPathComponent] else { return true }
                return status.isManualHost
            }
        case .standard:
            filteredPlugIns = filteredPlugIns.filter { plugIn in
                guard let status = hostStatuses[plugIn.url.lastPathComponent] else { return true }
                return !status.isManualHost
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
