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
    case standard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部插件"
        case .advanced: return "只看高级注入"
        case .standard: return "只看默认注入"
        }
    }
}

struct FilterOptions: Hashable {
    var searchKeyword = ""
    var injectionMode: PlugInInjectionMode = .all

    var isSearching: Bool { !searchKeyword.isEmpty }

    var isFiltering: Bool { isSearching || injectionMode != .all }

    mutating func reset() {
        searchKeyword = ""
    }
}
