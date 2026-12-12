//
//  AppListView.swift
//  TrollFools
//
//  Created by Lessica on 2024/7/19.
//

import CocoaLumberjackSwift
import OrderedCollections
import SwiftUI
import SwiftUIIntrospect

typealias Scope = AppListModel.Scope

struct AppListView: View {
    let isPad: Bool = UIDevice.current.userInterfaceIdiom == .pad

    @StateObject var searchViewModel = AppListSearchModel()
    @EnvironmentObject var appList: AppListModel
    @Environment(\.verticalSizeClass) var verticalSizeClass

    @ObservedObject private var pinnedStore = PinnedAppsStore.shared

    @State var selectorOpenedURL: URLIdentifiable? = nil
    @State var selectedIndex: String? = nil

    @State var isWarningPresented = false
    @State var temporaryOpenedURL: URLIdentifiable? = nil

    @State var latestVersionString: String?

    /// 选择器模式（从「文件」分享 .dylib 打开）专用的「高级注入」开关。
    /// 只对本次选择生效，不写 UserDefaults，避免分享一次就改掉某个 App 的长期设置。
    @State var requestsAdvancedInjection = false

    @AppStorage("isWarningHidden")
    var isWarningHidden: Bool = false

    @AppStorage("AutoReinjectPersistedPlugIns")
    var autoReinject: Bool = true

    @AppStorage(AppTheme.storageKey)
    var themeRaw: String = AppTheme.indigo.rawValue

    @State var isAppearancePresented = false

    /// Section keys for the alphabetical scroller, excluding the pinned group.
    var sectionIndexKeys: [String] {
        appList.activeScopeApps.keys.filter { $0 != AppListModel.pinnedSectionKey }
    }

    var appString: String {
        let appNameString = Bundle.main.infoDictionary?["CFBundleName"] as? String ?? "TrollFools"
        let appVersionString = String(
            format: "v%@ (%@)",
            Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0",
            Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        )

        let appStringFormat = """
        %@ %@
        %@ © 2024-%d %@
        """

        return String(
            format: appStringFormat,
            appNameString, appVersionString,
            NSLocalizedString("Copyright", comment: ""),
            Calendar.current.component(.year, from: Date()),
            NSLocalizedString("Lessica, huami1314, iosdump and other contributors", comment: "")
        )
    }

