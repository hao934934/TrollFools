//
//  InjectorV3+Inject.swift
//  TrollFools
//
//  Created by 82Flex on 2025/1/10.
//

import CocoaLumberjackSwift
import Foundation

extension InjectorV3 {
    enum Strategy: String, CaseIterable {
        case lexicographic
        case fast
        case preorder
        case postorder

        var localizedDescription: String {
            switch self {
            case .lexicographic: NSLocalizedString("Lexicographic", comment: "")
            case .fast: NSLocalizedString("Fast", comment: "")
            case .preorder: NSLocalizedString("Pre-order", comment: "")
            case .postorder: NSLocalizedString("Post-order", comment: "")
            }
        }
    }

    /// 插件路径有两种写法，指向的是同一个文件，但少数 App 或会校验注入路径的
    /// 插件只认其中一种。
    ///
    /// - `executablePath`: `@executable_path/Frameworks/Foo.dylib`，起点写死为
    ///   主程序所在目录，不依赖运行期的 rpath 搜索，也不需要往目标二进制里加
    ///   `LC_RPATH`。
    /// - `rpath`: `@rpath/Foo.dylib`，要求目标二进制里已经有指向 `Frameworks`
    ///   的 rpath，缺的时候会被自动补上。
    enum PathStyle: String, CaseIterable {
        case executablePath = "executable-path"
        case rpath

        var localizedDescription: String {
            switch self {
            case .executablePath: return "@executable_path/Frameworks"
            case .rpath: return "@rpath"
            }
        }

        /// 该写法在 load command 里的前缀。
        var prefix: String {
            switch self {
            case .executablePath: return "@executable_path/Frameworks/"
            case .rpath: return "@rpath/"
            }
        }
    }

    /// 插件写进哪一个二进制，是另一半自由。
    ///
    /// 大部分插件注到主程序就够，但像 HBB 这种会自己挑宿主、按「自己被注在哪个
    /// 文件里」决定功能开关的，必须落到它认可的那个框架上。`standard` 保持原来的
    /// 自动选择，另外两种由用户明确指定。
    enum HostPreference: Equatable, Hashable, Codable {
        /// 自动：主程序优先，其次主程序直接链接的框架。
        case standard
        /// Lite 家族：按 ProtobufLite3 → ProtobufLite 的顺序取第一个存在的。
        case liteFamily
        /// 指定 `Frameworks/` 下的某个框架或动态库。
        case named(String)

        static let standardStorageValue = "standard"
        static let liteFamilyStorageValue = "lite"
        static let namedStoragePrefix = "named:"

        var storageValue: String {
            switch self {
            case .standard: return Self.standardStorageValue
            case .liteFamily: return Self.liteFamilyStorageValue
            case .named(let name): return Self.namedStoragePrefix + name
            }
        }

        init(storageValue: String) {
            if storageValue == Self.liteFamilyStorageValue {
                self = .liteFamily
            } else if storageValue.hasPrefix(Self.namedStoragePrefix) {
                let name = String(storageValue.dropFirst(Self.namedStoragePrefix.count))
                self = name.isEmpty ? .standard : .named(name)
            } else {
                self = .standard
            }
        }

        var localizedDescription: String {
            displayName(in: nil)
        }

        /// Lite 家族按这个 App 里实际存在的框架来写，不把 3 写死。
        func displayName(in bundleURL: URL?) -> String {
            switch self {
            case .standard:
                return NSLocalizedString("Default Strategy", comment: "")
            case .liteFamily:
                guard let bundleURL else {
                    return "ProtobufLite"
                }
                return InjectorV3.liteFamilyDisplayName(in: bundleURL)
            case .named(let name):
                return name
            }
        }
    }

    /// 和 `locateLiteFamilyHost` 同一顺序：有 ProtobufLite3 才叫这个名字。
    static func liteFamilyDisplayName(in bundleURL: URL) -> String {
        let names = Set(availableDependencyHostNames(in: bundleURL))
        if names.contains("ProtobufLite3.framework") {
            return "ProtobufLite3"
        }
        return "ProtobufLite"
    }

