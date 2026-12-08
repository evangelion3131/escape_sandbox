import UIKit
import UniformTypeIdentifiers
import AVFoundation
import AVKit

@MainActor
final class DirectoryViewController: UITableViewController, UISearchResultsUpdating, UIDocumentPickerDelegate {

    let path: String
    var readOnly: Bool = false
    var items: [WQItem] = []
    let searchController: UISearchController
    var query: String? = nil

    private let activityIndicator = UIActivityIndicatorView(style: .large)
    private let statusLabel: UILabel = {
        let label = UILabel()
        label.textAlignment = .center
        label.textColor = .secondaryLabel
        label.font = UIFont.preferredFont(forTextStyle: .body)
        label.numberOfLines = 1
        return label
    }()

    private var isLoading = false
    private var selectionMode = false
    private var selectedIndexPaths: Set<IndexPath> = []

    private var filteredItems: [WQItem] {
        var result = items
        if let q = query, !q.isEmpty {
            result = result.filter {
                $0.displayName.localizedStandardContains(q)
                    || ($0.bundleID?.localizedStandardContains(q) ?? false)
            }
        }
        if isContainerRoot {
            switch WQSortState.shared.containerFilter {
            case .all, .backedUp:
                break
            case .apple:
                result = result.filter {
                    let id = $0.bundleID ?? $0.label ?? ""
                    return id.hasPrefix("com.apple.") || id.hasPrefix("group.com.apple.")
                }
            case .other:
                result = result.filter {
                    let id = $0.bundleID ?? $0.label ?? ""
                    return !(id.hasPrefix("com.apple.") || id.hasPrefix("group.com.apple."))
                }
            }
        }
        return result
    }

