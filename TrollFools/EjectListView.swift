//
//  EjectListView.swift
//  TrollFools
//
//  Created by Lessica on 2024/7/20.
//

import CocoaLumberjackSwift
import SwiftUI
import SwiftUIIntrospect
import ZIPFoundation

struct EjectListView: View {
    @StateObject var searchViewModel = AppListSearchModel()
    @StateObject var ejectList: EjectListModel

    @State var quickLookExport: URL?
    @State var isEnablingAll = false
    @State var isDisablingAll = false
    @State var isDeletingAll = false
    @State var isTogglingPlugIn = false
    @State var isExportingAll = false
    @State var isErrorOccurred = false
    @State var lastError: Error?

    @State var isWarningPresented = false

    /// The "inactive" group starts collapsed so the injected plug-ins stay in sight.
    @State var isDisabledSectionExpanded = false

    @StateObject var viewControllerHost = ViewControllerHost()

    @AppStorage var useWeakReference: Bool
    @AppStorage var preferMainExecutable: Bool
    @AppStorage var useFrameworkEnumerationFallback: Bool
    @AppStorage var injectStrategy: InjectorV3.Strategy

    var shouldShowActions: Bool {
        // 按全量插件判断：默认只看高级注入时，列表可能一条都不剩，
        // 但「全部启用 / 全部禁用 / 全部卸载」仍然要能用。
        !ejectList.filter.isSearching && !ejectList.injectedPlugIns.isEmpty
    }

    var shouldDisableActions: Bool {
        isEnablingAll || isDisablingAll || isDeletingAll || isTogglingPlugIn
    }

    /// Distinguishes "this app has no plug-ins" from "the filter hides all of them".
    private var listHeaderText: String {
        if !ejectList.enabledPlugIns.isEmpty {
            return NSLocalizedString("Injected Plug-Ins", comment: "")
        }
        if ejectList.isResolvingHosts, ejectList.filter.injectionMode == .advanced {
            return "正在识别注入方式…"
        }
        if ejectList.filter.isFiltering, !ejectList.injectedPlugIns.isEmpty {
            if ejectList.filter.injectionMode == .advanced, ejectList.filter.searchKeyword.isEmpty {
                return "没有高级注入的插件"
            }
            return "没有符合筛选的插件"
        }
        return NSLocalizedString("No Injected Plug-Ins", comment: "")
    }

    private var hiddenPlugInCount: Int? {
        guard ejectList.filter.injectionMode == .advanced,
              !ejectList.isResolvingHosts,
              !ejectList.injectedPlugIns.isEmpty
        else { return nil }
        let hidden = ejectList.injectedPlugIns.count - ejectList.filteredPlugIns.count
        return hidden > 0 ? hidden : nil
    }

    @ViewBuilder
    private var listFooter: some View {
        if let hidden = hiddenPlugInCount {
            Button {
                ejectList.filter.injectionMode = .all
            } label: {
                Text(String(format: "已隐藏 %d 个自动注入的插件，点此显示。", hidden))
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        } else {
            paddedHeaderFooterText(NSLocalizedString("After the app upgrade, any injected plugins will be disabled. You will need to manually re-enable them.", comment: ""))
        }
    }

    init(_ app: App) {
        _ejectList = StateObject(wrappedValue: EjectListModel(app))
        _useWeakReference = AppStorage(wrappedValue: true, "UseWeakReference-\(app.bid)")
        _preferMainExecutable = AppStorage(wrappedValue: false, "PreferMainExecutable-\(app.bid)")
        _useFrameworkEnumerationFallback = AppStorage(wrappedValue: true, "UseFrameworkEnumerationFallback-\(app.bid)")
        _injectStrategy = AppStorage(wrappedValue: .lexicographic, "InjectStrategy-\(app.bid)")
    }

    var body: some View {
        if #available(iOS 15, *) {
            content
                .alert(NSLocalizedString("Eject All", comment: ""), isPresented: $isWarningPresented) {
                    Button(role: .destructive) {
                        deleteAll(shouldDesist: true)
                    } label: {
                        Text(NSLocalizedString("Confirm", comment: ""))
                    }
                    Button(role: .cancel) {
                        isWarningPresented = false
                    } label: {
                        Text(NSLocalizedString("Cancel", comment: ""))
                    }
                } message: {
                    Text(NSLocalizedString("Are you sure you want to eject all plug-ins? This action cannot be undone.", comment: ""))
                }
        } else {
            content
        }
    }

