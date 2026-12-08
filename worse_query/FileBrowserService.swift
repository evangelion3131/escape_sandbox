import Foundation

final class FileBrowserService {
    static let shared = FileBrowserService()

    private init() {}

    var appGroup: String? {
        guard let cStr = worse_query_app_group() else { return nil }
        return String(cString: cStr, encoding: .utf8)
    }

    func consumeExtension(for path: String) -> Int64? {
        guard !path.isEmpty else { return nil }
        let handle = worse_query(path, false, false)
        return handle >= 0 ? handle : nil
    }

    func releaseExtension(handle: Int64) {
        worse_query_release(handle)
    }

    func listDirectory(at path: String) -> [WQItem]? {
        let resolved = resolveAppGroupPath(path)
        guard let rootHandle = consumeExtension(for: resolved) else { return nil }
        defer { releaseExtension(handle: rootHandle) }

        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: resolved).sorted() else {
            return nil
        }

        let mapSize = Self.containerMapSize()
        var items: [WQItem] = []
        var dirCount = 0, cheap = 0, viaExtension = 0, failed = 0
        var firstFail: String?

        // Per-container resolution can grant a token per folder; silence the C
        // log so it neither floods the pipe nor makes the run look like a loop.
        worse_query_set_quiet(1)
        defer { worse_query_set_quiet(0) }
        for name in entries {
            // The container metadata plist is what we read for names — don't list it.
            guard name != Self.containerMetadataFileName else { continue }
            let fullPath = (resolved as NSString).appendingPathComponent(name)
            var statBuf = stat()
            guard lstat(fullPath, &statBuf) == 0 else { continue }
            let item = WQItem(stat: statBuf, path: fullPath)
            // A container directory (App Group / app data / extension) stores its
            // real identifier (group id or bundle id) in a metadata plist next to it.
            // Surface that instead of leaving the raw UUID as the only name.
            if item.isDir {
                dirCount += 1
                if let ident = Self.containerLabel(at: fullPath) {
                    cheap += 1
                    item.label = ident
                    item.bundleID = ident
                } else if let ident = containerLabelWithOwnExtension(at: fullPath) {
                    viaExtension += 1
                    item.label = ident
                    item.bundleID = ident
                } else {
                    failed += 1
                    if firstFail == nil {
                        firstFail = "\(name) exists=\(Self.metadataExists(at: fullPath))"
                    }
                }
            }
            items.append(item)
        }