    private var favoritesKey = "wqFavorites"
    private var favorites: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: favoritesKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: favoritesKey) }
    }

    private var isContainerRoot: Bool {
        let root = "/private/var/mobile/Containers/Shared/AppGroup/"
        guard path.hasPrefix(root) else { return false }
        let suffix = path.dropFirst(root.count)
        return suffix.isEmpty || !suffix.contains("/")
    }

    init(path: String, title: String?) {
        self.path = path
        searchController = UISearchController(searchResultsController: nil)
        super.init(style: .plain)
        self.title = title ?? (path as NSString).lastPathComponent
        searchController.searchResultsUpdater = self
        searchController.searchBar.placeholder = "Search this folder"
        searchController.obscuresBackgroundDuringPresentation = false
        definesPresentationContext = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "Cell")
        tableView.tableFooterView = UIView()
        navigationItem.searchController = searchController
        refreshControl = UIRefreshControl()
        refreshControl?.addTarget(self, action: #selector(reload), for: .valueChanged)
        activityIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(activityIndicator)
        NSLayoutConstraint.activate([
            activityIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        setupPathHeader()
        updateRightBarButton()
        loadItems()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateRightBarButton()
        if !selectionMode { tableView.reloadData() }
    }

    // MARK: - Loading

    private func loadItems() {
        isLoading = true
        refreshBackground()
        activityIndicator.startAnimating()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let items = FileBrowserService.shared.listDirectory(at: self?.path ?? "")
            DispatchQueue.main.async {
                self?.isLoading = false
                self?.items = items ?? []
                self?.applySorting()
                self?.tableView.reloadData()
                self?.refreshBackground()
                self?.activityIndicator.stopAnimating()
                self?.refreshControl?.endRefreshing()
            }
        }
    }

    private func applySorting() {
        items = wq_sort_items(items)
    }

    private func refreshBackground() {
        if isLoading {
            statusLabel.text = "Loading…"
            tableView.backgroundView = statusLabel
        } else if filteredItems.isEmpty {
            statusLabel.text = "Empty folder"
            tableView.backgroundView = statusLabel
        } else {
            tableView.backgroundView = nil
        }
    }

    @objc private func reload() {
        query = nil
        searchController.searchBar.text = nil
        loadItems()
    }

    // MARK: - Path header

    private func setupPathHeader() {
        let container = UIView()
        let deviceLabel = UILabel()
        deviceLabel.text = UIDevice.current.name
        deviceLabel.font = UIFont.boldSystemFont(ofSize: 17)
        let pathLabel = UILabel()
        pathLabel.text = pathWithZeroWidthSpaces(path)
        pathLabel.font = UIFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        pathLabel.textColor = .secondaryLabel
        pathLabel.numberOfLines = 0
        pathLabel.isUserInteractionEnabled = true
        pathLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(copyPathTapped)))
        [deviceLabel, pathLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview($0)
        }
        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            deviceLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 8),
            deviceLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            deviceLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            pathLabel.topAnchor.constraint(equalTo: deviceLabel.bottomAnchor, constant: 4),
            pathLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            pathLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            pathLabel.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
        ])
        tableView.tableHeaderView = container
    }

    private func pathWithZeroWidthSpaces(_ path: String) -> String {
        path.replacingOccurrences(of: "/", with: "/\u{200B}")
    }

    @objc private func copyPathTapped() {
        UIPasteboard.general.string = path
        showToast("Path copied")
    }

    // MARK: - Table view

    override func numberOfSections(in tableView: UITableView) -> Int {
        1
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        filteredItems.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        let item = filteredItems[indexPath.row]
        var config = cell.defaultContentConfiguration()
        let isContainer = item.label != nil
        config.text = item.displayName

        // Primary line: resolved container name (group id / bundle id) when we
        // have one, otherwise the raw file name. Secondary keeps the raw UUID so
        // the on-disk container is still identifiable.
        var secondary = "\(wq_size_text(item.size))  \(relativePath(for: item))"
        if let bundle = item.bundleID, let label = item.label, bundle != label {
            secondary = "\(bundle)  •  \(secondary)"
        }
        config.secondaryText = secondary

        if isContainer {
            config.image = UIImage(systemName: item.isDir ? "shippingbox" : "doc")
            config.imageProperties.tintColor = .systemIndigo
        } else {
            config.image = UIImage(systemName: item.isDir ? "folder" : "doc")
            config.imageProperties.tintColor = item.isDir ? .systemOrange : .systemGray
        }
        cell.contentConfiguration = config
        if selectionMode {
            cell.accessoryType = selectedIndexPaths.contains(indexPath) ? .checkmark : .none
        } else {
            cell.accessoryType = .disclosureIndicator
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if selectionMode {
            tableView.deselectRow(at: indexPath, animated: true)
            toggleSelection(indexPath)
            return
        }
        tableView.deselectRow(at: indexPath, animated: true)
        let item = filteredItems[indexPath.row]
        if item.isDir {
            let vc = DirectoryViewController(path: item.path, title: item.displayName)
            vc.readOnly = readOnly
            navigationController?.pushViewController(vc, animated: true)
        } else {
            let vc = FileViewController(path: item.path, item: item)
            navigationController?.pushViewController(vc, animated: true)
        }
    }

    override func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        let item = filteredItems[indexPath.row]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self = self else { return UIMenu(title: "", children: []) }
            let openAs = UIMenu(title: "Open As", children: [
                UIAction(title: "Plist") { _ in self.openAs(item, kind: .plist) },
                UIAction(title: "Hex") { _ in self.openAs(item, kind: .hex) },
                UIAction(title: "SQLite") { _ in self.openAs(item, kind: .sqlite) },
                UIAction(title: "Media") { _ in self.openAs(item, kind: .media) },
                UIAction(title: "Text") { _ in self.openAs(item, kind: .text) },
            ])
            return UIMenu(title: "", children: [
                openAs,
                UIAction(title: "Rename") { _ in self.presentRenameAlert(for: item) },
                UIAction(title: "Delete", attributes: .destructive) { _ in self.confirmDelete(item) },
                UIAction(title: item.isDir ? "Copy Folder" : "Copy") { _ in self.copyItem(item) },
                UIAction(title: item.isDir ? "Move Folder" : "Move") { _ in self.moveItem(item) },
                UIAction(title: "Share") { _ in self.shareItem(item) },
                UIAction(title: "Copy Path") { _ in self.copyItemPath(item) },
                UIAction(title: "Info") { _ in self.showInfo(item) },
            ])
        }
    }

    private func relativePath(for item: WQItem) -> String {
        guard item.path.hasPrefix(path) else { return item.name }
        var rel = String(item.path.dropFirst(path.count))
        if rel.hasPrefix("/") { rel = String(rel.dropFirst()) }
        return rel.isEmpty ? item.name : rel
    }

    // MARK: - Search

    func updateSearchResults(for searchController: UISearchController) {
        query = searchController.searchBar.text?.isEmpty == false ? searchController.searchBar.text : nil
        tableView.reloadData()
    }

    // MARK: - Navigation menu

    private func updateRightBarButton() {
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis.menu"), menu: makeMenu())
    }

    private func makeMenu() -> UIMenu {
        var children: [UIMenuElement] = []
        if !readOnly {
            children.append(UIAction(title: "New Folder", image: UIImage(systemName: "folder.badge.plus")) { [weak self] _ in
                self?.presentNewFolderAlert()
            })
        }
        children.append(UIAction(title: "Import Files", image: UIImage(systemName: "arrow.down.doc")) { [weak self] _ in
            self?.importFiles()
        })
        children.append(UIAction(title: "Import Folder", image: UIImage(systemName: "arrow.down.folder")) { [weak self] _ in
            self?.importFolder()
        })
        children.append(UIAction(title: "Preview Media", image: UIImage(systemName: "photo.on.rectangle.angled")) { [weak self] _ in
            self?.previewMedia()
        })
        children.append(UIAction(title: "Copy Path") { [weak self] _ in
            self?.copyPathTapped()
        })
        children.append(UIAction(title: "Share on WiFi") { [weak self] _ in
            self?.shareOnWiFi()
        })
        let isFav = favorites.contains(path)
        children.append(UIAction(title: isFav ? "Remove Favorite" : "Add Favorite", image: UIImage(systemName: isFav ? "star.fill" : "star")) { [weak self] _ in
            self?.toggleFavorite()
        })
        let sortKey = WQSortState.shared.sortKey
        children.append(UIMenu(title: "Sort By", options: .displayInline, children: [
            UIAction(title: "Name", state: sortKey == .name ? .on : .off) { [weak self] _ in self?.setSortKey(.name) },
            UIAction(title: "Date Modified", state: sortKey == .dateModified ? .on : .off) { [weak self] _ in self?.setSortKey(.dateModified) },
            UIAction(title: "Date Created", state: sortKey == .dateCreated ? .on : .off) { [weak self] _ in self?.setSortKey(.dateCreated) },
            UIAction(title: "Size", state: sortKey == .size ? .on : .off) { [weak self] _ in self?.setSortKey(.size) },
        ]))
        let foldersFirst = WQSortState.shared.foldersFirst
        children.append(UIAction(title: foldersFirst ? "Folders on Top: On" : "Folders on Top: Off", state: foldersFirst ? .on : .off) { [weak self] _ in
            self?.toggleFoldersFirst()
        })
        if isContainerRoot {
            let filter = WQSortState.shared.containerFilter
            children.append(UIMenu(title: "Show filter", options: .displayInline, children: WQContainerFilter.allCases.map { f in
                UIAction(title: f.rawValue.capitalized, state: filter == f ? .on : .off) { [weak self] _ in
                    self?.setContainerFilter(f)
                }
            }))
        }
        return UIMenu(title: "", children: children)
    }

    private func setSortKey(_ key: WQSortKey) {
        WQSortState.shared.sortKey = key
        applySorting()
        tableView.reloadData()
        updateRightBarButton()
    }

    private func toggleFoldersFirst() {
        WQSortState.shared.foldersFirst.toggle()
        applySorting()
        tableView.reloadData()
        updateRightBarButton()
    }

    private func setContainerFilter(_ filter: WQContainerFilter) {
        WQSortState.shared.containerFilter = filter
        tableView.reloadData()
        updateRightBarButton()
    }

    // MARK: - Selection mode

    private func toggleSelection(_ indexPath: IndexPath) {
        if selectedIndexPaths.contains(indexPath) {
            selectedIndexPaths.remove(indexPath)
        } else {
            selectedIndexPaths.insert(indexPath)
        }
        tableView.reloadRows(at: [indexPath], with: .automatic)
        updateToolbar()
    }

    @objc private func exitSelectionMode() {
        selectionMode = false
        selectedIndexPaths.removeAll()
        tableView.reloadData()
        updateToolbar()
    }

    private func updateToolbar() {
        guard let nav = navigationController else { return }
        if selectionMode {
            let cancel = UIBarButtonItem(title: "Cancel", style: .plain, target: self, action: #selector(exitSelectionMode))
            let copy = UIBarButtonItem(title: "Copy", style: .plain, target: self, action: #selector(copySelected))
            let move = UIBarButtonItem(title: "Move", style: .plain, target: self, action: #selector(moveSelected))
            let flexible = UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)
            nav.isToolbarHidden = false
            toolbarItems = [cancel, flexible, copy, move]
        } else {
            nav.isToolbarHidden = true
        }
    }

    @objc private func copySelected() {
        promptDestination { [weak self] dest in
            guard let self else { return }
            for indexPath in self.selectedIndexPaths {
                let item = self.filteredItems[indexPath.row]
                let target = (dest as NSString).appendingPathComponent(item.name)
                _ = FileBrowserService.shared.copyItem(from: item.path, to: target)
            }
            self.exitSelectionMode()
            self.loadItems()
        }
    }

    @objc private func moveSelected() {
        promptDestination { [weak self] dest in
            guard let self else { return }
            for indexPath in self.selectedIndexPaths {
                let item = self.filteredItems[indexPath.row]
                let target = (dest as NSString).appendingPathComponent(item.name)
                _ = FileBrowserService.shared.moveItem(from: item.path, to: target)
            }
            self.exitSelectionMode()
            self.loadItems()
        }
    }

    // MARK: - Actions

    private func presentNewFolderAlert() {
        let alert = UIAlertController(title: "New Folder", message: nil, preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "Name" }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Create", style: .default) { [weak self] _ in
            guard let self, let name = alert.textFields?.first?.text, !name.isEmpty else { return }
            let newPath = (self.path as NSString).appendingPathComponent(name)
            if FileBrowserService.shared.createDirectory(at: newPath) {
                self.loadItems()
            } else {
                self.showError("Failed to create folder")
            }
        })
        present(alert, animated: true)
    }

    private func importFiles() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.item], asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }

    private func importFolder() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.folder], asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }

    private func previewMedia() {
        let media = items.filter { !$0.isDir && MediaKind.isMedia($0.path) }
        guard !media.isEmpty else {
            showError("No media files in this folder")
            return
        }
        let grid = MediaGridViewController(items: media, basePath: path)
        let nav = UINavigationController(rootViewController: grid)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        for url in urls {
            let dest = (path as NSString).appendingPathComponent(url.lastPathComponent)
            _ = FileBrowserService.shared.copyItem(from: url.path, to: dest)
        }
        loadItems()
    }

    private func presentRenameAlert(for item: WQItem) {
        let alert = UIAlertController(title: "Rename", message: nil, preferredStyle: .alert)
        alert.addTextField { $0.text = item.name }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Rename", style: .default) { [weak self] _ in
            guard let self, let name = alert.textFields?.first?.text, !name.isEmpty, name != item.name else { return }
            let newPath = (self.path as NSString).appendingPathComponent(name)
            if FileBrowserService.shared.moveItem(from: item.path, to: newPath) {
                self.loadItems()
            } else {
                self.showError("Rename failed")
            }
        })
        present(alert, animated: true)
    }

    private func confirmDelete(_ item: WQItem) {
        let alert = UIAlertController(title: "Delete \"\(item.name)\"?", message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Delete", style: .destructive) { [weak self] _ in
            guard let self else { return }
            if FileBrowserService.shared.removeItem(at: item.path) {
                self.loadItems()
            } else {
                self.showError("Delete failed")
            }
        })
        present(alert, animated: true)
    }

    private func copyItem(_ item: WQItem) {
        promptDestination { [weak self] dest in
            guard let self else { return }
            let target = (dest as NSString).appendingPathComponent(item.name)
            if FileBrowserService.shared.copyItem(from: item.path, to: target) {
                self.loadItems()
            } else {
                self.showError("Copy failed")
            }
        }
    }

    private func moveItem(_ item: WQItem) {
        promptDestination { [weak self] dest in
            guard let self else { return }
            let target = (dest as NSString).appendingPathComponent(item.name)
            if FileBrowserService.shared.moveItem(from: item.path, to: target) {
                self.loadItems()
            } else {
                self.showError("Move failed")
            }
        }
    }

    private func shareItem(_ item: WQItem) {
        if item.isDir {
            showError("Sharing folders is not supported")
            return
        }
        guard let data = FileBrowserService.shared.readFile(at: item.path) else {
            showError("Cannot read file")
            return
        }
        let url = URL(fileURLWithPath: NSTemporaryDirectory().appending(item.name))
        try? data.write(to: url)
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        present(vc, animated: true)
    }

    private func copyItemPath(_ item: WQItem) {
        UIPasteboard.general.string = item.path
        showToast("Path copied")
    }

    private func showInfo(_ item: WQItem) {
        guard let attrs = FileBrowserService.shared.fileAttributes(at: item.path) else {
            showError("Cannot read attributes")
            return
        }
        var lines: [String] = []
        if let label = item.label {
            lines.append("Container: \(label)")
        }
        if let bundle = item.bundleID, bundle != item.label {
            lines.append("Bundle: \(bundle)")
        }
        lines.append("Path: \(item.name)")
        if let size = attrs[.size] as? NSNumber {
            lines.append("Size: \(wq_size_text(size.uint64Value))")
        }
        if let mod = attrs[.modificationDate] as? Date {
            lines.append("Modified: \(mod)")
        }
        if let created = attrs[.creationDate] as? Date {
            lines.append("Created: \(created)")
        }
        if let owner = attrs[.ownerAccountName] as? String {
            lines.append("Owner: \(owner)")
        }
        let alert = UIAlertController(title: item.name, message: lines.joined(separator: "\n"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    private func toggleFavorite() {
        var fav = favorites
        if fav.contains(path) {
            fav.remove(path)
        } else {
            fav.insert(path)
        }
        favorites = fav
        updateRightBarButton()
    }

    private func shareOnWiFi() {
        let alert = UIAlertController(title: "Share on WiFi", message: "WiFi sharing is not available in this build.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    // MARK: - Helpers

    private func promptDestination(completion: @escaping (String) -> Void) {
        let alert = UIAlertController(title: "Destination", message: nil, preferredStyle: .alert)
        alert.addTextField { [self] in $0.text = self.path }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            if let dest = alert.textFields?.first?.text {
                completion(dest)
            }
        })
        present(alert, animated: true)
    }

    private func showError(_ message: String) {
        let alert = UIAlertController(title: "Error", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    private func showToast(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        present(alert, animated: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            alert.dismiss(animated: true)
        }
    }

    private func openAs(_ item: WQItem, kind: WQViewKind) {
        let vc = FileViewController(path: item.path, item: item)
        vc.title = "\(item.displayName) (\(kind.rawValue.capitalized))"
        navigationController?.pushViewController(vc, animated: true)
    }
}

final class FileViewController: UIViewController {
    let path: String
    let item: WQItem

    init(path: String, item: WQItem) {
        self.path = path
        self.item = item
        super.init(nibName: nil, bundle: nil)
        title = item.displayName
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let textView = UITextView()
        textView.isEditable = false
        textView.font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            textView.topAnchor.constraint(equalTo: view.topAnchor),
            textView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        if let data = FileBrowserService.shared.readFile(at: path) {
            textView.text = String(data: data, encoding: .utf8) ?? data.hexDescription
        } else {
            textView.text = "Unable to read file"
        }
    }
}

private extension Data {
    var hexDescription: String {
        reduce(into: "") { $0.append(String(format: "%02x", $1)) }
    }
}

// MARK: - Media preview grid

enum MediaKind {
    static let imageExts: Set<String> = ["jpg", "jpeg", "png", "gif", "heic", "heif", "bmp", "tiff", "tif", "webp"]
    static let videoExts: Set<String> = ["mp4", "mov", "m4v", "avi", "mkv", "3gp", "ts"]
    static func ext(_ path: String) -> String { (path as NSString).pathExtension.lowercased() }
    static func isImage(_ path: String) -> Bool { imageExts.contains(ext(path)) }
    static func isVideo(_ path: String) -> Bool { videoExts.contains(ext(path)) }
    static func isMedia(_ path: String) -> Bool { isImage(path) || isVideo(path) }
}

final class MediaGridViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    private static let columns = 5

    private let items: [WQItem]
    private let basePath: String
    private var handle: Int64 = -1
    private var collectionView: UICollectionView!
    private var thumbs: [String: UIImage] = [:]

    init(items: [WQItem], basePath: String) {
        self.items = items
        self.basePath = basePath
        super.init(nibName: nil, bundle: nil)
        title = "Media (\(items.count))"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if handle >= 0 { FileBrowserService.shared.releaseExtension(handle: handle) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        // One sandbox extension for the folder covers reading every file under
        // it (the app-group token is read-write and recursive).
        var resolved = FileBrowserService.shared.resolveAppGroupPath(basePath)
        if resolved.isEmpty {
            resolved = FileBrowserService.shared.resolveAppGroupPath("/private/var/mobile/Containers/Shared/AppGroup/")
        }
        if !resolved.isEmpty {
            handle = FileBrowserService.shared.consumeExtension(for: resolved) ?? -1
        }
        print("[wq] media grid: base=[\(basePath)] resolved=[\(resolved)] items=\(items.count) handle=\(handle)")

        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 2
        layout.minimumLineSpacing = 2
        layout.scrollDirection = .vertical

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .systemBackground
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.alwaysBounceVertical = true
        collectionView.register(MediaGridCell.self, forCellWithReuseIdentifier: "MediaCell")
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(close))
    }

    @objc private func close() { dismiss(animated: true) }

    // MARK: UICollectionViewDataSource

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let spacing = CGFloat(Self.columns - 1) * 2
        let side = max(1, floor((collectionView.bounds.width - spacing) / CGFloat(Self.columns)))
        return CGSize(width: side, height: side)
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "MediaCell", for: indexPath) as! MediaGridCell
        let item = items[indexPath.row]
        let isVideo = MediaKind.isVideo(item.path)
        let image: UIImage
        if let cached = thumbs[item.path] {
            image = cached
        } else {
            let loaded = isVideo ? Self.videoThumbnail(item.path) : UIImage(contentsOfFile: item.path)
            image = loaded ?? UIImage(systemName: isVideo ? "video" : "photo") ?? UIImage()
            thumbs[item.path] = image
        }
        cell.configure(image: image, isVideo: isVideo)
        return cell
    }

    static func videoThumbnail(_ path: String) -> UIImage? {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 400, height: 400)
        let at = CMTime(seconds: 1, preferredTimescale: 600)
        if let cg = try? generator.copyCGImage(at: at, actualTime: nil) { return UIImage(cgImage: cg) }
        if let cg = try? generator.copyCGImage(at: .zero, actualTime: nil) { return UIImage(cgImage: cg) }
        return nil
    }

    // MARK: Open on tap

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        let item = items[indexPath.row]
        if MediaKind.isVideo(item.path) {
            let player = AVPlayer(url: URL(fileURLWithPath: item.path))
            let vc = AVPlayerViewController()
            vc.player = player
            present(vc, animated: true) { player.play() }
        } else {
            let viewer = UIViewController()
            viewer.view.backgroundColor = .black
            let imageView = UIImageView(image: thumbs[item.path] ?? UIImage(contentsOfFile: item.path))
            imageView.contentMode = .scaleAspectFit
            imageView.frame = viewer.view.bounds
            imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            viewer.view.addSubview(imageView)
            viewer.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dismissViewer)))
            viewer.modalPresentationStyle = .fullScreen
            present(viewer, animated: true)
        }
    }

    @objc private func dismissViewer() { presentedViewController?.dismiss(animated: true) }
}

final class MediaGridCell: UICollectionViewCell {
    private let imageView = UIImageView()
    private let playBadge = UIImageView(image: UIImage(systemName: "play.circle.fill"))

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .secondarySystemBackground
        imageView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(imageView)

        contentView.addSubview(playBadge)
        playBadge.translatesAutoresizingMaskIntoConstraints = false
        playBadge.tintColor = .white
        playBadge.layer.shadowColor = UIColor.black.cgColor
        playBadge.layer.shadowOpacity = 0.6
        playBadge.layer.shadowRadius = 2
        playBadge.layer.shadowOffset = .zero

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            playBadge.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            playBadge.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            playBadge.widthAnchor.constraint(equalToConstant: 28),
            playBadge.heightAnchor.constraint(equalToConstant: 28),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(image: UIImage, isVideo: Bool) {
        imageView.image = image
        playBadge.isHidden = !isVideo
    }
}