    var body: some View {
        if #available(iOS 15, *) {
            content
                .alert(
                    NSLocalizedString("Notice", comment: ""),
                    isPresented: $isWarningPresented,
                    presenting: temporaryOpenedURL
                ) { result in
                    Button {
                        selectorOpenedURL = result
                    } label: {
                        Text(NSLocalizedString("Continue", comment: ""))
                    }
                    Button(role: .destructive) {
                        selectorOpenedURL = result
                        isWarningHidden = true
                    } label: {
                        Text(NSLocalizedString("Continue and Don’t Show Again", comment: ""))
                    }
                    Button(role: .cancel) {
                        temporaryOpenedURL = nil
                        isWarningPresented = false
                    } label: {
                        Text(NSLocalizedString("Cancel", comment: ""))
                    }
                } message: {
                    Text(OptionView.warningMessage([$0.url]))
                }
        } else {
            content
        }
    }

    var content: some View {
        styledNavigationView
            .animation(.easeOut, value: appList.activeScopeApps.keys)
            .sheet(item: $selectorOpenedURL) { urlWrapper in
                AppListView()
                    .environmentObject(AppListModel(selectorURL: urlWrapper.url))
            }
            .onOpenURL { url in
                let ext = url.pathExtension.lowercased()
                guard url.isFileURL,
                      ext == "dylib" || ext == "deb" || ext == "zip"
                else {
                    return
                }

                let urlIdent = URLIdentifiable(url: preprocessURL(url))
                if #available(iOS 15, *) {
                    if !isWarningHidden && ext == "deb" {
                        temporaryOpenedURL = urlIdent
                        isWarningPresented = true
                        return
                    }
                }

                selectorOpenedURL = urlIdent
            }
            .onAppear {
                CheckUpdateManager.shared.checkUpdateIfNeeded { latestVersion, _ in
                    DispatchQueue.main.async {
                        withAnimation {
                            latestVersionString = latestVersion?.tagName
                        }
                    }
                }
            }
            .sheet(isPresented: $isAppearancePresented) {
                AppearanceSettingsView()
            }
            .onChange(of: themeRaw) { _ in
                refreshSearchBarTint()
            }
    }

    @ViewBuilder
    var styledNavigationView: some View {
        if isPad {
            navigationView
                .navigationViewStyle(.automatic)
        } else {
            navigationView
                .navigationViewStyle(.stack)
        }
    }

    var navigationView: some View {
        NavigationView {
            ScrollViewReader { reader in
                ZStack {
                    refreshableListView

                    if verticalSizeClass == .regular && sectionIndexKeys.count > 1 {
                        IndexableScroller(
                            indexes: sectionIndexKeys,
                            currentIndex: $selectedIndex
                        )
                        .accessibilityHidden(true)
                    }
                }
                .onChange(of: selectedIndex) { index in
                    if let index {
                        reader.scrollTo("AppSection-\(index)", anchor: .center)
                    }
                }
            }

            // Detail view shown when nothing has been selected
            if !appList.isSelectorMode {
                PlaceholderView()
            }
        }
    }

    @ViewBuilder
    var refreshableListView: some View {
        if #available(iOS 15, *) {
            searchableListView
                .refreshable {
                    appList.reload()
                }
        } else {
            searchableListView
                .introspect(.list, on: .iOS(.v14)) { tableView in
                    if tableView.refreshControl == nil {
                        tableView.refreshControl = {
                            let refreshControl = UIRefreshControl()
                            refreshControl.addAction(UIAction { action in
                                appList.reload()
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

    var searchableListView: some View {
        listView
            .onChange(of: appList.activeScope) { scope in
                if let searchBar = searchViewModel.searchController?.searchBar {
                    reloadSearchBarPlaceholder(searchBar, scope: scope)
                }
            }
            .onReceive(searchViewModel.$searchKeyword) {
                appList.filter.searchKeyword = $0
            }
            .onReceive(searchViewModel.$searchScopeIndex) {
                appList.activeScope = Scope(rawValue: $0) ?? .all
            }
            .introspect(.viewController, on: .iOS(.v14, .v15, .v16, .v17, .v18)) { viewController in
                viewController.navigationItem.hidesSearchBarWhenScrolling = true
                if searchViewModel.searchController == nil {
                    viewController.navigationItem.searchController = {
                        let searchController = UISearchController(searchResultsController: nil)
                        searchController.searchResultsUpdater = searchViewModel
                        searchController.obscuresBackgroundDuringPresentation = false
                        searchController.hidesNavigationBarDuringPresentation = true
                        searchController.automaticallyShowsScopeBar = false
                        if #available(iOS 16, *) {
                            searchController.scopeBarActivation = .manual
                        }
                        setupSearchBar(searchController: searchController)
                        return searchController
                    }()
                    searchViewModel.searchController = viewController.navigationItem.searchController
                }

                // The list is not in the hierarchy yet at this point on every OS version, so
                // try again on the next runloop tick. `attachRowlessSwipe` is idempotent.
                DispatchQueue.main.async {
                    guard let scrollView = Self.listScrollView(in: viewController.view) else { return }
                    searchViewModel.attachRowlessSwipe(to: scrollView)
                    Self.hideListSeparators(in: scrollView)
                }
            }
            .onViewWillAppear { viewController in
                DispatchQueue.main.async {
                    guard let scrollView = Self.listScrollView(in: viewController.view) else { return }
                    searchViewModel.attachRowlessSwipe(to: scrollView)
                    Self.hideListSeparators(in: scrollView)
                }
            }
    }

    /// iOS 14 没有 `listRowSeparator`，只能在底层 UITableView 上关掉分割线。
    static func hideListSeparators(in scrollView: UIScrollView) {
        (scrollView as? UITableView)?.separatorStyle = .none
    }

    /// First table or collection view in the hierarchy — SwiftUI's List backing store.
    static func listScrollView(in view: UIView) -> UIScrollView? {
        if let tableView = view as? UITableView {
            return tableView
        }
        if let collectionView = view as? UICollectionView {
            return collectionView
        }
        for subview in view.subviews {
            if let found = listScrollView(in: subview) {
                return found
            }
        }
        return nil
    }

    var listView: some View {
        List {
            topSection

            appSections
        }
        .animation(.easeOut, value: combines(
            appList.isRebuildNeeded,
            appList.activeScope,
            appList.filter,
            appList.unsupportedCount
        ))
        .listStyle(.insetGrouped)
        .navigationTitle(appList.isSelectorMode ?
            NSLocalizedString("Select Application to Inject", comment: "") :
            NSLocalizedString("TrollFools", comment: "")
        )
        .navigationBarTitleDisplayMode((AppListModel.isLegacyDevice || appList.isSelectorMode) ? .inline : .automatic)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if appList.isSelectorMode, let selectorURL = appList.selectorURL {
                    VStack {
                        Text(selectorURL.lastPathComponent).font(.headline)
                        Text(NSLocalizedString("Select Application to Inject", comment: "")).font(.caption)
                    }
                }
            }

            // 分享注入时现场决定注入目标：开一下，再点 App 就会先进「注入到」页面。
            // 条件写在 ToolbarItem 的内容里，外层不能包 if——iOS 15 的 ToolbarContentBuilder
            // 还没有条件分支的 conformance。
            ToolbarItem(placement: .navigationBarTrailing) {
                if appList.isSelectorMode {
                    Button {
                        requestsAdvancedInjection.toggle()
                    } label: {
                        // iOS 14.0 的部署目标下不能用 .labelStyle(.titleAndIcon)（14.5+）
                        // 和 Button.tint(_:)（16.0+），颜色走 foregroundColor。
                        Label(
                            NSLocalizedString("Advanced Injection", comment: ""),
                            systemImage: requestsAdvancedInjection ? "checkmark.circle.fill" : "slider.horizontal.3"
                        )
                        .font(.caption)
                        .foregroundColor(requestsAdvancedInjection ? Color.purple : Color.accentColor)
                    }
                } else {
                    Button {
                        isAppearancePresented = true
                    } label: {
                        Image(systemName: "paintbrush.fill")
                            .font(.body)
                    }
                    .accessibilityLabel(NSLocalizedString("Appearance", comment: ""))
                }
            }
        }
    }

    var topSection: some View {
        Section {
            if appList.isReinjecting {
                reinjectingRow
                    .transition(.opacity)
            } else if let summary = appList.reinjectSummary {
                Text(summary)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }

            if AppListModel.hasTrollStore && appList.isRebuildNeeded {
                rebuildButton
                    .transition(.opacity)
            }
        } header: {
            if AppListModel.hasTrollStore && appList.isRebuildNeeded {
                Text("")
            }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if appList.activeScope == .all && latestVersionString != nil {
                    upgradeButton
                        .transition(.opacity)
                }

                if !appList.filter.isSearching && !appList.activeScope.filtersByPlugInState && !appList.isRebuildNeeded {
                    if !appList.isSelectorMode {
                        autoReinjectToggle
                            .transition(.opacity)

                        if appList.pendingReinjectCount > 0 && !appList.isReinjecting {
                            manualReinjectButton
                                .transition(.opacity)
                        } else if !appList.isReinjecting {
                            reinjectUpToDateText
                                .transition(.opacity)
                        }
                    }

                    paddedHeaderFooterText(
                        appList.unsupportedCount > 0
                            ? String(format: NSLocalizedString("And %d more unsupported user applications.", comment: ""), appList.unsupportedCount)
                            : ""
                    )
                    .transition(.opacity)
                }
            }
        }
        .id("TopSection")
    }

    var reinjectingRow: some View {
        HStack(spacing: 10) {
            ProgressView()

            Text(reinjectingText)
                .font(.subheadline)
        }
        .padding(.vertical, 2)
    }

    var reinjectingText: String {
        if let name = appList.reinjectCurrentName {
            return String(format: NSLocalizedString("Re-injecting %@…", comment: ""), name)
        }
        return String(
            format: NSLocalizedString("Re-injecting %d application(s)…", comment: ""),
            appList.reinjectTotal
        )
    }

    var autoReinjectToggle: some View {
        Button {
            autoReinject.toggle()
            if autoReinject {
                appList.scheduleAutoReinject()
            }
        } label: {
            Text(autoReinject
                ? NSLocalizedString("Auto re-inject after app updates: On", comment: "")
                : NSLocalizedString("Auto re-inject after app updates: Off", comment: ""))
                .font(.footnote)
        }
    }

    var reinjectUpToDateText: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle")
            Text(NSLocalizedString("No pending re-injection.", comment: ""))
        }
        .font(.footnote)
        .foregroundColor(.secondary)
    }

    var manualReinjectButton: some View {        Button {
            appList.performManualReinject()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.2.circlepath")
                Text(String(
                    format: NSLocalizedString("Re-inject %d app(s) now", comment: ""),
                    appList.pendingReinjectCount
                ))
            }
            .font(.footnote)
        }
    }

    var rebuildButton: some View {
        Button {
            appList.rebuildIconCache()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(NSLocalizedString("Rebuild Icon Cache", comment: ""))
                        .font(.headline)
                        .foregroundColor(.primary)

                    Text(NSLocalizedString("You need to rebuild the icon cache in TrollStore to apply changes.", comment: ""))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }

                Spacer()

                Image(systemName: "timelapse")
                    .font(.title)
                    .foregroundColor(.accentColor)
            }
            .padding(.vertical, 4)
        }
    }

    var upgradeButton: some View {
        Button {
            CheckUpdateManager.shared.executeUpgrade()
        } label: {
            Text(String(format: NSLocalizedString("New version %@ available!", comment: ""), latestVersionString ?? "(null)"))
                .font(.footnote)
        }
    }

    var appSections: some View {
        ForEach(appList.activeScopeApps.isEmpty ? ["_"] : Array(appList.activeScopeApps.keys), id: \.self) { sectionKey in
            appSection(forKey: sectionKey)
        }
    }

    func appSection(forKey sectionKey: String) -> some View {
        Section {
            ForEach(appList.activeScopeApps[sectionKey] ?? [], id: \.bid) { app in
                appRow(app)
            }
        } header: {
            if sectionKey == AppListModel.pinnedSectionKey {
                paddedHeaderFooterText(NSLocalizedString("Pinned", comment: ""))
                    .textCase(.none)
            } else if sectionKey == "_" {
                paddedHeaderFooterText(NSLocalizedString("No Applications", comment: ""))
                    .textCase(.none)
            } else {
                paddedHeaderFooterText(sectionKey == selectedIndex ? "→ \(sectionKey)" : sectionKey)
            }
        } footer: {
            if (sectionKey == "_" || sectionKey == appList.activeScopeApps.keys.last) && !appList.isSelectorMode && !appList.filter.isSearching {
                footer
            }
        }
        .id("AppSection-\(sectionKey)")
    }

    @ViewBuilder
    func appRow(_ app: App) -> some View {
        if #available(iOS 15, *) {
            navigationRow(app)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    rowSwipeActions(app)
                }
                .listRowSeparator(.hidden)
        } else {
            navigationRow(app)
        }
    }

    @ViewBuilder
    func navigationRow(_ app: App) -> some View {
        NavigationLink {
            if appList.isSelectorMode, let selectorURL = appList.selectorURL {
                InjectView(app, urlList: [selectorURL], requestsAdvancedInjection: requestsAdvancedInjection)
            } else {
                OptionView(app)
            }
        } label: {
            AppListCell(app: app)
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }

    /// Trailing swipe actions: pin sits closest to the edge, the preset-host shortcut behind it.
    @available(iOS 15, *)
    @ViewBuilder
    func rowSwipeActions(_ app: App) -> some View {
        if !appList.isSelectorMode && !app.isAdvertisement {
            Button {
                pinnedStore.toggle(app.bid)
            } label: {
                if pinnedStore.isPinned(app.bid) {
                    Label(NSLocalizedString("Unpin", comment: ""), systemImage: "pin.slash")
                } else {
                    Label(NSLocalizedString("Pin to Top", comment: ""), systemImage: "pin")
                }
            }
            .tint(.orange)

            // 左滑直接切换「高级注入」，省掉进详情页 → 高级选项 → 开关这三步。
            // 只写 UserDefaults，再让 App 重新读一次状态，不碰注入流程本身。
            Button {
                UserDefaults.standard.set(
                    !app.isAdvancedInjectionEnabled,
                    forKey: InjectorV3.advancedInjectionStorageKey(for: app.bid)
                )
                app.reload()
            } label: {
                Label(
                    NSLocalizedString("Advanced Injection", comment: ""),
                    systemImage: app.isAdvancedInjectionEnabled ? "checkmark.circle" : "circle"
                )
            }
            .tint(app.isAdvancedInjectionEnabled ? Color.purple : Color.gray)

            if app.hasPersistedAssets {
                Button {
                    appList.reinjectSingleWithPresetHost(app)
                } label: {
                    Label(NSLocalizedString("Preset Host", comment: ""), systemImage: "syringe")
                }
                .tint(.blue)
            }
        }
    }

    @ViewBuilder
    var footer: some View {
        if #available(iOS 16, *) {
            footerContent
                .padding(.vertical, 16)
        } else if #available(iOS 15, *) {
            footerContent
                .padding(.top, 10)
                .padding(.bottom, 16)
        } else {
            footerContent
                .padding(.all, 16)
        }
    }

    var footerContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(appString)
                .font(.footnote)

            Button {
                UIApplication.shared.open(URL(string: "https://github.com/Lessica/TrollFools")!)
            } label: {
                Text(NSLocalizedString("Source Code", comment: ""))
                    .font(.footnote)
            }
        }
    }

    private func preprocessURL(_ url: URL) -> URL {
        let isInbox = url.path.contains("/Documents/Inbox/")
        guard isInbox else {
            return url
        }
        let fileNameNoExt = url.deletingPathExtension().lastPathComponent
        let fileNameComps = fileNameNoExt.components(separatedBy: CharacterSet(charactersIn: "._- "))
        guard let lastComp = fileNameComps.last, fileNameComps.count > 1, lastComp.rangeOfCharacter(from: CharacterSet.decimalDigits.inverted) == nil else {
            return url
        }
        let newURL = url.deletingLastPathComponent()
            .appendingPathComponent(String(fileNameNoExt.prefix(fileNameNoExt.count - lastComp.count - 1)))
            .appendingPathExtension(url.pathExtension)
        do {
            try? FileManager.default.removeItem(at: newURL)
            try FileManager.default.copyItem(at: url, to: newURL)
            return newURL
        } catch {
            return url
        }
    }

    private func setupSearchBar(searchController: UISearchController) {
        if let searchBarDelegate = searchController.searchBar.delegate, (searchBarDelegate as? NSObject) != searchViewModel {
            searchViewModel.forwardSearchBarDelegate = searchBarDelegate
        }

        searchController.searchBar.delegate = searchViewModel
        searchController.searchBar.showsScopeBar = true
        searchController.searchBar.scopeButtonTitles = Scope.allCases.map { $0.localizedShortName }
        searchController.searchBar.autocapitalizationType = .none
        searchController.searchBar.autocorrectionType = .no
        // The scope bar is laid out lazily; nudge it and attach the swipe gestures afterwards.
        searchController.searchBar.layoutIfNeeded()
        Self.applyThemeTint(to: searchController.searchBar)
        searchViewModel.attachScopeSwipeGestures(to: searchController.searchBar)

        reloadSearchBarPlaceholder(searchController.searchBar, scope: appList.activeScope)
    }

    /// 主题色变了，UISearchBar 是 UIKit 控件，不会自动跟随环境里的 accent。
    private func refreshSearchBarTint() {
        guard let searchBar = searchViewModel.searchController?.searchBar else { return }
        Self.applyThemeTint(to: searchBar)
    }

    /// 分段条是 searchBar 内部的 UISegmentedControl，必须单独染一遍。
    private static func applyThemeTint(to searchBar: UISearchBar) {
        let color = AppTheme.current.uiColor
        searchBar.tintColor = color
        recolorSegmentedControls(in: searchBar, color: color)
    }

    private static func recolorSegmentedControls(in view: UIView, color: UIColor) {
        for subview in view.subviews {
            if let segmented = subview as? UISegmentedControl {
                segmented.tintColor = color
            }
            recolorSegmentedControls(in: subview, color: color)
        }
    }

    private func reloadSearchBarPlaceholder(_ searchBar: UISearchBar, scope: Scope) {
        searchBar.placeholder = (scope == .injected
            ? NSLocalizedString("Search Patched…", comment: "")
            : NSLocalizedString("Search…", comment: ""))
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

struct URLIdentifiable: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}
