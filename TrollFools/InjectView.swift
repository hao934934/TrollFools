//
//  InjectView.swift
//  TrollFools
//
//  Created by Lessica on 2024/7/19.
//

import CocoaLumberjackSwift
import SwiftUI

struct InjectContent: View {
    struct SuccessPayload {
        let logFileURL: URL?
        let didUseFallback: Bool
    }

    @EnvironmentObject var appList: AppListModel

    let app: App
    let urlList: [URL]
    /// 空字典表示全部走自动策略。
    let hostPreferences: [String: InjectorV3.HostPreference]

    @State var injectResult: Result<SuccessPayload, Error>?
    @StateObject fileprivate var viewControllerHost = ViewControllerHost()

    @AppStorage var useWeakReference: Bool
    @AppStorage var preferMainExecutable: Bool
    @AppStorage var useFrameworkEnumerationFallback: Bool
    @AppStorage var injectStrategy: InjectorV3.Strategy
    @AppStorage var pathStyle: InjectorV3.PathStyle

    init(
        _ app: App,
        urlList: [URL],
        hostPreferences: [String: InjectorV3.HostPreference] = [:]
    ) {
        self.app = app
        self.urlList = urlList
        self.hostPreferences = hostPreferences
        _useWeakReference = AppStorage(wrappedValue: true, "UseWeakReference-\(app.bid)")
        _preferMainExecutable = AppStorage(wrappedValue: false, "PreferMainExecutable-\(app.bid)")
        _useFrameworkEnumerationFallback = AppStorage(wrappedValue: true, "UseFrameworkEnumerationFallback-\(app.bid)")
        _injectStrategy = AppStorage(wrappedValue: .lexicographic, "InjectStrategy-\(app.bid)")
        _pathStyle = AppStorage(wrappedValue: .executablePath, "PathStyle-\(app.bid)")
    }

    var body: some View {
        if appList.isSelectorMode {
            bodyContent
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(NSLocalizedString("Done", comment: "")) {
                            viewControllerHost.viewController?.navigationController?
                                .dismiss(animated: true)
                        }
                    }
                }
        } else {
            bodyContent
        }
    }

    var bodyContent: some View {
        VStack {
            if let injectResult {
                switch injectResult {
                case let .success(payload):
                    SuccessView(
                        title: NSLocalizedString("Completed", comment: ""),
                        subtitle: payload.didUseFallback
                            ? NSLocalizedString("Completed with compatibility mode. The plug-in may start working after opening some app features.", comment: "")
                            : nil,
                        logFileURL: payload.logFileURL
                    )
                    .onAppear {
                        app.reload()
                    }
                case let .failure(error):
                    FailureView(
                        title: NSLocalizedString("Failed", comment: ""),
                        error: error
                    )
                    .onAppear {
                        app.reload()
                    }
                }
            } else {
                if #available(iOS 16, *) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle())
                        .padding(.all, 20)
                        .controlSize(.large)
                } else {
                    // Fallback on earlier versions
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle())
                        .padding(.all, 20)
                        .scaleEffect(2.0)
                }

                Text(NSLocalizedString("Injecting", comment: ""))
                    .font(.headline)
            }
        }
        .padding()
        .animation(.easeOut, value: injectResult == nil)
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .onViewWillAppear { viewController in
            viewController.navigationController?
                .view.isUserInteractionEnabled = false
            viewControllerHost.viewController = viewController
        }
        .onAppear {
            DispatchQueue.global(qos: .userInitiated).async {
                let result = inject()

                DispatchQueue.main.async {
                    injectResult = result
                    app.reload()
                    viewControllerHost.viewController?.navigationController?
                        .view.isUserInteractionEnabled = true
                }
            }
        }
    }

    private func inject() -> Result<SuccessPayload, Error> {
        var logFileURL: URL?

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
            injector.pathStyle = pathStyle

            try injector.inject(urlList, shouldPersist: true, hostPreferences: hostPreferences)

            // Injecting a plug-in by hand counts as turning it back on.
            let injectedNames = urlList
                .filter { ["bundle", "dylib", "framework"].contains($0.pathExtension.lowercased()) }
                .map { $0.lastPathComponent }
            DisabledPlugInsStore.shared.setDisabled(false, bid: app.bid, names: injectedNames)

            return .success(SuccessPayload(
                logFileURL: injector.latestLogFileURL,
                didUseFallback: injector.didUseMachOEnumerationFallback
            ))

        } catch {
            DDLogError("\(error)", ddlog: InjectorV3.main.logger)

            var userInfo: [String: Any] = [
                NSLocalizedDescriptionKey: error.localizedDescription,
            ]

            if let logFileURL {
                userInfo[NSURLErrorKey] = logFileURL
            }

            let nsErr = NSError(domain: Constants.gErrorDomain, code: 0, userInfo: userInfo)

            return .failure(nsErr)
        }
    }
}

