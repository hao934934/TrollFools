//
//  FilterOptions.swift
//  TrollFools
//
//  Created by 82Flex on 2024/10/30.
//

import Foundation

/// Which injection hosts the plug-in list should show.
enum PlugInInjectionMode: String, CaseIterable, Identifiable {
    case all
    case advanced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部插件"
        case .advanced: return "只看高级注入"
        }
    }
}

struct FilterOptions: Hashable {
    var searchKeyword = ""
    /// 默认列出全部插件；「自动注入」的条目只是不再挂胶囊标签，
    /// 需要单独查看手动指定宿主的那批时，右上角菜单切到「只看高级注入」。
    var injectionMode: PlugInInjectionMode = .all

    var isSearching: Bool { !searchKeyword.isEmpty }

    var isFiltering: Bool { isSearching || injectionMode != .all }

    mutating func reset() {
        searchKeyword = ""
    }
}