    var content: some View {
        refreshableListView
            .toolbar { toolbarContent }
            .animation(.easeOut, value: isExportingAll)
            .quickLookPreview($quickLookExport)
    }

    @ViewBuilder
    var refreshableListView: some View {
        if #available(iOS 15, *) {
            searchableListView
                .refreshable {
                    ejectList.reload()
                }
        } else {
            searchableListView
                .introspect(.list, on: .iOS(.v14)) { tableView in
                    tableView.separatorStyle = .none
                    tableView.backgroundColor = .clear
                    if tableView.refreshControl == nil {
                        tableView.refreshControl = {
                            let refreshControl = UIRefreshControl()
                            refreshControl.addAction(UIAction { action in
                                ejectList.reload()
                                if let control = action.sender as? UIRefreshControl {
                                    control.endRefreshing()
                                }
                            }, for: .valueChanged)
                            return refreshControl
                        }()
                    }
                }
        }
    }

    @ViewBuilder
    var searchableListView: some View {
        if #available(iOS 15, *) {
            ejectListView
                .onViewWillAppear { viewController in
                    viewControllerHost.viewController = viewController
                    DispatchQueue.main.async {
                        if let tableView = AppListView.listScrollView(in: viewController.view) as? UITableView {
                            tableView.separatorStyle = .none
                            tableView.backgroundColor = .clear
                        }
                    }
                }
                .searchable(
                    text: $ejectList.filter.searchKeyword,
                    placement: .automatic,
                    prompt: NSLocalizedString("Search…", comment: "")
                )
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
        } else {
            ejectListView
                .onReceive(searchViewModel.$searchKeyword) {
                    ejectList.filter.searchKeyword = $0
                }
                .introspect(.viewController, on: .iOS(.v14)) { viewController in
                    viewController.navigationItem.hidesSearchBarWhenScrolling = true
                    viewControllerHost.viewController = viewController
                    if searchViewModel.searchController == nil {
                        viewController.navigationItem.searchController = {
                            let searchController = UISearchController(searchResultsController: nil)
                            searchController.searchResultsUpdater = searchViewModel
                            searchController.obscuresBackgroundDuringPresentation = false
                            searchController.hidesNavigationBarDuringPresentation = true
                            searchController.searchBar.placeholder = NSLocalizedString("Search…", comment: "")
                            return searchController
                        }()
                        searchViewModel.searchController = viewController.navigationItem.searchController
                    }
                }
        }
    }

    var ejectListView: some View {
        List {
            progressSection
            statsSection
            enabledSection
            disabledSection
            actionsSection
        }
        .listStyle(.insetGrouped)
        .background(GlassListBackdrop())
        .modifier(GlassScrollBackgroundModifier())
        .navigationTitle(NSLocalizedString("Plug-Ins", comment: ""))
        .animation(.easeOut, value: combines(
            ejectList.filter,
            ejectList.isOkToEnableAll,
            ejectList.isOkToDisableAll,
            isEnablingAll,
            isDisablingAll,
            isDeletingAll
        ))
        .background(NavigationLink(isActive: $isErrorOccurred) {
            FailureView(
                title: NSLocalizedString("Error", comment: ""),
                error: lastError
            )
        } label: { })
        .onChange(of: ejectList.processingPlugIn) { plugIn in
            if let plugIn {
                togglePlugIn(plugIn)
            }
        }
    }

    @ViewBuilder
    private var progressSection: some View {
        if isTogglingPlugIn {
            Section {
                HStack(spacing: 12) {
                    ProgressView()

                    Text(NSLocalizedString("Applying changes…", comment: ""))
                        .font(.subheadline)
                        .foregroundColor(.secondary)

                    Spacer()
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder
    private var statsSection: some View {
        if !ejectList.injectedPlugIns.isEmpty {
            Section {
                pluginStatsCard
                    .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 2, trailing: 14))
                    .listRowBackground(Color.clear)
            }
        }
    }

    private var enabledSection: some View {
        Section {
            ForEach(ejectList.enabledPlugIns) {
                deletablePlugInCell($0)
            }
            .onDelete { offsets in
                deletePlugIns(offsets.map { ejectList.enabledPlugIns[$0] })
            }
        } header: {
            paddedHeaderFooterText(listHeaderText)
        } footer: {
            listFooter
        }
    }

    @ViewBuilder
    private var disabledSection: some View {
        if !ejectList.disabledPlugIns.isEmpty {
            Section {
                if isDisabledSectionExpanded || ejectList.filter.isSearching {
                    ForEach(ejectList.disabledPlugIns) {
                        deletablePlugInCell($0)
                    }
                    .onDelete { offsets in
                        deletePlugIns(offsets.map { ejectList.disabledPlugIns[$0] })
                    }
                }
            } header: {
                disabledSectionHeader
            }
        }
    }

    private var actionsSection: some View {
        Section {
            if shouldShowActions {
                actionButtonsRow
                    .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
                    .listRowBackground(Color.clear)
            }
        } footer: {
            if shouldShowActions && ejectList.app.isFromTroll {
                paddedHeaderFooterText(NSLocalizedString("Some plug-ins were not injected by TrollFools, please eject them with caution.", comment: ""))
            }
        }
    }

    private var advancedPlugInCount: Int {
        ejectList.injectedPlugIns.reduce(into: 0) { partial, plugIn in
            if ejectList.hostStatuses[plugIn.url.lastPathComponent]?.isManualHost == true {
                partial += 1
            }
        }
    }

    private var pluginStatsCard: some View {
        HStack(spacing: 0) {
            statItem(value: ejectList.injectedPlugIns.count,
                     caption: NSLocalizedString("Injected", comment: ""))

            statDivider

            statItem(value: advancedPlugInCount,
                     caption: NSLocalizedString("Advanced Injection", comment: ""))

            statDivider

            statItem(value: ejectList.enabledPlugIns.count,
                     caption: NSLocalizedString("Enabled", comment: ""))
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func statItem(value: Int, caption: String) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.system(size: 20, weight: .bold))
                .lineLimit(1)

            Text(caption)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var statDivider: some View {
        Rectangle()
            .fill(Color(.separator))
            .frame(width: 0.5, height: 26)
    }

    private func capsuleAction(
        _ title: String,
        systemImage: String,
        tint: Color,
        busy: Bool,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> AnyView {
        AnyView(Button(action: action) {
            HStack(spacing: 5) {
                if busy {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: tint))
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .semibold))
                }

                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundColor(enabled ? tint : tint.opacity(0.35))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tint.opacity(enabled ? 0.11 : 0.05))
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled))
    }

    /// 三个批量操作按钮单独成视图，留在 `List` 里会让类型检查超时。
    private var actionButtonsRow: some View {
        HStack(spacing: 8) {
            capsuleAction(
                NSLocalizedString("Enable All", comment: ""),
                systemImage: "square.stack.3d.up",
                tint: .accentColor,
                busy: isEnablingAll,
                enabled: !shouldDisableActions && ejectList.isOkToEnableAll
            ) {
                enableAll()
            }

            capsuleAction(
                NSLocalizedString("Disable All", comment: ""),
                systemImage: "square.stack.3d.up.slash",
                tint: Color(.secondaryLabel),
                busy: isDisablingAll,
                enabled: !shouldDisableActions && ejectList.isOkToDisableAll
            ) {
                disableAll()
            }

            capsuleAction(
                NSLocalizedString("Eject All", comment: ""),
                systemImage: "eject",
                tint: Color(.systemRed),
                busy: isDeletingAll,
                enabled: !shouldDisableActions
            ) {
                if #available(iOS 15, *) {
                    isWarningPresented = true
                } else {
                    deleteAll(shouldDesist: true)
                }
            }
        }
    }

    var enableAllButton: some View {
        Button {
            enableAll()
        } label: {
            enableAllButtonLabel
        }
    }

    var enableAllButtonLabel: some View {
        HStack {
            Label(NSLocalizedString("Enable All", comment: ""), systemImage: "square.stack.3d.up")

            Spacer()

            if isEnablingAll {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle())
                    .transition(.opacity)
            }
        }
    }

    var disableAllButton: some View {
        Button {
            disableAll()
        } label: {
            disableAllButtonLabel
        }
    }

    var disableAllButtonLabel: some View {
        HStack {
            Label(NSLocalizedString("Disable All", comment: ""), systemImage: "square.stack.3d.up.slash")

            Spacer()

            if isDisablingAll {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle())
                    .transition(.opacity)
            }
        }
    }

    var deleteAllButton: some View {
        if #available(iOS 15, *) {
            Button(role: .destructive) {
                isWarningPresented = true
            } label: {
                deleteAllButtonLabel
            }
        } else {
            Button {
                deleteAll(shouldDesist: true)
            } label: {
                deleteAllButtonLabel
            }
        }
    }

    var deleteAllButtonLabel: some View {
        HStack {
            Label(NSLocalizedString("Eject All", comment: ""), systemImage: "eject")

            Spacer()

            if isDeletingAll {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle())
                    .transition(.opacity)
            }
        }
    }

    @ToolbarContentBuilder
    var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("筛选", selection: $ejectList.filter.injectionMode) {
                    ForEach(PlugInInjectionMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
            } label: {
                Image(systemName: ejectList.filter.injectionMode == .all
                    ? "line.3.horizontal.decrease.circle"
                    : "line.3.horizontal.decrease.circle.fill")
            }
            .accessibilityLabel("按注入方式筛选")
        }

        ToolbarItem(placement: .topBarTrailing) {
            if #available(iOS 16.4, *) {
                ShareLink(
                    item: CompressedFileRepresentation(
                        name: "\(ejectList.app.name)_\(ejectList.app.bid)_\(UUID().uuidString.components(separatedBy: "-").last ?? "").zip",
                        urls: ejectList.injectedPlugIns.map(\.url)
                    ),
                    preview: SharePreview(
                        String(format: NSLocalizedString("%ld Plug-Ins of “%@”", comment: ""), ejectList.injectedPlugIns.count, ejectList.app.name)
                    )
                ) {
                    if isExportingAll {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle())
                            .transition(.opacity)
                    } else {
                        Label(NSLocalizedString("Export All", comment: ""), systemImage: "square.and.arrow.up")
                            .transition(.opacity)
                    }
                }
                .disabled(ejectList.injectedPlugIns.isEmpty)
            } else {
                Button {
                    exportAll()
                } label: {
                    if isExportingAll {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle())
                            .transition(.opacity)
                    } else {
                        Label(NSLocalizedString("Export All", comment: ""), systemImage: "square.and.arrow.up")
                            .transition(.opacity)
                    }
                }
                .disabled(ejectList.injectedPlugIns.isEmpty)
            }
        }
    }

    @ViewBuilder
    private func deletablePlugInCell(_ plugin: InjectedPlugIn) -> some View {
        if #available(iOS 16, *) {
            PlugInCell(plugin, quickLookExport: $quickLookExport)
                .environmentObject(ejectList)
                .listRowBackground(GlassRowBackground())
        } else {
            PlugInCell(plugin, quickLookExport: $quickLookExport)
                .environmentObject(ejectList)
                .padding(.vertical, 4)
                .listRowBackground(GlassRowBackground())
        }
    }

    private func deletePlugIns(_ plugInsToRemove: [InjectedPlugIn]) {
        var logFileURL: URL?

        do {
            let enabledURLsToRemove = plugInsToRemove
                .filter { $0.isEnabled }
                .map { $0.url }

            let disabledURLsToRemove = plugInsToRemove
                .filter { !$0.isEnabled }
                .map { $0.url }

            let injector = try InjectorV3(ejectList.app.url)
            logFileURL = injector.latestLogFileURL

            if injector.appID.isEmpty {
                injector.appID = ejectList.app.bid
            }

            if injector.teamID.isEmpty {
                injector.teamID = ejectList.app.teamID
            }

            injector.useWeakReference = useWeakReference
            injector.preferMainExecutable = preferMainExecutable
            injector.useFrameworkEnumerationFallback = useFrameworkEnumerationFallback
            injector.injectStrategy = injectStrategy

            if !enabledURLsToRemove.isEmpty {
                try injector.eject(enabledURLsToRemove, shouldDesist: true)
            }

            if !disabledURLsToRemove.isEmpty {
                injector.desist(disabledURLsToRemove)
            }

            // Whatever was removed is gone for good, so forget its disabled marker too.
            DisabledPlugInsStore.shared.setDisabled(
                false,
                bid: ejectList.app.bid,
                names: plugInsToRemove.map { $0.url.lastPathComponent }
            )

            ejectList.app.reload()
            ejectList.reload()
        } catch {
            DDLogError("\(error)", ddlog: InjectorV3.main.logger)

            var userInfo: [String: Any] = [
                NSLocalizedDescriptionKey: error.localizedDescription,
            ]

            if let logFileURL {
                userInfo[NSURLErrorKey] = logFileURL
            }

            let nsErr = NSError(domain: Constants.gErrorDomain, code: 0, userInfo: userInfo)

            lastError = nsErr
            isErrorOccurred = true
        }
    }

    private func togglePlugIn(_ plugIn: InjectedPlugIn) {
        guard !isTogglingPlugIn else { return }

        let wasEnabled = plugIn.isEnabled
        let plugInURL = plugIn.url
        let plugInName = plugInURL.lastPathComponent
        let app = ejectList.app

        // `@AppStorage` is main-thread affine, snapshot before leaving the main queue.
        let useWeakReference = useWeakReference
        let preferMainExecutable = preferMainExecutable
        let useFrameworkEnumerationFallback = useFrameworkEnumerationFallback
        let injectStrategy = injectStrategy

        isTogglingPlugIn = true

        // Patching a Mach-O takes seconds; running it here used to freeze the list.
        DispatchQueue.global(qos: .userInitiated).async {
            var logFileURL: URL?
            var failure: NSError?

            do {
                let injector = try InjectorV3(app.url)
                logFileURL = injector.latestLogFileURL

                if injector.appID.isEmpty {
                    injector.appID = app.bid
                }

                if injector.teamID.isEmpty {
                    injector.teamID = app.teamID
                }

                injector.useWeakReference = useWeakReference
                injector.preferMainExecutable = preferMainExecutable
                injector.useFrameworkEnumerationFallback = useFrameworkEnumerationFallback
                injector.injectStrategy = injectStrategy

                if wasEnabled {
                    try injector.eject([plugInURL], shouldDesist: false)
                } else {
                    try injector.inject([plugInURL], shouldPersist: false)
                }

                // `wasEnabled == true` means the plug-in was injected, so the user just switched it off.
                DisabledPlugInsStore.shared.setDisabled(
                    wasEnabled,
                    bid: app.bid,
                    names: [plugInName]
                )
            } catch {
                DDLogError("\(error)", ddlog: InjectorV3.main.logger)

                var userInfo: [String: Any] = [
                    NSLocalizedDescriptionKey: error.localizedDescription,
                ]

                if let logFileURL {
                    userInfo[NSURLErrorKey] = logFileURL
                }

                failure = NSError(domain: Constants.gErrorDomain, code: 0, userInfo: userInfo)
            }

            DispatchQueue.main.async {
                isTogglingPlugIn = false
                ejectList.processingPlugIn = nil

                ejectList.app.reload()
                ejectList.reload()

                if let failure {
                    lastError = failure
                    isErrorOccurred = true
                }
            }
        }
    }

    private func enableAll() {
        let disabledPlugInURLs = ejectList.injectedPlugIns
            .filter { !$0.isEnabled }
            .map { $0.url }

        let appBID = ejectList.app.bid
        let disabledPlugInNames = disabledPlugInURLs.map { $0.lastPathComponent }

        var logFileURL: URL?

        do {
            let injector = try InjectorV3(ejectList.app.url)
            logFileURL = injector.latestLogFileURL

            if injector.appID.isEmpty {
                injector.appID = ejectList.app.bid
            }

            if injector.teamID.isEmpty {
                injector.teamID = ejectList.app.teamID
            }

            injector.useWeakReference = useWeakReference
            injector.preferMainExecutable = preferMainExecutable
            injector.useFrameworkEnumerationFallback = useFrameworkEnumerationFallback
            injector.injectStrategy = injectStrategy

            let view = viewControllerHost.viewController?
                .navigationController?.view

            view?.isUserInteractionEnabled = false

            isEnablingAll = true
            isDisablingAll = false
            isDeletingAll = false

            DispatchQueue.global(qos: .userInitiated).async {
                defer {
                    DispatchQueue.main.async {
                        ejectList.app.reload()
                        ejectList.reload()

                        isEnablingAll = false
                        isDisablingAll = false
                        isDeletingAll = false

                        view?.isUserInteractionEnabled = true
                    }
                }

                do {
                    try injector.inject(disabledPlugInURLs, shouldPersist: false)
                    DisabledPlugInsStore.shared.setDisabled(
                        false,
                        bid: appBID,
                        names: disabledPlugInNames
                    )
                } catch {
                    DispatchQueue.main.async {
                        DDLogError("\(error)", ddlog: InjectorV3.main.logger)

                        var userInfo: [String: Any] = [
                            NSLocalizedDescriptionKey: error.localizedDescription,
                        ]

                        if let logFileURL {
                            userInfo[NSURLErrorKey] = logFileURL
                        }

                        let nsErr = NSError(domain: Constants.gErrorDomain, code: 0, userInfo: userInfo)

                        lastError = nsErr
                        isErrorOccurred = true
                    }
                }
            }
        } catch {
            lastError = error
            isErrorOccurred = true
        }
    }

    private func disableAll() {
        deleteAll(shouldDesist: false)
    }

    private func deleteAll(shouldDesist: Bool) {
        var logFileURL: URL?

        let appBID = ejectList.app.bid
        let persistedNames = InjectorV3.main.persistedAssetURLs(bid: appBID)
            .map { $0.lastPathComponent }

        do {
            let injector = try InjectorV3(ejectList.app.url)
            logFileURL = injector.latestLogFileURL

            if injector.appID.isEmpty {
                injector.appID = ejectList.app.bid
            }

            if injector.teamID.isEmpty {
                injector.teamID = ejectList.app.teamID
            }

            injector.useWeakReference = useWeakReference
            injector.preferMainExecutable = preferMainExecutable
            injector.useFrameworkEnumerationFallback = useFrameworkEnumerationFallback
            injector.injectStrategy = injectStrategy

            let view = viewControllerHost.viewController?
                .navigationController?.view

            view?.isUserInteractionEnabled = false

            isEnablingAll = false
            isDisablingAll = !shouldDesist
            isDeletingAll = shouldDesist

            DispatchQueue.global(qos: .userInitiated).async {
                defer {
                    DispatchQueue.main.async {
                        ejectList.app.reload()
                        ejectList.reload()

                        isEnablingAll = false
                        isDisablingAll = false
                        isDeletingAll = false

                        view?.isUserInteractionEnabled = true
                    }
                }

                do {
                    try injector.ejectAll(shouldDesist: shouldDesist)
                    if shouldDesist {
                        // Everything was removed from disk, drop the markers as well.
                        DisabledPlugInsStore.shared.removeAll(bid: appBID)
                    } else {
                        // "Disable all" detaches every plug-in but keeps the copies around.
                        DisabledPlugInsStore.shared.setDisabled(
                            true,
                            bid: appBID,
                            names: persistedNames
                        )
                    }
                } catch {
                    DispatchQueue.main.async {
                        DDLogError("\(error)", ddlog: InjectorV3.main.logger)

                        var userInfo: [String: Any] = [
                            NSLocalizedDescriptionKey: error.localizedDescription,
                        ]

                        if let logFileURL {
                            userInfo[NSURLErrorKey] = logFileURL
                        }

                        let nsErr = NSError(domain: Constants.gErrorDomain, code: 0, userInfo: userInfo)

                        lastError = nsErr
                        isErrorOccurred = true
                    }
                }
            }
        } catch {
            lastError = error
            isErrorOccurred = true
        }
    }

    private func exportAll() {
        let view = viewControllerHost.viewController?
            .navigationController?.view

        view?.isUserInteractionEnabled = false

        isExportingAll = true

        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                DispatchQueue.main.async {
                    isExportingAll = false
                    view?.isUserInteractionEnabled = true
                }
            }

            do {
                try _exportAll()
            } catch {
                DispatchQueue.main.async {
                    DDLogError("\(error)", ddlog: InjectorV3.main.logger)

                    lastError = error
                    isErrorOccurred = true
                }
            }
        }
    }

    private func _exportAll() throws {
        let exportURL = InjectorV3.temporaryRoot
            .appendingPathComponent("Exports_\(UUID().uuidString)", isDirectory: true)

        let fileMgr = FileManager.default
        try fileMgr.createDirectory(at: exportURL, withIntermediateDirectories: true)

        for plugin in ejectList.injectedPlugIns {
            let exportURL = exportURL.appendingPathComponent(plugin.url.lastPathComponent)
            try fileMgr.copyItem(at: plugin.url, to: exportURL)
        }

        let zipURL = InjectorV3.temporaryRoot
            .appendingPathComponent(
                "\(ejectList.app.name)_\(ejectList.app.bid)_\(UUID().uuidString.components(separatedBy: "-").last ?? "").zip")

        try fileMgr.zipItem(at: exportURL, to: zipURL, shouldKeepParent: false)

        DispatchQueue.main.async {
            quickLookExport = zipURL
        }
    }

    @ViewBuilder
    private var disabledSectionHeader: some View {
        HStack(spacing: 6) {
            paddedHeaderFooterText(NSLocalizedString("Inactive Plug-Ins", comment: ""))
            Spacer()
            Text("\(ejectList.disabledPlugIns.count)")
                .font(.footnote)
            Image(systemName: "chevron.up")
                .font(.system(size: 11, weight: .semibold))
                .rotationEffect(.degrees(isDisabledSectionExpanded ? 0 : 180))
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.2)) {
                isDisabledSectionExpanded.toggle()
            }
        }
    }

    @ViewBuilder
    private func paddedHeaderFooterText(_ content: String) -> some View {
        if #available(iOS 15, *) {
            Text(content)
                .font(.footnote)
        } else {
            Text(content)
                .font(.footnote)
                .padding(.horizontal, 16)
        }
    }
}

@available(iOS 16.0, *)
private struct CompressedFileRepresentation: Transferable {
    let name: String
    let urls: [URL]

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .zip) { archive in
            let exportURL = InjectorV3.temporaryRoot
                .appendingPathComponent("Exports_\(UUID().uuidString)", isDirectory: true)

            let fileMgr = FileManager.default
            try fileMgr.createDirectory(at: exportURL, withIntermediateDirectories: true)

            for url in archive.urls {
                let exportURL = exportURL.appendingPathComponent(url.lastPathComponent)
                try fileMgr.copyItem(at: url, to: exportURL)
            }

            let zipURL = InjectorV3.temporaryRoot
                .appendingPathComponent(archive.name)

            try fileMgr.zipItem(at: exportURL, to: zipURL, shouldKeepParent: false)

            return SentTransferredFile(zipURL)
        }
    }
}