// MARK: - Advanced Injection

/// 每个插件选一个宿主，选完再交给 `InjectContent` 真正注入。
///
/// Smart Mode 记过选择时直接跳过这一页，所以同一个插件只有第一次会问。
struct InjectTargetView: View {
    let app: App
    let urlList: [URL]

    @State private var hostPreferences: [String: InjectorV3.HostPreference]
    @State private var isInjecting: Bool

    private let dependencyHosts: [String]
    private let showsProtobufLite3: Bool
    private let showsProHost: Bool

    init(_ app: App, urlList: [URL]) {
        self.app = app
        self.urlList = urlList

        let hosts = InjectorV3.availableDependencyHostNames(in: app.url)
        let hasLite3 = hosts.contains("ProtobufLite3.framework")
        let hasLite = hosts.contains("ProtobufLite.framework")
        dependencyHosts = hosts
        showsProtobufLite3 = hasLite3
        showsProHost = hasLite3 || hasLite

        _hostPreferences = State(initialValue: Self.preferences(
            for: urlList,
            bid: app.bid,
            hosts: hosts,
            showsProHost: hasLite3 || hasLite
        ))
        _isInjecting = State(initialValue: Self.shouldSkipPrompt(urls: urlList, bid: app.bid))
    }

    var body: some View {
        if isInjecting {
            InjectContent(app, urlList: urlList, hostPreferences: hostPreferences)
        } else {
            pickerContent
        }
    }

