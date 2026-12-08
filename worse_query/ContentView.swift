//  ContentView.swift
//  worse_query
//
//  Created by Taj C on 8/20/26.
//

import SwiftUI
import Foundation
import UIKit

struct ContentView: View {
    @StateObject private var console = Console()
    @State private var sandboxHandle: Int64?
    @State private var path = "/private/var/mobile/Containers/Shared/AppGroup/"
    @State private var navigationPath = NavigationPath()
    @State private var mediaPresented = false
    @State private var mediaItems: [WQItem] = []
    @State private var mediaBase = ""
    @State private var mediaAlert = false
    @State private var mediaLoading = false
    @State private var mediaCount = 0
    private let mediaRoot = "/private/var/mobile/Containers/Shared/AppGroup/"

    var body: some View {
        NavigationStack(path: $navigationPath) {
            Form {
                Section("Target Path") {
                    TextField("Target", text: $path)
                }
                .disabled(sandboxHandle ?? -255 > 0)
                .disableAutocorrection(true)
                .textInputAutocapitalization(.never)

                Section("Escape") {
                    Button("Consume Sandbox Extension") {
                        sandboxHandle = consumeExtension(path)
                    }
                    .disabled(path.isEmpty)
                    .disabled(sandboxHandle ?? -255 > 0)

                    Button("Release Sandbox Extension") {
                        releaseExtension(sandboxHandle ?? -255)
                        sandboxHandle = -255
                    }
                    .disabled(sandboxHandle ?? -255 < 0)
                }

                Section("Browser") {
                    Button("Browse Files") {
                        navigationPath.append(path)
                    }
                    .disabled(path.isEmpty || (sandboxHandle ?? -255) <= 0)
                }

                Section("Media") {
                    Button(mediaLoading ? "Scanning…" : "Preview All Media") {
                        loadMedia()
                    }
                    .disabled(path.isEmpty || mediaLoading)
                    Button("Rescan Media") {
                        rescanMedia()
                    }
                    .disabled(path.isEmpty || mediaLoading)
                    if mediaLoading {
                        ProgressView()
                    } else if mediaCount > 0 {
                        Text("\(mediaCount) media indexed")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Log") {
                    ScrollViewReader { proxy in
                        ScrollView {
                            Text(console.output)
                                .font(.system(.footnote, design: .monospaced))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id("bottom")
                        }
                        .frame(height: 240)
                        .onChange(of: console.output) { _, _ in
                            withAnimation {
                                proxy.scrollTo("bottom", anchor: .bottom)
                            }
                        }
                    }
                    Button("Clear") {
                        console.output = ""
                    }
                }
            }
            .navigationTitle("worse_query")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { target in
                DirectoryViewWrapper(path: target, title: "Browse Files", readOnly: false)
            }
            .onAppear() {
                console.start()
                logAppGroup()
                print("[wq] build v9 media-index-fix")
                ensureMediaIndex()
            }
            .fullScreenCover(isPresented: $mediaPresented) {
                MediaGridRepresentable(items: mediaItems, basePath: mediaBase)
                    .ignoresSafeArea()
            }
            .alert("No media files in this folder", isPresented: $mediaAlert) {
                Button("OK", role: .cancel) { }
            }
        }
    }

    func containerResolvedTarget(_ path: String) -> String {
        let systemRoot = "/private/var/mobile/Containers/Shared/AppGroup/"
        guard path.hasPrefix(systemRoot) else { return path }

        guard let cStr = worse_query_app_group() else { return path }
        let groupStr = String(cString: cStr, encoding: .utf8)
        free(UnsafeMutableRawPointer(mutating: cStr))
        guard let group = groupStr else { return path }
        let files = FileManager.default
        guard let groupURL = files.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            return path
        }
        let liveContainerRoot = groupURL
            .deletingLastPathComponent()
            .path + "/"

        let suffix = path.dropFirst(systemRoot.count)
        if suffix.isEmpty {
            return liveContainerRoot
        } else {
            return liveContainerRoot + suffix
        }
    }

    private func ensureMediaIndex() {
        // One recursive pass on first launch; later launches load the saved index.
        if let (_, items) = MediaIndex.shared.load() {
            mediaCount = items.count
            print("[wq] media index: loaded \(items.count)")
            return
        }
        buildMediaIndex(present: false)
    }

    private func buildMediaIndex(present: Bool) {
        guard !mediaLoading else { return }
        let target = mediaRoot
        mediaLoading = true
        print("[wq] media index: scanning \(target)")
        DispatchQueue.global(qos: .userInitiated).async {
            let media = FileBrowserService.shared.collectMedia(at: target)
            MediaIndex.shared.save(root: target, items: media)
            DispatchQueue.main.async {
                mediaLoading = false
                mediaCount = media.count
                print("[wq] media index: \(media.count) media under \(target)")
                if present {
                    if media.isEmpty {
                        mediaAlert = true
                    } else {
                        mediaItems = media
                        mediaBase = target
                        mediaPresented = true
                    }
                }
            }
        }
    }

    func loadMedia() {
        guard !mediaLoading else { return }
        if let (root, items) = MediaIndex.shared.load(), !items.isEmpty {
            let base = root.isEmpty ? mediaRoot : root
            print("[wq] media index: preview from disk, \(items.count) items, base=\(base)")
            mediaCount = items.count
            mediaItems = items
            mediaBase = base
            mediaPresented = true
            return
        }
        buildMediaIndex(present: true)
    }

    func rescanMedia() {
        MediaIndex.shared.remove()
        mediaCount = 0
        buildMediaIndex(present: true)
    }

    func consumeExtension(_ path: String) -> Int64 {
        if sandboxHandle ?? -255 > 0 {
            print("already consumed sandbox token!")
            return sandboxHandle ?? -255
        }

        let resolved = containerResolvedTarget(path)
        let handle = worse_query(resolved, false, false)
        switch handle {
        case -1: print("failed to access group!")
        case -2: print("failed to resolve functions!")
        case -3: print("failed to create query!")
        case -4: print("failed to create symlink!")
        case -5: print("query rejected!")
        case -6: print("kernel refused extension issue!")
        case -255: print("target doesn't exist!")
        default: print("handle: \(handle)")
        }
        return handle
    }

    func releaseExtension(_ handle: Int64) {
        if handle < 0 {
            print("sandbox extension hasn't been consumed!")
            return
        }
        worse_query_release(handle)
        print("released sandbox extension!")
    }

    func logAppGroup() {
        if let cStr = worse_query_app_group() {
            let groupStr = String(cString: cStr, encoding: .utf8)
            free(UnsafeMutableRawPointer(mutating: cStr))
            if let group = groupStr {
                print("App Group: \(group)")
                return
            }
        }
        print("App Group: NONE (check entitlements/provisioning)")
    }
}

struct DirectoryViewWrapper: UIViewControllerRepresentable {
    typealias UIViewControllerType = DirectoryViewController

    let path: String
    let title: String
    let readOnly: Bool

    func makeUIViewController(context: Context) -> DirectoryViewController {
        let viewController = DirectoryViewController(path: path, title: title)
        viewController.readOnly = readOnly
        return viewController
    }

    func updateUIViewController(_ uiViewController: DirectoryViewController, context: Context) {
        // No updates needed for now
    }
}

/// Hosts the UIKit media grid inside SwiftUI (main-screen "Preview All Media").
struct MediaGridRepresentable: UIViewControllerRepresentable {
    let items: [WQItem]
    let basePath: String

    func makeUIViewController(context: Context) -> UINavigationController {
        UINavigationController(rootViewController: MediaGridViewController(items: items, basePath: basePath))
    }

    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}
}
