//
//  InjectorV3+Inject.swift
//  TrollFools
//
//  Created by 82Flex on 2025/1/10.
//

import CocoaLumberjackSwift
import Foundation

// MARK: - Injection Target Overrides

/// Per-app plug-in → Mach-O overrides, the equivalent of injectipa's
/// `-j /path/plugin.dylib:SomeFramework` advanced injection.
///
/// Some plug-ins only work when their load command lands in one specific
/// framework (e.g. a tweak that hooks a symbol living in `ProtobufLite.framework`);
/// injecting into the main executable or whatever TrollFools picks automatically
/// leaves them silently inactive. The choice is stored as a bundle-relative path,
/// so it survives an app update: `Frameworks/X.framework/X` keeps pointing at the
/// same place in the freshly installed bundle.
final class InjectionTargetStore {
    static let shared = InjectionTargetStore()

    private let defaultsKey = "InjectionTargetsByApp"
    private let defaults = UserDefaults.standard

    private func load() -> [String: [String: String]] {
        guard let data = defaults.data(forKey: defaultsKey),
              let object = try? JSONDecoder().decode([String: [String: String]].self, from: data)
        else {
            return [:]
        }
        return object
    }

    private func save(_ object: [String: [String: String]]) {
        guard let data = try? JSONEncoder().encode(object) else { return }
        defaults.set(data, forKey: defaultsKey)
    }

    func relativePaths(bid: String) -> [String: String] {
        guard !bid.isEmpty else { return [:] }
        return load()[bid] ?? [:]
    }

    func relativePath(bid: String, plugInName: String) -> String? {
        relativePaths(bid: bid)[plugInName]
    }

    func setRelativePath(_ path: String?, bid: String, plugInName: String) {
        guard !bid.isEmpty, !plugInName.isEmpty else { return }

        var all = load()
        var perApp = all[bid] ?? [:]

        if let path, !path.isEmpty {
            perApp[plugInName] = path
        } else {
            perApp.removeValue(forKey: plugInName)
        }

        if perApp.isEmpty {
            all.removeValue(forKey: bid)
        } else {
            all[bid] = perApp
        }
        save(all)
    }

