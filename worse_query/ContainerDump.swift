//
//  ContainerDump.swift
//  worse_query
//
//  Walks and extracts files from a target container path that is
//  readable through a live sandbox extension (see worse_query.m).
//  Pure Swift; no bridging header required.
//

import Foundation

struct ContainerDumpNode {
    let name: String
    let relativePath: String   // path relative to the walk root
    let isDirectory: Bool
    let size: UInt64
}

enum ContainerDump {
    /// Recursion cap for directory walks.
    static let maxDepth = 12

    /// Recursively enumerates a container root.
    /// - Parameters:
    ///   - rootPath: absolute path to walk (must be readable through a live sandbox extension).
    ///   - maxFiles: stop after this many regular files; 0 = unlimited.
    /// - Returns: nodes encountered, directories before their contents, alphabetical order.
    nonisolated static func walk(_ rootPath: String, maxFiles: Int = 0) -> [ContainerDumpNode] {
        var nodes: [ContainerDumpNode] = []
        var fileCount = 0

        func visit(_ dirPath: String, relative: String, depth: Int) {
            guard depth < maxDepth else {
                print("dump: depth limit hit: \(dirPath)")
                return
            }
            guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dirPath).sorted() else {
                print("dump: cannot read: \(dirPath)")
                return
            }
            for name in entries {
                if maxFiles > 0 && fileCount >= maxFiles { return }
                let full = (dirPath as NSString).appendingPathComponent(name)
                let rel = relative.isEmpty ? name : relative + "/" + name
                let values = try? URL(fileURLWithPath: full).resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
                let isDirectory = values?.isDirectory ?? false
                let isFile = values?.isRegularFile ?? false
                if isDirectory {
                    nodes.append(ContainerDumpNode(name: name, relativePath: rel, isDirectory: true, size: 0))
                    visit(full, relative: rel, depth: depth + 1)
                } else if isFile {
                    let size = UInt64(clamping: values?.fileSize ?? 0)
                    nodes.append(ContainerDumpNode(name: name, relativePath: rel, isDirectory: false, size: size))
                    fileCount += 1
                }
                // symlinks and special files are skipped
            }
        }

        visit(rootPath, relative: "", depth: 0)
        return nodes
    }

    /// Copies every regular file under `rootPath` into `destRoot`, preserving relative layout.
    /// Symlinks are never followed. Files already present at the destination with the same
    /// size are skipped (resume support).
    /// - Parameter progress: called roughly every 5 files with (scanned, copied); return false to stop.
    nonisolated static func extract(_ rootPath: String,
                                    destRoot: String,
                                    maxFiles: Int = 0,
                                    progress: ((Int, Int) -> Bool)? = nil) -> (copied: Int, skipped: Int, failed: Int, bytes: UInt64) {
        let fm = FileManager.default
        var copied = 0
        var skipped = 0
        var failed = 0
        var bytes: UInt64 = 0
        var scanned = 0
        var stopped = false

        func visit(_ dirPath: String, relative: String, depth: Int) {
            guard !stopped else { return }
            guard depth < maxDepth else {
                print("dump: depth limit hit: \(dirPath)")
                return
            }
            guard let entries = try? fm.contentsOfDirectory(atPath: dirPath).sorted() else {
                print("dump: cannot read: \(dirPath)")
                return
            }
            for name in entries {
                if stopped { return }
                if maxFiles > 0 && copied + skipped >= maxFiles { return }
                let full = (dirPath as NSString).appendingPathComponent(name)
                let rel = relative.isEmpty ? name : relative + "/" + name
                let values = try? URL(fileURLWithPath: full).resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
                let isDirectory = values?.isDirectory ?? false
                let isFile = values?.isRegularFile ?? false
                if isDirectory {
                    let destDir = (destRoot as NSString).appendingPathComponent(rel)
                    try? fm.createDirectory(atPath: destDir, withIntermediateDirectories: true)
                    visit(full, relative: rel, depth: depth + 1)
                } else if isFile {
                    scanned += 1
                    let size = UInt64(clamping: values?.fileSize ?? 0)
                    let destFile = (destRoot as NSString).appendingPathComponent(rel)
                    if let destAttrs = try? fm.attributesOfItem(atPath: destFile),
                       (destAttrs[.size] as? NSNumber)?.uint64Value == size {
                        skipped += 1
                    } else {
                        try? fm.removeItem(atPath: destFile)
                        do {
                            try fm.copyItem(atPath: full, toPath: destFile)
                            copied += 1
                            bytes += size
                        } catch {
                            failed += 1
                            print("dump: copy failed: \(full) (\(error.localizedDescription))")
                        }
                    }
                    if scanned % 5 == 0, let progress, !progress(scanned, copied) {
                        stopped = true
                        return
                    }
                }
            }
        }

        visit(rootPath, relative: "", depth: 0)
        return (copied, skipped, failed, bytes)
    }
}