    // MARK: - Instance Methods

    func inject(_ assetURLs: [URL], shouldPersist: Bool) throws {
        try inject(assetURLs, shouldPersist: shouldPersist, hostPreferences: [:])
    }

    /// 用上次记住的宿主重新注入，供「App 更新后自动重注」使用。
    func injectUsingStoredHosts(_ assetURLs: [URL], shouldPersist: Bool) throws {
        try inject(
            assetURLs,
            shouldPersist: shouldPersist,
            hostPreferences: storedHostPreferences(forAssetNames: assetURLs.map(\.lastPathComponent))
        )
    }

    func inject(_ assetURLs: [URL], shouldPersist: Bool, hostPreferences: [String: HostPreference]) throws {
        didUseMachOEnumerationFallback = false
        let preparedAssetURLs = try preprocessAssets(assetURLs)

        precondition(!preparedAssetURLs.isEmpty, "No asset to inject.")
        terminateApp()

        // 解包/复制后插件名不变，按文件名沿用用户的选择即可；zip/deb 里带出来的
        // 插件没在界面上被选过，落回自动策略。
        var resolved = [String: HostPreference]()
        for url in preparedAssetURLs {
            resolved[url.lastPathComponent] = hostPreferences[url.lastPathComponent] ?? .standard
        }

        try injectBundles(preparedAssetURLs
            .filter { $0.pathExtension.lowercased() == "bundle" })

        try injectDylibsAndFrameworks(preparedAssetURLs
            .filter { $0.pathExtension.lowercased() == "dylib" || $0.pathExtension.lowercased() == "framework" },
            hostPreferences: resolved)

        if shouldPersist {
            try persist(preparedAssetURLs)
            persistHostPreferences(resolved.filter { $0.value != .standard })
        }
    }

    // MARK: - Private Methods

    fileprivate func injectBundles(_ assetURLs: [URL]) throws {
        guard !assetURLs.isEmpty else {
            return
        }

        for assetURL in assetURLs {
            let targetURL = bundleURL.appendingPathComponent(assetURL.lastPathComponent)

            try cmdCopy(from: assetURL, to: targetURL, clone: true, overwrite: true)
            try cmdChangeOwnerToInstalld(targetURL, recursively: true)
        }
    }