        print("[wq] names v3 @ \(resolved): dirs=\(dirCount) map=\(mapSize) cheap=\(cheap) viaExt=\(viaExtension) failed=\(failed)\(firstFail.map { " first=[\($0)]" } ?? "")")
        return items
    }

    /// Resolve a container's identifier under a dedicated sandbox extension
    /// consumed for that container (WQFiles "grant then retry" pattern): the
    /// identifier xattr can require a token on the container, and the metadata
    /// plist is root-only. Works when the cheap, token-less path returns nil.
    private func containerLabelWithOwnExtension(at containerPath: String) -> String? {
        guard let handle = consumeExtension(for: containerPath) else { return nil }
        defer { releaseExtension(handle: handle) }
        if let ident = Self.containerLabel(at: containerPath) { return ident }
        return Self.containerMetadata(at: containerPath)?.identifier
    }

    // MARK: - Container names

    /// Recursively collect media files (images + video) under `path`. One
    /// sandbox extension for the root covers listing subfolders, so the whole
    /// tree is walked without a grant per folder. Bounded by `maxItems`.
    func collectMedia(at path: String, maxItems: Int = 3000, maxDepth: Int = 14, maxDirs: Int = 20000) -> [WQItem] {
        let resolved = resolveAppGroupPath(path)
        guard let handle = consumeExtension(for: resolved) else { return [] }
        defer { releaseExtension(handle: handle) }

        var results: [WQItem] = []
        var visitedDirs = 0
        func walk(_ dir: String, _ depth: Int) {
            if results.count >= maxItems || depth > maxDepth || visitedDirs >= maxDirs { return }
            visitedDirs += 1
            guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir).sorted() else { return }
            for name in entries {
                if results.count >= maxItems || visitedDirs >= maxDirs { return }
                if name == Self.containerMetadataFileName { continue }
                let full = (dir as NSString).appendingPathComponent(name)
                var st = stat()
                guard lstat(full, &st) == 0 else { continue }
                let kind = st.st_mode & S_IFMT
                if kind == S_IFDIR {
                    walk(full, depth + 1)
                } else if kind == S_IFREG, MediaKind.isMedia(name) {
                    results.append(WQItem(stat: st, path: full))
                }
            }
        }
        walk(resolved, 0)
        return results
    }


    struct ContainerMetadata {
        let identifier: String
        let bundleIdentifier: String?
        var containerClass: String?
    }

    static let containerMetadataFileName = ".com.apple.mobile_container_manager.metadata.plist"

    /// Resolve a container folder's identifier (group id / bundle id) through
    /// worse_query: the identifier xattr first, then a container-manager
    /// enumeration that needs no file permission. This works when the metadata
    /// plist is root-only and can't be read.
    static func containerLabel(at containerPath: String) -> String? {
        guard let raw = worse_query_label_for_path(containerPath) else { return nil }
        defer { free(UnsafeMutableRawPointer(mutating: raw)) }
        let identifier = String(cString: raw)
        return identifier.isEmpty ? nil : identifier
    }

    static func containerMapSize() -> UInt64 { worse_query_container_map_count() }

    static func metadataExists(at containerPath: String) -> Bool {
        let metaPath = (containerPath as NSString).appendingPathComponent(containerMetadataFileName)
        return FileManager.default.fileExists(atPath: metaPath)
    }

    /// Reads `.com.apple.mobile_container_manager.metadata.plist` from a container
    /// directory. `MCMMetadataIdentifier` is the App Group id for shared group
    /// containers, the bundle id for app-data containers, etc. Returns nil for
    /// ordinary folders (no metadata plist).
    static func containerMetadata(at containerPath: String) -> ContainerMetadata? {
        let metaPath = (containerPath as NSString)
            .appendingPathComponent(containerMetadataFileName)
        guard let data = readData(at: metaPath),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data, options: [], format: nil),
              let dict = plist as? [String: Any] else {
            return nil
        }

        // Prefer the explicit bundle id inside MCMMetadataInfo when present
        // (app / extension containers); otherwise fall back to the identifier.
        var bundleID: String?
        if let info = dict["MCMMetadataInfo"] as? [String: Any] {
            bundleID = info["MCMMetadataInfoCFBundleIdentifier"] as? String
                ?? info["CFBundleIdentifier"] as? String
        }

        guard let identifier = dict["MCMMetadataIdentifier"] as? String,
              !identifier.isEmpty else {
            return bundleID.map { ContainerMetadata(identifier: $0, bundleIdentifier: $0) }
        }

        return ContainerMetadata(
            identifier: identifier,
            bundleIdentifier: bundleID ?? identifier,
            containerClass: (dict["MCMMetadataContentClass"] as? NSNumber)?.stringValue
        )
    }

    /// Read bytes via FileManager, falling back to a raw POSIX open+read (some
    /// sandbox states allow open() while the higher-level API returns nil).
    static func readData(at path: String) -> Data? {
        if let data = FileManager.default.contents(atPath: path) { return data }
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var data = Data()
        let bufSize = 64 * 1024
        let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: bufSize)
        defer { buf.deallocate() }
        while true {
            let n = read(fd, buf, bufSize)
            if n > 0 { data.append(buf, count: n) }
            else if n == 0 { break }
            else if errno == EINTR { continue }
            else { return nil }
        }
        return data.isEmpty ? nil : data
    }


    func readFile(at path: String) -> Data? {
        let resolved = resolveAppGroupPath(path)
        guard let handle = consumeExtension(for: resolved) else { return nil }
        defer { releaseExtension(handle: handle) }

        return FileManager.default.contents(atPath: resolved)
    }

    func fileAttributes(at path: String) -> [FileAttributeKey: Any]? {
        let resolved = resolveAppGroupPath(path)
        guard let handle = consumeExtension(for: resolved) else { return nil }
        defer { releaseExtension(handle: handle) }

        return try? FileManager.default.attributesOfItem(atPath: resolved)
    }

    func createDirectory(at path: String) -> Bool {
        let resolved = resolveAppGroupPath(path)
        guard let handle = consumeExtension(for: resolved) else { return false }
        defer { releaseExtension(handle: handle) }

        return (try? FileManager.default.createDirectory(atPath: resolved, withIntermediateDirectories: true, attributes: nil)) != nil
    }

    func createFile(at path: String, contents: Data) -> Bool {
        let resolved = resolveAppGroupPath(path)
        let parent = (resolved as NSString).deletingLastPathComponent
        guard let handle = consumeExtension(for: parent) else { return false }
        defer { releaseExtension(handle: handle) }

        return FileManager.default.createFile(atPath: resolved, contents: contents, attributes: nil)
    }

    func removeItem(at path: String) -> Bool {
        let resolved = resolveAppGroupPath(path)
        guard let handle = consumeExtension(for: resolved) else { return false }
        defer { releaseExtension(handle: handle) }

        return (try? FileManager.default.removeItem(atPath: resolved)) != nil
    }

    func moveItem(from: String, to: String) -> Bool {
        let resolvedFrom = resolveAppGroupPath(from)
        let resolvedTo = resolveAppGroupPath(to)

        guard let fromHandle = consumeExtension(for: resolvedFrom) else { return false }
        defer { releaseExtension(handle: fromHandle) }

        let toParent = (resolvedTo as NSString).deletingLastPathComponent
        guard let toHandle = consumeExtension(for: toParent) else { return false }
        defer { releaseExtension(handle: toHandle) }

        return (try? FileManager.default.moveItem(atPath: resolvedFrom, toPath: resolvedTo)) != nil
    }

    func copyItem(from: String, to: String) -> Bool {
        let resolvedFrom = resolveAppGroupPath(from)
        let resolvedTo = resolveAppGroupPath(to)

        guard let fromHandle = consumeExtension(for: resolvedFrom) else { return false }
        defer { releaseExtension(handle: fromHandle) }

        let toParent = (resolvedTo as NSString).deletingLastPathComponent
        guard let toHandle = consumeExtension(for: toParent) else { return false }
        defer { releaseExtension(handle: toHandle) }

        return (try? FileManager.default.copyItem(atPath: resolvedFrom, toPath: resolvedTo)) != nil
    }

    func resolveAppGroupPath(_ path: String) -> String {
        let systemRoot = "/private/var/mobile/Containers/Shared/AppGroup/"
        guard path.hasPrefix(systemRoot) else { return path }

        guard let group = appGroup else { return path }
        let files = FileManager.default
        guard let groupURL = files.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            return path
        }
        let liveContainerRoot = groupURL.deletingLastPathComponent().path + "/"

        let suffix = path.dropFirst(systemRoot.count)
        if suffix.isEmpty {
            return liveContainerRoot
        } else {
            return liveContainerRoot + String(suffix)
        }
    }
}

