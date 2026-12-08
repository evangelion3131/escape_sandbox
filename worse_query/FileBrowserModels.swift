//  FileBrowserModels.swift
//  worse_query
//
//  Created by Taj C on 8/20/26.
//

import Foundation

// MARK: - WQItem

class WQItem: NSObject {
    var path: String
    var name: String
    var isDir: Bool
    var isRegular: Bool
    var size: UInt64
    var label: String?
    var bundleID: String?
    var identity: String?
    var modDate: Date?

    var displayName: String {
        return label ?? name
    }

    init(path: String, name: String, isDir: Bool = false, isRegular: Bool = false,
         size: UInt64 = 0, label: String? = nil, bundleID: String? = nil,
         identity: String? = nil, modDate: Date? = nil) {
        self.path = path
        self.name = name
        self.isDir = isDir
        self.isRegular = isRegular
        self.size = size
        self.label = label
        self.bundleID = bundleID
        self.identity = identity
        self.modDate = modDate
        super.init()
    }

    convenience init(stat: stat, path: String) {
        let name = (path as NSString).lastPathComponent
        let isDir = stat.st_mode & S_IFMT == S_IFDIR
        let isRegular = stat.st_mode & S_IFMT == S_IFREG
        self.init(path: path, name: name, isDir: isDir, isRegular: isRegular,
                  size: UInt64(stat.st_size),
                  modDate: Date(timeIntervalSince1970: TimeInterval(stat.st_mtimespec.tv_sec)))
    }
}

// MARK: - WQSortKey

enum WQSortKey: String, CaseIterable, Codable {
    case name
    case dateModified
    case dateCreated
    case size
}

// MARK: - WQSortDirection

enum WQSortDirection: String, CaseIterable, Codable {
    case ascending
    case descending
}

// MARK: - WQContainerFilter

enum WQContainerFilter: String, CaseIterable, Codable {
    case all
    case apple
    case other
    case backedUp
}

// MARK: - WQViewKind

enum WQViewKind: String, CaseIterable, Codable {
    case plist
    case hex
    case sqlite
    case media
    case text
}

// MARK: - WQSortState

final class WQSortState: NSObject {
    static let shared = WQSortState()

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let sortKey = "wqSortKey"
        static let ascending = "wqSortAscending"
        static let foldersFirst = "wqSortFoldersFirst"
        static let containerFilter = "wqContainerFilter"
    }

    var sortKey: WQSortKey {
        get {
            guard let raw = defaults.string(forKey: Keys.sortKey),
                  let key = WQSortKey(rawValue: raw) else { return .name }
            return key
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.sortKey) }
    }

    var ascending: Bool {
        get { defaults.bool(forKey: Keys.ascending) }
        set { defaults.set(newValue, forKey: Keys.ascending) }
    }

    var foldersFirst: Bool {
        get { defaults.bool(forKey: Keys.foldersFirst) }
        set { defaults.set(newValue, forKey: Keys.foldersFirst) }
    }

    var containerFilter: WQContainerFilter {
        get {
            guard let raw = defaults.string(forKey: Keys.containerFilter),
                  let filter = WQContainerFilter(rawValue: raw) else { return .all }
            return filter
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.containerFilter) }
    }

    private override init() {
        super.init()
        if defaults.object(forKey: Keys.ascending) == nil {
            ascending = true
        }
        if defaults.object(forKey: Keys.foldersFirst) == nil {
            foldersFirst = true
        }
        if defaults.object(forKey: Keys.containerFilter) == nil {
            containerFilter = .all
        }
    }
}

// MARK: - Sorting

func wq_sort_items(_ items: [WQItem]) -> [WQItem] {
    let state = WQSortState.shared
    let sorted = items.sorted { lhs, rhs in
        if state.foldersFirst && lhs.isDir != rhs.isDir {
            return lhs.isDir
        }

        switch state.sortKey {
        case .name:
            let l = lhs.displayName
            let r = rhs.displayName
            return state.ascending ? l.localizedCompare(r) == .orderedAscending
                                   : l.localizedCompare(r) == .orderedDescending
        case .dateModified:
            let l = lhs.modDate ?? .distantPast
            let r = rhs.modDate ?? .distantPast
            return state.ascending ? l < r : l > r
        case .dateCreated:
            return state.ascending ? lhs.name < rhs.name : lhs.name > rhs.name
        case .size:
            return state.ascending ? lhs.size < rhs.size : lhs.size > rhs.size
        }
    }
    return sorted
}

// MARK: - Size formatting

func wq_size_text(_ bytes: UInt64) -> String {
    let units = ["B", "KB", "MB", "GB", "TB"]
    var value = Double(bytes)
    var unit = 0
    while value >= 1024 && unit < units.count - 1 {
        value /= 1024
        unit += 1
    }
    if unit == 0 {
        return String(format: "%lld %@", bytes, units[unit])
    }
    return String(format: "%.2f %@", value, units[unit])
}

// MARK: - Index letter

func wq_index_letter(_ string: String) -> String {
    let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first = trimmed.first else { return "#" }
    if first.isLetter {
        return String(first).uppercased()
    }
    return "#"
}