    fileprivate func injectDylibsAndFrameworks(_ assetURLs: [URL], hostPreferences: [String: HostPreference]) throws {
        guard !assetURLs.isEmpty else {
            return
        }

        // Every stage below is linear in the size of the target binary or in the
        // number of entries under Frameworks/, which is why the same code takes
        // seconds on Douyin and a fraction of that on a small app. Printing the
        // per-stage cost is the only way to tell which one dominates on device.
        let startedAt = CFAbsoluteTimeGetCurrent()
        var lastMark = startedAt
        func lap(_ label: String) {
            let now = CFAbsoluteTimeGetCurrent()
            DDLogInfo(String(format: "Inject stage %@: %.0f ms", label, (now - lastMark) * 1000), ddlog: logger)
            lastMark = now
        }

        try assetURLs.forEach {
            try standardizeLoadCommandDylibToSubstrate($0)
            // A plug-in that does not link CydiaSubstrate never reaches
            // install_name_tool, so the later ct_bypass would skip ldid. ct_bypass
            // does not add the missing __LINKEDIT tail page hash, and mapping that
            // plug-in SIGKILLs the app (CODESIGNING: Invalid Page). Resign the
            // plug-in itself here. Do not do this for an encrypted host: that
            // signature is what ct_bypass has to keep.
            try applyCoreTrustBypass($0, normalizeSignature: true)
        }
        lap("prepare-plug-ins")

        let substrateFwkURL = try prepareSubstrate()
        lap("substrate")

        // 宿主可能不止一个（自动策略在全量回退时会选多个，指定宿主时则是另一个
        // 二进制），所以先分组，再统一备份、统一拷贝，最后逐宿主写命令。
        let groups = try groupedAssetsByHost(assetURLs, hostPreferences: hostPreferences)
        guard !groups.isEmpty else {
            DDLogError("All Mach-Os are protected", ddlog: logger)

            throw Error.generic(NSLocalizedString("No eligible framework found.\n\nIt is usually not a bug with TrollFools itself, but rather with the target app. You may re-install that from App Store. You can’t use TrollFools with apps installed via “Asspp” or tweaks like “NoAppThinning”.", comment: ""))
        }
        lap("locate-targets")

        let hosts = Array(groups.keys)
        for host in hosts {
            DDLogInfo("Injection host \(host.path) ← \(groups[host]?.map(\.lastPathComponent) ?? [])", ddlog: logger)
            try makeAlternate(host)
        }
        lap("backup")

        let resourceURLs: [URL] = [substrateFwkURL] + assetURLs
        do {
            try copyfiles(resourceURLs)
            lap("copy-resources")

            for (host, assets) in groups {
                try insertLoadCommandsOfAssets(assets, to: host)
                lap("patch-load-commands")

                try applyCoreTrustBypass(host)
                lap("re-sign")
            }
        } catch {
            for host in hosts {
                try? restoreAlternate(host)
            }
            try? batchRemove(resourceURLs)
            throw error
        }

        let totalMS = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1000)
        recordInjectedTargets(hosts)
        DDLogInfo(
            "Inject timing: \(hosts.map { $0.lastPathComponent }.joined(separator: ",")) (total \(totalMS) ms, targets \(hosts.count))",
            ddlog: logger
        )
    }

    /// 把插件按「写进哪个二进制」分组。`.standard` 的交给原来的自动选择，
    /// 其余两种各自解析成一个具体宿主。
    fileprivate func groupedAssetsByHost(_ assetURLs: [URL], hostPreferences: [String: HostPreference]) throws -> [URL: [URL]] {
        var automaticAssets = [URL]()
        var groups = [URL: [URL]]()

        for assetURL in assetURLs {
            switch hostPreferences[assetURL.lastPathComponent] ?? .standard {
            case .standard:
                automaticAssets.append(assetURL)
            case .liteFamily:
                let host = try locateLiteFamilyHost()
                try requireInjectableHost(host)
                groups[host, default: []].append(assetURL)
            case .named(let name):
                guard let host = locateNamedHost(name) else {
                    throw Error.generic(String(
                        format: NSLocalizedString("Unable to locate injection host: %@", comment: ""),
                        name
                    ))
                }
                try requireInjectableHost(host)
                groups[host, default: []].append(assetURL)
            }
        }

        if !automaticAssets.isEmpty {
            let targetMachOs = try locateAvailableMachOs()
            guard !targetMachOs.isEmpty else {
                throw Error.generic(NSLocalizedString("No eligible framework found.\n\nIt is usually not a bug with TrollFools itself, but rather with the target app. You may re-install that from App Store. You can’t use TrollFools with apps installed via “Asspp” or tweaks like “NoAppThinning”.", comment: ""))
            }
            DDLogInfo("Injection hosts \(targetMachOs.map(\.path))", ddlog: logger)
            for targetMachO in targetMachOs {
                groups[targetMachO, default: []].append(contentsOf: automaticAssets)
            }
        }

        return groups
    }

    // MARK: - Core Trust

    fileprivate func applyCoreTrustBypass(_ target: URL, normalizeSignature: Bool = false) throws {
        let isFramework = checkIsBundle(target)

        let machO: URL
        if isFramework {
            machO = try locateExecutableInBundle(target)
        } else {
            machO = target
        }

        if normalizeSignature {
            try cmdPseudoSign(machO, force: true)
        }
        try cmdCoreTrustBypass(machO, teamID: teamID)
        try cmdChangeOwnerToInstalld(target, recursively: isFramework)
    }

    // MARK: - Cydia Substrate

    fileprivate static let substrateZipURL = findResource(substrateFwkName, fileExtension: "zip")

    fileprivate func prepareSubstrate() throws -> URL {
        try FileManager.default.unzipItem(at: Self.substrateZipURL, to: temporaryDirectoryURL)

        let fwkURL = temporaryDirectoryURL.appendingPathComponent(Self.substrateFwkName)
        try markBundlesAsInjected([fwkURL], privileged: false)

        let machO = fwkURL.appendingPathComponent(Self.substrateName)

        try cmdCoreTrustBypass(machO, teamID: teamID)
        try cmdChangeOwnerToInstalld(fwkURL, recursively: true)

        return fwkURL
    }

    fileprivate func standardizeLoadCommandDylibToSubstrate(_ assetURL: URL) throws {
        let machO: URL
        if checkIsBundle(assetURL) {
            machO = try locateExecutableInBundle(assetURL)
        } else {
            machO = assetURL
        }

        let dylibs = try loadedDylibsOfMachO(machO)
        for dylib in dylibs {
            if Self.ignoredDylibAndFrameworkNames.firstIndex(where: { dylib.lowercased().hasSuffix("/\($0)") }) != nil {
                try cmdChangeLoadCommandDylib(machO, from: dylib, to: "@executable_path/Frameworks/\(Self.substrateFwkName)/\(Self.substrateName)")
            }
        }
    }

    // MARK: - Load Commands

    func loadCommandNameOfAsset(_ assetURL: URL) throws -> String {
        var relative: String

        if checkIsBundle(assetURL) {
            precondition(assetURL.pathExtension == "framework", "Invalid framework: \(assetURL.path)")
            let machO = try locateExecutableInBundle(assetURL)
            relative = machO.pathComponents.suffix(2).joined(separator: "/") // XXX.framework/XXX
            precondition(relative.contains(".framework/"), "Invalid framework name: \(relative)")
        } else {
            precondition(assetURL.pathExtension == "dylib", "Invalid dylib: \(assetURL.path)")
            relative = assetURL.lastPathComponent // XXX.dylib
            precondition(relative.hasSuffix(".dylib"), "Invalid dylib name: \(relative)")
        }

        return pathStyle.prefix + relative
    }

    /// 把两种写法、以及历史遗留的绝对路径，统一归一成 `Frameworks/` 之后的部分，
    /// 以便判断「这两条 load command 指向的是不是同一个插件」。
    static func relativeLoadPath(of name: String) -> String {
        if name.hasPrefix("@rpath/") {
            return String(name.dropFirst("@rpath/".count))
        }
        if name.hasPrefix("@executable_path/Frameworks/") {
            return String(name.dropFirst("@executable_path/Frameworks/".count))
        }
        if let range = name.range(of: "/Frameworks/", options: .backwards) {
            return String(name[range.upperBound...])
        }
        return (name as NSString).lastPathComponent
    }

    /// 把同一批插件一次写进一个 Mach-O。
    ///
    /// 旧实现是「每个插件各插一次 rpath、各读一遍 load commands、各跑一次
    /// install_name_tool」：一个二进制要被完整重写 2N 次，插件越多越慢。
    /// 现在 dylib 命令由 `insert_dylib` 逐个插入（工具限制），路径统一与 rpath
    /// 补齐各合并成一次 install_name_tool，省掉多次全量重写和重签。
    fileprivate func insertLoadCommandsOfAssets(_ assetURLs: [URL], to target: URL) throws {
        let names = try assetURLs.map { try loadCommandNameOfAsset($0) }
        guard !names.isEmpty else {
            return
        }

        // 同一个插件可能在上一次注入时用了另一种写法。先把已加载的旧写法改成本次
        // 选择的写法，否则这一轮会再插一条指向同一文件的新命令，二进制里留两份。
        try unifyLoadCommandPaths(of: names, in: target)

        let loaded = (try? loadedDylibsOfMachO(target)) ?? []
        let missing = names.filter { !loaded.contains($0) }
        if !missing.isEmpty {
            try cmdInsertLoadCommandsDylib(target, names: missing, weak: useWeakReference)
        }

        // `@executable_path/...` 自带起点，不需要运行期搜索路径；`@rpath/...`
        // 依赖目标里指向 Frameworks 的 rpath，缺了就补一条。
        if pathStyle == .rpath {
            try cmdApplyLoadCommandEdits(target, names: [], runtimePath: "@executable_path/Frameworks")
        }
    }

    /// Rewrites already-loaded paths that point at the same plug-in but use the
    /// other prefix, so switching the path style does not leave duplicates behind.
    fileprivate func unifyLoadCommandPaths(of names: [String], in target: URL) throws {
        let loaded = (try? loadedDylibsOfMachO(target)) ?? []
        var changes: [(from: String, to: String)] = []

        for name in names {
            let relative = Self.relativeLoadPath(of: name)
            for dylib in loaded where dylib != name {
                // Never touch a system library that merely shares the file name.
                guard dylib.hasPrefix("@rpath/") || dylib.hasPrefix("@executable_path/")
                    || dylib.contains("/Frameworks/")
                else {
                    continue
                }
                guard Self.relativeLoadPath(of: dylib) == relative else {
                    continue
                }
                changes.append((from: dylib, to: name))
            }
        }

        guard !changes.isEmpty else {
            return
        }

        DDLogInfo("Normalizing injected paths: \(changes.map { "\($0.from) -> \($0.to)" })", ddlog: logger)
        try cmdChangeLoadCommandsDylib(target, changes: changes)
    }

    // MARK: - Injected Target Manifest

    static let targetManifestName = ".troll-fools-targets"

    var targetManifestURL: URL {
        bundleURL.appendingPathComponent(Self.targetManifestName)
    }

    /// Remembers which Mach-Os were patched.
    ///
    /// Ejecting used to find the patched binaries by walking every entry under
    /// `Frameworks/` looking for `.troll-fools.bak` files — thousands of directory
    /// lookups on an app like Douyin. The manifest turns that into a single small
    /// file read. It is best effort: any failure just falls back to the walk.
    func recordInjectedTargets(_ targets: [URL]) {
        let prefix = frameworksDirectoryURL.path + "/"
        var relativePaths = Set(loadRecordedTargetPaths())

        for target in targets where target.path.hasPrefix(prefix) {
            relativePaths.insert(String(target.path.dropFirst(prefix.count)))
        }

        guard let data = try? JSONEncoder().encode(relativePaths.sorted()) else {
            return
        }
        try? data.write(to: targetManifestURL, options: .atomic)
    }

    func loadRecordedTargetPaths() -> [String] {
        guard let data = try? Data(contentsOf: targetManifestURL),
              let paths = try? JSONDecoder().decode([String].self, from: data)
        else {
            return []
        }
        return paths
    }

    func recordedInjectedTargets() -> [URL] {
        loadRecordedTargetPaths().compactMap { relativePath in
            let url = frameworksDirectoryURL.appendingPathComponent(relativePath)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    }

    func clearRecordedTargets() {
        try? FileManager.default.removeItem(at: targetManifestURL)
    }

    // MARK: - Path Clone

    fileprivate func copyfiles(_ assetURLs: [URL]) throws {
        let targetURLs = assetURLs.map {
            frameworksDirectoryURL.appendingPathComponent($0.lastPathComponent)
        }

        for (assetURL, targetURL) in zip(assetURLs, targetURLs) {
            try cmdCopy(from: assetURL, to: targetURL, clone: true, overwrite: true)
            try cmdChangeOwnerToInstalld(targetURL, recursively: checkIsDirectory(assetURL))
        }
    }

    fileprivate func batchRemove(_ assetURLs: [URL]) throws {
        try assetURLs.forEach {
            try cmdRemove($0, recursively: checkIsDirectory($0))
        }
    }

    // MARK: - Path Finder

    /// 用户指定的宿主必须是可改写的：加密的二进制改完后签名失效，装上必崩，
    /// 与其等到 App 启动才失败，不如在注入前就说清楚。
    fileprivate func requireInjectableHost(_ target: URL) throws {
        if try isProtectedMachO(target) {
            throw Error.generic(String(
                format: NSLocalizedString("The selected host “%@” is encrypted and cannot be used.", comment: ""),
                target.lastPathComponent
            ))
        }
    }

    /// ProtobufLite3 优先，其次 ProtobufLite，最后报错。
    func locateLiteFamilyHost() throws -> URL {
        if let host = locateFrameworkMainHost(named: "ProtobufLite3") {
            DDLogInfo("Lite-family host resolved to ProtobufLite3: \(host.path)", ddlog: logger)
            return host
        }

        if let host = locateFrameworkMainHost(named: "ProtobufLite") {
            DDLogInfo("Lite-family host resolved to ProtobufLite: \(host.path)", ddlog: logger)
            return host
        }

        throw Error.generic(NSLocalizedString("Unable to locate ProtobufLite.", comment: ""))
    }

    /// 只解析 `Frameworks/<name>.framework` 的主 Mach-O
    /// （CFBundleExecutable，否则同名可执行文件）。
    fileprivate func locateFrameworkMainHost(named familyName: String) -> URL? {
        let frameworkURL = bundleURL
            .appendingPathComponent("Frameworks")
            .appendingPathComponent("\(familyName).framework")
        guard checkIsBundle(frameworkURL) else {
            return nil
        }
        if let executableURL = try? locateExecutableInBundle(frameworkURL), isReadableMachO(executableURL) {
            return executableURL
        }
        let fallback = frameworkURL.appendingPathComponent(familyName)
        guard isReadableMachO(fallback) else {
            return nil
        }
        return fallback
    }

    fileprivate func isReadableMachO(_ target: URL) -> Bool {
        FileManager.default.isReadableFile(atPath: target.path) && isMachO(target)
    }

    /// 支持 `Foo.framework`、`Foo`、`Foo.dylib` 三种写法，指到同一个文件。
    func locateNamedHost(_ name: String) -> URL? {
        let raw = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            return nil
        }

        let frameworksURL = bundleURL.appendingPathComponent("Frameworks")
        let lower = raw.lowercased()
        let withoutFrameworkExt = lower.hasSuffix(".framework") ? String(raw.dropLast(10)) : raw
        let withoutDylibExt = lower.hasSuffix(".dylib") ? String(raw.dropLast(6)) : raw

        var candidates = [URL]()
        let frameworkNames = Set([raw, "\(withoutFrameworkExt).framework", "\(withoutDylibExt).framework"])
        for frameworkName in frameworkNames {
            let frameworkURL = frameworksURL.appendingPathComponent(frameworkName)
            if checkIsBundle(frameworkURL) {
                if let executableURL = try? locateExecutableInBundle(frameworkURL) {
                    candidates.append(executableURL)
                }
                candidates.append(frameworkURL.appendingPathComponent(withoutFrameworkExt))
                if withoutFrameworkExt != withoutDylibExt {
                    candidates.append(frameworkURL.appendingPathComponent(withoutDylibExt))
                }
            }
        }

        candidates.append(frameworksURL.appendingPathComponent(raw))
        candidates.append(frameworksURL.appendingPathComponent(withoutFrameworkExt))
        candidates.append(frameworksURL.appendingPathComponent("\(withoutDylibExt).dylib"))

        var seen = Set<String>()
        for candidate in candidates {
            let path = candidate.path
            guard seen.insert(path).inserted else {
                continue
            }
            guard isReadableMachO(candidate) else {
                continue
            }
            return candidate
        }

        return nil
    }

    /// `Frameworks/` 下所有可以当宿主的条目，Lite 家族排最前，方便界面直接列出来。
    static func availableDependencyHostNames(in bundleURL: URL) -> [String] {
        let frameworksURL = bundleURL.appendingPathComponent("Frameworks")
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: frameworksURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey]
        ) else {
            return []
        }

        let names = contents
            .compactMap { url -> String? in
                let name = url.lastPathComponent
                let lower = name.lowercased()
                if name.hasPrefix(".") || name.hasSuffix(".\(alternateSuffix)") {
                    return nil
                }
                if lower.hasPrefix("libswift") || ignoredDylibAndFrameworkNames.contains(lower) {
                    return nil
                }
                if FileManager.default.fileExists(atPath: url.appendingPathComponent(".troll-fools").path) {
                    return nil
                }
                if lower.hasSuffix(".framework") || lower.hasSuffix(".dylib") {
                    return name
                }
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
                if values?.isRegularFile == true && !name.contains(".") {
                    return name
                }
                return nil
            }

        let priority = ["ProtobufLite3.framework", "ProtobufLite2.framework", "ProtobufLite.framework"]
        return names.sorted { lhs, rhs in
            let lhsRank = priority.firstIndex(of: lhs) ?? priority.count
            let rhsRank = priority.firstIndex(of: rhs) ?? priority.count
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            return lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
    }

    /// Resolves the frameworks the main executable links **directly** and returns
    /// the smallest one that is not encrypted.
    ///
    /// This only reads the executable's own load commands and then stats a handful
    /// of files, instead of walking `Frameworks/` and parsing every Mach-O in it.
    fileprivate func firstAvailableLinkedMachO(_ executableURL: URL) -> URL? {
        guard let dylibs = try? loadedDylibsOfMachO(executableURL) else {
            return nil
        }

        DDLogInfo("Main executable is encrypted, \(dylibs.count) linked dylibs to resolve", ddlog: logger)

        let frameworksPrefix = frameworksDirectoryURL.path + "/"
        var candidates: [(url: URL, size: Int)] = []

        for dylib in dylibs {
            guard dylib.hasPrefix("@rpath/") || dylib.hasPrefix("@executable_path/") else { continue }
            guard let url = resolveLoadCommand(dylib), url.path.hasPrefix(frameworksPrefix) else { continue }

            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? Int.max
            candidates.append((url, size))
        }

        // Smallest first: the chosen binary is copied, patched and re-signed later,
        // and all of that work is linear in file size.
        candidates.sort { $0.size < $1.size }

        // Walk every candidate, not just the first few: this list only holds the
        // frameworks the executable links directly (a few dozen), and checking one
        // is just a header + load-command read. Bailing out early used to drop us
        // into the full Frameworks/ scan — hundreds of files, each parsed
        // recursively — which is exactly what made Douyin slow.
        var checked = 0
        for candidate in candidates {
            checked += 1
            if (try? isProtectedMachO(candidate.url)) == false {
                let sizeText = candidate.size == Int.max
                    ? "unknown"
                    : ByteCountFormatter.string(fromByteCount: Int64(candidate.size), countStyle: .file)
                DDLogInfo(
                    "Injecting into linked framework: \(candidate.url.lastPathComponent) (\(sizeText)), checked \(checked)/\(candidates.count)",
                    ddlog: logger
                )
                return candidate.url
            }
        }

        DDLogInfo("No usable linked framework among \(candidates.count) candidates, falling back to full scan", ddlog: logger)
        return nil
    }

    /// 选择注入目标，按风险从低到高：
    /// 1. 主程序未加密 → 只注主程序（必被加载）。
    /// 2. 主程序加密 → 取主程序**直接链接**的第一个可用框架，它一定会被 dyld 加载。
    /// 3. 都找不到 → 退回 Frameworks/ 中的全部可用候选，逐个插入 load command。
    fileprivate func locateAvailableMachOs() throws -> [URL] {
        // Fast path: a decrypted main executable is always loaded by dyld, so it is
        // both the safest and by far the cheapest target. Without this check every
        // injection enumerated and parsed every Mach-O under Frameworks/ — hundreds
        // of files on large apps — only to inject the main binary in the end.
        if let executableURL = try? locateExecutableInBundle(bundleURL) {
            if (try? isProtectedMachO(executableURL)) == false {
                DDLogInfo("Main executable is available, injecting into: \(executableURL.lastPathComponent)", ddlog: logger)
                return [executableURL]
            }

            // The main executable is encrypted (App Store builds), so it cannot be
            // patched. Pick a framework it links directly instead: dyld always loads
            // those. Resolving them from the executable's own load commands avoids
            // enumerating and parsing every Mach-O under Frameworks/ — on Douyin
            // that directory holds hundreds of frameworks and the scan alone took
            // most of the injection time.
            if let linkedMachO = firstAvailableLinkedMachO(executableURL) {
                return [linkedMachO]
            }
        }

        let allMachOs = try frameworkMachOsInBundle(bundleURL)

        DDLogInfo("Mach-O scan: \(allMachOs.count) candidates in \(bundleURL.lastPathComponent)", ddlog: logger)

        var availableMachOs: [URL] = []
        var encryptedCount = 0
        var unreadableCount = 0
        for (index, machO) in allMachOs.enumerated() {
            let fileSize = (try? machO.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(fileSize), countStyle: .file)

            do {
                let isProtected = try isProtectedMachO(machO)
                if isProtected {
                    encryptedCount += 1
                    DDLogInfo("  [\(index + 1)/\(allMachOs.count)] ENCRYPTED \(machO.lastPathComponent) (\(sizeStr))", ddlog: logger)
                } else {
                    DDLogInfo("  [\(index + 1)/\(allMachOs.count)] AVAILABLE \(machO.lastPathComponent) (\(sizeStr))", ddlog: logger)
                    availableMachOs.append(machO)
                }
            } catch {
                unreadableCount += 1
                DDLogError("  [\(index + 1)/\(allMachOs.count)] UNREADABLE \(machO.lastPathComponent) (\(sizeStr)): \(error)", ddlog: logger)
            }
        }

        // 主程序加密，退一步：注入主程序**直接链接**的框架。dyld 一定会加载它，
        // 比盲选 Frameworks/ 里的第一个安全，也不会像全量注入那样改动几十个二进制。
        if let executableURL = try? locateExecutableInBundle(bundleURL) {
            for dylib in (try? loadedDylibsOfMachO(executableURL)) ?? [] {
                let name = URL(fileURLWithPath: dylib).lastPathComponent
                guard !name.isEmpty else { continue }

                if let linkedMachO = availableMachOs.first(where: {
                    $0.lastPathComponent == name &&
                        $0.pathComponents.suffix(2).first == "\(name).framework"
                }) {
                    DDLogInfo("Injecting into linked framework: \(linkedMachO.lastPathComponent)", ddlog: logger)
                    return [linkedMachO]
                }
            }
        }

        if availableMachOs.isEmpty {
            DDLogError(
                "No available Mach-O found: \(encryptedCount) encrypted, \(unreadableCount) unreadable, \(allMachOs.count - encryptedCount - unreadableCount) unavailable",
                ddlog: logger
            )
        } else {
            DDLogInfo("Selected \(availableMachOs.count) Mach-Os: \(availableMachOs.map { $0.lastPathComponent })", ddlog: logger)
        }

        return availableMachOs
    }

    fileprivate static func findResource(_ name: String, fileExtension: String) -> URL {
        if let url = Bundle.main.url(forResource: name, withExtension: fileExtension) {
            return url
        }
        if let firstArg = ProcessInfo.processInfo.arguments.first {
            let execURL = URL(fileURLWithPath: firstArg)
                .deletingLastPathComponent()
                .appendingPathComponent(name)
                .appendingPathExtension(fileExtension)
            if FileManager.default.isReadableFile(atPath: execURL.path) {
                return execURL
            }
        }
        if let tfProxy = LSApplicationProxy(forIdentifier: Constants.gAppIdentifier),
           let tfBundleURL = tfProxy.bundleURL()
        {
            let execURL = tfBundleURL
                .appendingPathComponent(name)
                .appendingPathExtension(fileExtension)
            if FileManager.default.isReadableFile(atPath: execURL.path) {
                return execURL
            }
        }
        fatalError("Unable to locate resource \(name)")
    }
}