    func displayName(bid: String, plugInName: String) -> String? {
        guard let path = relativePath(bid: bid, plugInName: plugInName) else { return nil }
        return (path as NSString).lastPathComponent
    }
}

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

    // MARK: - Instance Methods

    func inject(_ assetURLs: [URL], shouldPersist: Bool) throws {
        didUseMachOEnumerationFallback = false
        let preparedAssetURLs = try preprocessAssets(assetURLs)

        precondition(!preparedAssetURLs.isEmpty, "No asset to inject.")
        terminateApp()

        try injectBundles(preparedAssetURLs
            .filter { $0.pathExtension.lowercased() == "bundle" })

        try injectDylibsAndFrameworks(preparedAssetURLs
            .filter { $0.pathExtension.lowercased() == "dylib" || $0.pathExtension.lowercased() == "framework" })

        if shouldPersist {
            try persist(preparedAssetURLs)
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

    fileprivate func injectDylibsAndFrameworks(_ assetURLs: [URL]) throws {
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
            try applyCoreTrustBypass($0)
        }
        lap("prepare-plug-ins")

        let substrateFwkURL = try prepareSubstrate()
        lap("substrate")

        let targetGroups = resolveInjectionTargets(for: assetURLs)
        lap("locate-targets")
        guard !targetGroups.isEmpty else {
            DDLogError("All Mach-Os are protected", ddlog: logger)

            throw Error.generic(NSLocalizedString("No eligible framework found.\n\nIt is usually not a bug with TrollFools itself, but rather with the target app. You may re-install that from App Store. You can’t use TrollFools with apps installed via “Asspp” or tweaks like “NoAppThinning”.", comment: ""))
        }

        let targetMachOs = targetGroups.map { $0.target }
        DDLogInfo("Best matched Mach-Os (\(targetMachOs.count)): \(targetMachOs.map { $0.lastPathComponent })", ddlog: logger)

        let resourceURLs: [URL] = [substrateFwkURL] + assetURLs
        try copyfiles(resourceURLs)
        lap("copy-resources")

        var preparedTargets: [URL] = []
        do {
            for group in targetGroups {
                try makeAlternate(group.target)
                preparedTargets.append(group.target)
                lap("backup")

                try insertLoadCommandsOfAssets(group.assets, to: group.target)
                lap("patch-load-commands")

                try applyCoreTrustBypass(group.target)
                lap("re-sign")
            }
        } catch {
            for target in preparedTargets.reversed() {
                try? restoreAlternate(target)
            }
            try? batchRemove(resourceURLs)
            throw error
        }

        let totalMS = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1000)
        recordInjectedTargets(targetMachOs)
        DDLogInfo(
            "Inject timing: \(targetMachOs.map { $0.lastPathComponent }.joined(separator: ",")) (total \(totalMS) ms, targets \(targetMachOs.count))",
            ddlog: logger
        )
    }

    // MARK: - Core Trust

    fileprivate func applyCoreTrustBypass(_ target: URL) throws {
        let isFramework = checkIsBundle(target)

        let machO: URL
        if isFramework {
            machO = try locateExecutableInBundle(target)
        } else {
            machO = target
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
        var name = "@rpath/"

        if checkIsBundle(assetURL) {
            precondition(assetURL.pathExtension == "framework", "Invalid framework: \(assetURL.path)")
            let machO = try locateExecutableInBundle(assetURL)
            name += machO.pathComponents.suffix(2).joined(separator: "/") // @rpath/XXX.framework/XXX
            precondition(name.contains(".framework/"), "Invalid framework name: \(name)")
        } else {
            precondition(assetURL.pathExtension == "dylib", "Invalid dylib: \(assetURL.path)")
            name += assetURL.lastPathComponent
            precondition(name.hasSuffix(".dylib"), "Invalid dylib name: \(name)") // @rpath/XXX.dylib
        }

        return name
    }

    /// 把同一批插件一次写进一个 Mach-O。
    ///
    /// 旧实现是「每个插件各插一次 rpath、各读一遍 load commands、各跑一次
    /// install_name_tool」：一个二进制要被完整重写 2N 次，插件越多越慢。
    /// 现在 dylib 命令由 `insert_dylib` 逐个插入（工具限制），rpath 与路径
    /// 改写合并成一次 install_name_tool，省掉一次全量重写和一次重签。
    fileprivate func insertLoadCommandsOfAssets(_ assetURLs: [URL], to target: URL) throws {
        let names = try assetURLs.map { try loadCommandNameOfAsset($0) }
        guard !names.isEmpty else {
            return
        }

        // `insert_dylib` only takes one name per run, so the insertions themselves
        // stay per-asset. Everything else — adding the runtime path and rewriting
        // the already-loaded paths — goes into a single `install_name_tool` call,
        // which saves one full rewrite plus one re-signature of the target.
        try cmdInsertLoadCommandsDylib(target, names: names, weak: useWeakReference)
        try cmdApplyLoadCommandEdits(target, names: names, runtimePath: "@executable_path/Frameworks")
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

    /// Groups plug-ins by the Mach-O they should be written into.
    ///
    /// A plug-in with an explicit target from `InjectionTargetStore` goes to that
    /// binary; everything else keeps the automatic choice. Grouping matters: the
    /// point of batching is to patch one binary once, so two plug-ins aimed at
    /// the same framework still share a single pass over the file.
    fileprivate func resolveInjectionTargets(for assetURLs: [URL]) -> [(target: URL, assets: [URL])] {
        let overrides = InjectionTargetStore.shared.relativePaths(bid: appID)
        var groups: [(target: URL, assets: [URL])] = []
        var automaticAssets: [URL] = []

        for assetURL in assetURLs {
            guard let relativePath = overrides[assetURL.lastPathComponent] else {
                automaticAssets.append(assetURL)
                continue
            }

            let targetURL = bundleURL.appendingPathComponent(relativePath)
            let isUsable = FileManager.default.fileExists(atPath: targetURL.path)
                && (try? isProtectedMachO(targetURL)) == false

            guard isUsable else {
                DDLogWarn(
                    "Custom injection target is unavailable for \(assetURL.lastPathComponent): \(relativePath), falling back",
                    ddlog: logger
                )
                automaticAssets.append(assetURL)
                continue
            }

            if let index = groups.firstIndex(where: { $0.target.path == targetURL.path }) {
                groups[index].assets.append(assetURL)
            } else {
                DDLogInfo(
                    "Custom injection target for \(assetURL.lastPathComponent): \(relativePath)",
                    ddlog: logger
                )
                groups.append((target: targetURL, assets: [assetURL]))
            }
        }

        guard !automaticAssets.isEmpty else {
            return groups
        }

        let automaticTargets = (try? locateAvailableMachOs()) ?? []
        if automaticTargets.isEmpty {
            DDLogError("All Mach-Os are protected", ddlog: logger)
        }

        for target in automaticTargets {
            if let index = groups.firstIndex(where: { $0.target.path == target.path }) {
                groups[index].assets.append(contentsOf: automaticAssets)
            } else {
                groups.append((target: target, assets: automaticAssets))
            }
        }

        return groups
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