    private var pickerContent: some View {
        Form {
            Section {
                ForEach(urlList, id: \.path) { url in
                    pluginRow(url)
                }
            } header: {
                Text(NSLocalizedString("Plug-Ins", comment: ""))
            } footer: {
                Text(NSLocalizedString("Defaults to ProtobufLite. If ProtobufLite3 is present, that is selected instead. Plug-ins that do not need it stay on the main executable.", comment: ""))
            }

            Section {
                Button {
                    InjectorV3.saveSmartHostPreferences(hostPreferences, bid: app.bid)
                    isInjecting = true
                } label: {
                    Text(NSLocalizedString("Start Injection", comment: ""))
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .navigationTitle(NSLocalizedString("Inject Into", comment: ""))
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func pluginRow(_ url: URL) -> some View {
        let name = url.lastPathComponent
        if Self.allowsHostSelection(url) {
            Picker(name, selection: preferenceBinding(for: name)) {
                Text(InjectorV3.HostPreference.standard.localizedDescription)
                    .tag(InjectorV3.HostPreference.standard.storageValue)
                if showsProHost {
                    Text(proOptionTitle)
                        .tag(InjectorV3.HostPreference.liteFamily.storageValue)
                }
                ForEach(namedHosts, id: \.self) { host in
                    Text(host).tag(InjectorV3.HostPreference.named(host).storageValue)
                }
            }
        } else {
            HStack {
                Text(name)
                Spacer()
                Text(url.pathExtension.lowercased() == "bundle"
                    ? NSLocalizedString("App Bundle", comment: "")
                    : NSLocalizedString("Automatic", comment: ""))
                    .foregroundColor(.secondary)
            }
        }
    }

    private var proOptionTitle: String {
        showsProtobufLite3
            ? NSLocalizedString("ProtobufLite3", comment: "")
            : NSLocalizedString("ProtobufLite", comment: "")
    }

    private var namedHosts: [String] {
        dependencyHosts.filter { host in
            host != "ProtobufLite.framework" && host != "ProtobufLite3.framework"
        }
    }

    private func preferenceBinding(for name: String) -> Binding<String> {
        Binding(
            get: { (hostPreferences[name] ?? defaultPreference).storageValue },
            set: { hostPreferences[name] = InjectorV3.HostPreference(storageValue: $0) }
        )
    }

    private var defaultPreference: InjectorV3.HostPreference {
        showsProHost ? .liteFamily : .standard
    }

    private static func shouldSkipPrompt(urls: [URL], bid: String) -> Bool {
        guard InjectorV3.smartInjectionEnabled(for: bid) else {
            return false
        }
        let selectable = urls.filter(allowsHostSelection)
        guard !selectable.isEmpty else {
            return false
        }
        let memory = InjectorV3.smartHostPreferences(bid: bid)
        return selectable.allSatisfy { memory[$0.lastPathComponent] != nil }
    }

    private static func preferences(
        for urls: [URL],
        bid: String,
        hosts: [String],
        showsProHost: Bool
    ) -> [String: InjectorV3.HostPreference] {
        let memory = InjectorV3.smartHostPreferences(bid: bid)
        var initial = [String: InjectorV3.HostPreference]()
        for url in urls where allowsHostSelection(url) {
            let name = url.lastPathComponent
            if let stored = memory[name] {
                initial[name] = normalize(stored, hosts: hosts, showsProHost: showsProHost)
            } else {
                initial[name] = showsProHost ? .liteFamily : .standard
            }
        }
        return initial
    }

    /// App 升级后宿主可能改名或消失，记住的选择要能自动退回可用项。
    private static func normalize(
        _ preference: InjectorV3.HostPreference,
        hosts: [String],
        showsProHost: Bool
    ) -> InjectorV3.HostPreference {
        let pro: InjectorV3.HostPreference = showsProHost ? .liteFamily : .standard
        switch preference {
        case .liteFamily:
            return pro
        case let .named(host) where host == "ProtobufLite.framework" || host == "ProtobufLite3.framework":
            return pro
        case let .named(host) where !hosts.contains(host):
            return pro
        case .standard:
            return .standard
        case let other:
            return other
        }
    }

    private static func allowsHostSelection(_ url: URL) -> Bool {
        switch url.pathExtension.lowercased() {
        case "dylib", "framework":
            return true
        default:
            return false
        }
    }
}

/// 注入入口。开着「高级注入」就先问一句注到哪个二进制，否则原样走老路径。
///
/// `requestsAdvancedInjection` 供选择器模式临时指定：用户在「选择要注入的应用」页
/// 点一下工具栏的「高级注入」，本次点选的 App 就先走宿主选择页，不改长期设置。
///
/// 名字保持不变，所以 AppListView / OptionView / 选择器模式的调用方都不用改。
struct InjectView: View {
    let app: App
    let urlList: [URL]
    let requestsAdvancedInjection: Bool

    init(_ app: App, urlList: [URL], requestsAdvancedInjection: Bool = false) {
        self.app = app
        self.urlList = urlList
        self.requestsAdvancedInjection = requestsAdvancedInjection
    }

    var body: some View {
        if requestsAdvancedInjection || InjectorV3.advancedInjectionEnabled(for: app.bid) {
            InjectTargetView(app, urlList: urlList)
        } else {
            InjectContent(app, urlList: urlList)
        }
    }
}