/// Persistent media catalog, WQFiles-style: one recursive scan writes a JSON
/// index to the app's own container; later launches load it instead of
/// rescanning. Bounded by the same limits as `FileBrowserService.collectMedia`.
final class MediaIndex {
    static let shared = MediaIndex()
    private init() {}

    struct Entry: Codable {
        let path: String
        let size: UInt64
        let isVideo: Bool
        let mtime: Double
    }
    struct Store: Codable {
        let root: String
        let entries: [Entry]
    }

    private var url: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("wq-media-index.json")
    }

    func exists() -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func remove() { try? FileManager.default.removeItem(at: url) }

    func load() -> (root: String, items: [WQItem])? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let store: Store
        do {
            store = try JSONDecoder().decode(Store.self, from: data)
        } catch {
            print("[wq] media index decode failed: \(error.localizedDescription)")
            return nil
        }
        let items = store.entries.map { entry in
            WQItem(path: entry.path,
                   name: (entry.path as NSString).lastPathComponent,
                   isDir: false,
                   isRegular: true,
                   size: entry.size,
                   modDate: Date(timeIntervalSince1970: entry.mtime))
        }
        return (store.root, items)
    }

    func count() -> Int { load()?.items.count ?? 0 }

    func save(root: String, items: [WQItem]) {
        let store = Store(root: root, entries: items.map { item in
            Entry(path: item.path,
                  size: item.size,
                  isVideo: MediaKind.isVideo(item.path),
                  mtime: (item.modDate ?? Date()).timeIntervalSince1970)
        })
        guard let data = try? JSONEncoder().encode(store) else { return }
        do {
            try data.write(to: url, options: .atomic)
            print("[wq] media index saved: \(items.count) entries -> \(url.lastPathComponent)")
        } catch {
            print("[wq] media index save failed: \(error.localizedDescription)")
        }
    }
}
