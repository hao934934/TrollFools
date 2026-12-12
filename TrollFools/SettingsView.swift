//
//  SettingsView.swift
//  TrollFools
//
//  Created by Lessica on 2024/7/28.
//

import SwiftUI

struct SettingsView: View {
    let app: App

    init(_ app: App) {
        self.app = app
        _useWeakReference = AppStorage(wrappedValue: true, "UseWeakReference-\(app.bid)")
        _preferMainExecutable = AppStorage(wrappedValue: false, "PreferMainExecutable-\(app.bid)")
        _useFrameworkEnumerationFallback = AppStorage(wrappedValue: true, "UseFrameworkEnumerationFallback-\(app.bid)")
        _injectStrategy = AppStorage(wrappedValue: .lexicographic, "InjectStrategy-\(app.bid)")
        _pathStyle = AppStorage(wrappedValue: .executablePath, "PathStyle-\(app.bid)")
        _useAdvancedInjection = AppStorage(wrappedValue: false, InjectorV3.advancedInjectionStorageKey(for: app.bid))
        _useSmartInjection = AppStorage(wrappedValue: true, InjectorV3.smartInjectionStorageKey(for: app.bid))
    }

    @AppStorage var useWeakReference: Bool
    @AppStorage var preferMainExecutable: Bool
    @AppStorage var useFrameworkEnumerationFallback: Bool
    @AppStorage var injectStrategy: InjectorV3.Strategy
    @AppStorage var pathStyle: InjectorV3.PathStyle
    @AppStorage var useAdvancedInjection: Bool
    @AppStorage var useSmartInjection: Bool

    @StateObject var viewControllerHost = ViewControllerHost()

    var body: some View {
        NavigationView {
            Form {
                Section {
                    Toggle(isOn: $useAdvancedInjection) {
                        settingLabel(NSLocalizedString("Advanced Injection", comment: ""),
                                     systemImage: "arrow.down.app.fill",
                                     tint: Color.accentColor)
                    }
                    if useAdvancedInjection {
                        Toggle(isOn: $useSmartInjection) {
                            settingLabel(NSLocalizedString("Smart Mode", comment: ""),
                                         systemImage: "sparkles",
                                         tint: Color.accentColor.opacity(0.86))
                        }
                    }
                    Picker(selection: $injectStrategy) {
                        ForEach(InjectorV3.Strategy.allCases, id: \.self) { strategy in
                            Text(strategy.localizedDescription).tag(strategy)
                        }
                    } label: {
                        settingLabel(NSLocalizedString("Injection Strategy", comment: ""),
                                     systemImage: "list.bullet.indent",
                                     tint: Color.accentColor.opacity(0.74))
                    }
                    Picker(selection: $pathStyle) {
                        ForEach(InjectorV3.PathStyle.allCases, id: \.self) { style in
                            Text(style.localizedDescription).tag(style)
                        }
                    } label: {
                        settingLabel(NSLocalizedString("Plug-in Path Style", comment: ""),
                                     systemImage: "point.3.connected.trianglepath.dotted",
                                     tint: Color.accentColor.opacity(0.62))
                    }
                } header: {
                    Text(NSLocalizedString("Injection", comment: ""))
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        paddedHeaderFooterText(NSLocalizedString("When enabled, plug-ins default to ProtobufLite. If ProtobufLite3 is present, they default to that instead. Plug-ins that do not need it stay on the main executable. Smart Mode reuses each plug-in’s first choice next time without asking.", comment: ""))
                        paddedHeaderFooterText(NSLocalizedString("Choose how TrollFools tries possible targets. If the plug-in does not work as expected, try another option.", comment: ""))
                        paddedHeaderFooterText(NSLocalizedString("How the plug-in path is written into the app. Both point at the same file, but a few apps only accept one of them. If a plug-in is injected yet never loads, try the other option.", comment: ""))
                    }
                }

                Section {
                    Toggle(isOn: $useFrameworkEnumerationFallback) {
                        settingLabel(NSLocalizedString("Enable Compatibility Fallback", comment: ""),
                                     systemImage: "shield.lefthalf.filled",
                                     tint: Color(.systemGreen))
                    }
                    Toggle(isOn: $preferMainExecutable) {
                        settingLabel(NSLocalizedString("Prefer Main Executable", comment: ""),
                                     systemImage: "plus.circle.fill",
                                     tint: Color(.systemGreen).opacity(0.86))
                    }
                    Toggle(isOn: $useWeakReference) {
                        settingLabel(NSLocalizedString("Use Weak Reference", comment: ""),
                                     systemImage: "link",
                                     tint: Color(.systemGreen).opacity(0.72))
                    }
                } header: {
                    Text(NSLocalizedString("Compatibility", comment: ""))
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        paddedHeaderFooterText(NSLocalizedString("If needed, TrollFools will use a compatibility mode to improve success rate. Keeping this on is recommended.", comment: ""))
                        paddedHeaderFooterText(NSLocalizedString("Try the app’s main file first. Turn this on when the plug-in does not seem active.", comment: ""))
                        paddedHeaderFooterText(NSLocalizedString("Controls whether the app crashes when the plug-in cannot be found. Keeping this on can reduce unexpected crashes in some scenarios, but the plug-in will not work in those cases.", comment: ""))
                    }
                }
            }
            .navigationTitle(NSLocalizedString("Advanced Settings", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .onViewWillAppear {
                viewControllerHost.viewController = $0
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        // 让列表行同步「高级注入」的新状态，否则左滑开关会显示旧值。
                        app.reload()
                        viewControllerHost.viewController?.dismiss(animated: true)
                    } label: {
                        Text(NSLocalizedString("Done", comment: ""))
                    }
                }
            }
        }
    }

    private func settingLabel(_ title: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint)
                    .frame(width: 28, height: 28)

                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
            }

            Text(title)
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
