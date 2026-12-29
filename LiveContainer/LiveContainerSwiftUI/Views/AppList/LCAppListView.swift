import Combine
import SafariServices
import SwiftUI
import UIKit

class SearchContext: ObservableObject {
    @Published var query: String = ""
    @Published var debouncedQuery: String = ""
    @Published var isTyping: Bool = false

    private var cancellables = Set<AnyCancellable>()

    init() {
        $query
            .debounce(for: .seconds(0.2), scheduler: DispatchQueue.main)
            .sink { [weak self] value in
                self?.isTyping = true
                self?.debouncedQuery = value
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    self?.isTyping = false
                }
            }
            .store(in: &cancellables)
    }
}

// MARK: - Built-in theme host bridge (used by the optional LCAnimeTheme.dylib)

@objc(LCBuiltInThemeHostBridge)
@MainActor
final class LCBuiltInThemeHostBridge: NSObject {
    private final class ExportDelegate: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
        private var tempDirectory: URL?

        init(tempDirectory: URL) {
            self.tempDirectory = tempDirectory
            super.init()
        }

        private func cleanup() {
            if let dir = tempDirectory {
                try? FileManager.default.removeItem(at: dir)
                tempDirectory = nil
            }
            LCBuiltInThemeHostBridge.activeExportDelegate = nil
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            cleanup()
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            cleanup()
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            cleanup()
        }
    }

    private static var activeExportDelegate: ExportDelegate?

    private static func topViewController() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        var top = window?.rootViewController
        while true {
            if let presented = top?.presentedViewController {
                top = presented
            } else if let nav = top as? UINavigationController, let visible = nav.visibleViewController {
                top = visible
            } else if let tab = top as? UITabBarController, let selected = tab.selectedViewController {
                top = selected
            } else {
                break
            }
        }
        return top
    }

    private static func activeNavigationController() -> UINavigationController? {
        if let host = LCAppListHostCoordinator.shared.hostView, let nav = host.navigationController {
            return nav
        }
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        guard let root = window?.rootViewController else { return nil }
        var queue = [root]
        var found: [UINavigationController] = []
        while !queue.isEmpty {
            let vc = queue.removeFirst()
            if let nav = vc as? UINavigationController {
                found.append(nav)
            }
            if let presented = vc.presentedViewController {
                queue.append(presented)
            }
            queue.append(contentsOf: vc.children)
        }
        return found.last(where: { $0.viewIfLoaded?.window != nil }) ?? found.last
    }

    static func openNavigationView(view: AnyView) {
        let host = UIHostingController(rootView: view)
        if let nav = activeNavigationController() {
            nav.pushViewController(host, animated: true)
        } else if let top = topViewController() {
            top.present(host, animated: true)
        }
    }

    static func presentError(_ message: String) {
        guard !message.isEmpty, let top = topViewController() else { return }
        let alert = UIAlertController(title: "lc.common.error".loc, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "lc.common.ok".loc, style: .default))
        top.present(alert, animated: true)
    }

    static func promptForGeneratedIconStyle() async -> GeneratedIconStyle? {
        guard #available(iOS 18.0, *) else { return .Light }
        guard let top = topViewController(), top.viewIfLoaded?.window != nil, top.presentedViewController == nil else {
            return nil
        }
        let alert = UIAlertController(title: "lc.appList.generatedIconStyleSelector.title".loc, message: nil, preferredStyle: .alert)
        return await withCheckedContinuation { continuation in
            @MainActor func finish(_ value: GeneratedIconStyle?) {
                alert.dismiss(animated: true) { continuation.resume(returning: value) }
            }
            alert.addAction(UIAlertAction(title: "lc.appList.generatedIconStyleSelector.light".loc, style: .default) { _ in finish(.Light) })
            alert.addAction(UIAlertAction(title: "lc.appList.generatedIconStyleSelector.dark".loc, style: .default) { _ in finish(.Dark) })
            alert.addAction(UIAlertAction(title: "lc.appList.generatedIconStyleSelector.original".loc, style: .default) { _ in finish(.Original) })
            alert.addAction(UIAlertAction(title: "lc.common.cancel".loc, style: .cancel) { _ in finish(nil) })
            top.present(alert, animated: true)
        }
    }

    static func installMdm(data: Data) {
        guard let url = URL(string: "data:application/x-apple-aspen-config;base64,\(data.base64EncodedString())"),
              let top = topViewController() else { return }
        top.present(SFSafariViewController(url: url), animated: true)
    }

    private static func normalizedPath(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }

    private static func findAppModel(bundlePath: String, folderName: String, isShared: Bool) -> LCAppModel? {
        let model = DataManager.shared.model
        let allApps = model.apps + model.hiddenApps
        if let targetNorm = normalizedPath(bundlePath) {
            if let exact = allApps.first(where: { normalizedPath($0.appInfo.bundlePath()) == targetNorm }) {
                return exact
            }
        }
        return allApps.first {
            ($0.appInfo.relativeBundlePath ?? "") == folderName && $0.uiIsShared == isShared
        }
    }

    @objc(isHiddenAppUnlocked)
    static func isHiddenAppUnlocked() -> Bool {
        return DataManager.shared.model.isHiddenAppUnlocked
    }

    @objc(setHiddenAppUnlocked:)
    static func setHiddenAppUnlocked(_ unlocked: Bool) {
        DataManager.shared.model.isHiddenAppUnlocked = unlocked
    }

    @objc(shouldLaunchInMultitaskForBundlePath:folderName:isShared:)
    static func shouldLaunchInMultitask(bundlePath: String, folderName: String, isShared: Bool) -> Bool {
        guard let appModel = findAppModel(bundlePath: bundlePath, folderName: folderName, isShared: isShared) else {
            return false
        }
        return appModel.shouldLaunchInMultitaskMode
    }

    @objc(selectedContainerFolderForBundlePath:folderName:isShared:)
    static func selectedContainerFolder(bundlePath: String, folderName: String, isShared: Bool) -> String? {
        guard let appModel = findAppModel(bundlePath: bundlePath, folderName: folderName, isShared: isShared) else {
            return nil
        }
        return appModel.uiSelectedContainer?.folderName ?? appModel.uiDefaultDataFolder
    }

    @objc(selectContainerFolder:forBundlePath:folderName:isShared:)
    static func selectContainerFolder(_ containerFolder: String, bundlePath: String, folderName: String, isShared: Bool) -> Bool {
        guard let appModel = findAppModel(bundlePath: bundlePath, folderName: folderName, isShared: isShared) else {
            return false
        }
        guard let target = appModel.uiContainers.first(where: { $0.folderName == containerFolder }) else {
            return false
        }
        appModel.uiSelectedContainer = target
        return true
    }

    @objc(launchAppWithBundlePath:folderName:isShared:containerFolder:multitask:forceJIT:completion:)
    static func launchApp(
        bundlePath: String,
        folderName: String,
        isShared: Bool,
        containerFolder: String?,
        multitask: NSNumber?,
        forceJIT: NSNumber?,
        completion: @escaping (Bool, String?) -> Void
    ) {
        guard let appModel = findAppModel(bundlePath: bundlePath, folderName: folderName, isShared: isShared) else {
            completion(false, "无法在主列表中定位该应用，请刷新后重试。")
            return
        }
        if appModel.delegate == nil, let host = LCAppListHostCoordinator.shared.hostView {
            appModel.delegate = host
        }
        Task { @MainActor in
            if appModel.appInfo.isLocked && !DataManager.shared.model.isHiddenAppUnlocked {
                do {
                    if !(try await LCUtils.authenticateUser()) {
                        completion(false, nil)
                        return
                    }
                } catch {
                    completion(false, error.localizedDescription)
                    return
                }
            }
            do {
                let targetContainer = (containerFolder?.isEmpty == false) ? containerFolder : appModel.uiSelectedContainer?.folderName
                try await appModel.runApp(
                    multitask: multitask?.boolValue,
                    containerFolderName: targetContainer,
                    forceJIT: forceJIT?.boolValue
                )
                completion(true, nil)
            } catch {
                completion(false, error.localizedDescription)
            }
        }
    }

    @objc(setAppHidden:bundlePath:folderName:isShared:)
    static func setAppHidden(_ hidden: Bool, bundlePath: String, folderName: String, isShared: Bool) -> Bool {
        guard let appModel = findAppModel(bundlePath: bundlePath, folderName: folderName, isShared: isShared) else {
            return false
        }
        appModel.appInfo.isHidden = hidden
        appModel.uiIsHidden = hidden
        if hidden {
            appModel.appInfo.isLocked = true
            appModel.uiIsLocked = true
        }
        let sharedModel = DataManager.shared.model
        let schemes = (appModel.appInfo.urlSchemes() as? [Any]) ?? []
        if hidden {
            sharedModel.apps.removeAll { $0 == appModel }
            if !sharedModel.hiddenApps.contains(appModel) {
                sharedModel.hiddenApps.append(appModel)
            }
            if !schemes.isEmpty {
                UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes").removeObjects(in: schemes)
            }
        } else {
            sharedModel.hiddenApps.removeAll { $0 == appModel }
            if !sharedModel.apps.contains(appModel) {
                sharedModel.apps.append(appModel)
            }
            if !schemes.isEmpty {
                UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes").addObjects(from: schemes)
            }
        }
        return true
    }

    @objc(openAppSettingsForBundlePath:folderName:isShared:)
    static func openAppSettings(bundlePath: String, folderName: String, isShared: Bool) -> Bool {
        guard let appModel = findAppModel(bundlePath: bundlePath, folderName: folderName, isShared: isShared) else {
            return false
        }
        if appModel.delegate == nil, let host = LCAppListHostCoordinator.shared.hostView {
            appModel.delegate = host
        }
        let settings = LCAppSettingsView(model: appModel).environmentObject(DataManager.shared.model)
        if let sceneDelegate = currentSceneDelegate() {
            openNavigationView(view: AnyView(settings.environmentObject(sceneDelegate)))
        } else {
            openNavigationView(view: AnyView(settings))
        }
        return true
    }

    private static func currentSceneDelegate() -> SceneDelegate? {
        if let sceneDelegate = LCAppListHostCoordinator.shared.hostView?.sceneDelegate {
            return sceneDelegate
        }
        return UIApplication.shared.connectedScenes.compactMap { $0.delegate as? SceneDelegate }.first
    }

    @objc(saveAppIconForBundlePath:folderName:isShared:presenter:)
    static func saveAppIcon(bundlePath: String, folderName: String, isShared: Bool, presenter: UIViewController) {
        guard let appModel = findAppModel(bundlePath: bundlePath, folderName: folderName, isShared: isShared) else {
            return
        }
        Task { @MainActor in
            guard let style = await promptForGeneratedIconStyle() else {
                return
            }
            var tempDir: URL? = nil
            do {
                guard let image = appModel.appInfo.generateLiveContainerWrappedIcon(with: style),
                      let imageData = image.pngData() else {
                    throw CocoaError(.fileWriteUnknown)
                }
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                tempDir = dir

                let rawName = appModel.appInfo.displayName() ?? appModel.displayName
                let safeName = rawName.replacingOccurrences(of: "/", with: "_")
                let fileURL = dir.appendingPathComponent("\(safeName) Icon.png")
                try imageData.write(to: fileURL, options: .atomic)

                guard presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil else {
                    try? FileManager.default.removeItem(at: dir)
                    return
                }

                let del = ExportDelegate(tempDirectory: dir)
                activeExportDelegate = del
                let documentPicker = UIDocumentPickerViewController(forExporting: [fileURL], asCopy: true)
                documentPicker.delegate = del
                documentPicker.presentationController?.delegate = del
                presenter.present(documentPicker, animated: true)
            } catch {
                if let dir = tempDir {
                    try? FileManager.default.removeItem(at: dir)
                }
                presenter.showError(error.localizedDescription)
            }
        }
    }

    @objc(createAppClipForBundlePath:folderName:isShared:containerFolder:)
    static func createAppClip(bundlePath: String, folderName: String, isShared: Bool, containerFolder: String?) {
        guard let appModel = findAppModel(bundlePath: bundlePath, folderName: folderName, isShared: isShared) else {
            return
        }
        Task { @MainActor in
            guard let style = await promptForGeneratedIconStyle() else {
                return
            }
            do {
                let targetContainer = (containerFolder?.isEmpty == false) ? containerFolder : appModel.uiSelectedContainer?.folderName
                guard let profile = appModel.appInfo.generateWebClipConfig(withContainerId: targetContainer, iconStyle: style) else {
                    throw CocoaError(.propertyListWriteInvalid)
                }
                let data = try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
                installMdm(data: data)
            } catch {
                presentError(error.localizedDescription)
            }
        }
    }

    @objc(uninstallAppForBundlePath:folderName:isShared:presenter:completion:)
    static func uninstallApp(
        bundlePath: String,
        folderName: String,
        isShared: Bool,
        presenter: UIViewController,
        completion: @escaping (Bool, String?) -> Void
    ) {
        guard !isShared,
              let appModel = findAppModel(bundlePath: bundlePath, folderName: folderName, isShared: isShared) else {
            completion(false, "找不到可卸载的私有应用。")
            return
        }
        Task { @MainActor in
            let appInfo = appModel.appInfo
            let displayName = appInfo.displayName() ?? appModel.displayName
            let shouldUninstall = await presenter.presentConfirmation(
                title: "lc.appBanner.confirmUninstallTitle".loc,
                message: "lc.appBanner.confirmUninstallMsg %@".localizeWithFormat(displayName),
                confirmTitle: "lc.appBanner.uninstall".loc,
                cancelTitle: "lc.common.cancel".loc
            )
            guard shouldUninstall == true else {
                completion(false, nil)
                return
            }

            var shouldRemoveAppFolders = false
            let containers = appInfo.containers
            if !containers.isEmpty {
                shouldRemoveAppFolders = await presenter.presentConfirmation(
                    title: "lc.appBanner.deleteDataTitle".loc,
                    message: "lc.appBanner.deleteDataMsg %@".localizeWithFormat(displayName),
                    confirmTitle: "lc.common.delete".loc,
                    cancelTitle: "lc.common.no".loc
                ) == true
            }

            do {
                guard let resolvedBundlePath = appInfo.bundlePath() else {
                    throw CocoaError(.fileNoSuchFile)
                }
                let fm = FileManager.default
                try fm.removeItem(atPath: resolvedBundlePath)

                let sharedModel = DataManager.shared.model
                sharedModel.apps.removeAll { $0 == appModel }
                sharedModel.hiddenApps.removeAll { $0 == appModel }

                if shouldRemoveAppFolders {
                    for container in containers {
                        let dataUUID = container.folderName
                        let dataDir = LCPath.dataPath.appendingPathComponent(dataUUID)
                        if fm.fileExists(atPath: dataDir.path) {
                            try fm.removeItem(at: dataDir)
                        }
                        LCUtils.removeAppKeychain(dataUUID: dataUUID)
                        sharedModel.appDataFolderNames.removeAll { $0 == dataUUID }
                    }
                }
                completion(true, nil)
            } catch {
                completion(false, error.localizedDescription)
            }
        }
    }
}

private struct LCBuiltInAnimeLauncherView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        if let cls = NSClassFromString("LCATLauncherViewController") as? UIViewController.Type {
            return UINavigationController(rootViewController: cls.init())
        }
        return UINavigationController(rootViewController: UIViewController())
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}

// The tab bar and the optional Apps sheet both host the same UIKit navigation stack.
struct LCAppListView: View {
    @AppStorage(LCBuiltInModulesManager.animeThemeEnabledKey) private var builtInAnimeThemeEnabled = true
    @State private var builtInThemeRevision = 0

    private var shouldRenderBuiltInAnimeTheme: Bool {
        _ = builtInThemeRevision
        return LCBuiltInModulesManager.isAnimeThemeBundled && builtInAnimeThemeEnabled && LCBuiltInModulesManager.isAnimeThemeLoaded
    }

    var body: some View {
        Group {
            if shouldRenderBuiltInAnimeTheme {
                LCBuiltInAnimeLauncherView()
                    .ignoresSafeArea()
            } else {
                LCAppListHostView()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: LCBuiltInModulesManager.themeModeDidChangeNotification)) { _ in
            builtInAnimeThemeEnabled = LCBuiltInModulesManager.isAnimeThemeEnabled
            builtInThemeRevision += 1
        }
    }
}

private struct LCAppListHostView: UIViewControllerRepresentable {
    @EnvironmentObject private var sharedModel: SharedModel
    @EnvironmentObject private var sceneDelegate: SceneDelegate
    @EnvironmentObject private var downloadHelper: DownloadHelper
    @AppStorage("LCIconColumns", store: LCUtils.appGroupUserDefault) private var columns = LCAppGridLayout.defaultColumns
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) private var darkIcon = false
    @AppStorage("LCStrictHiding", store: LCUtils.appGroupUserDefault) private var strictHiding = false

    func makeUIViewController(context: Context) -> UINavigationController {
        let home = LCAppListViewController(sharedModel: sharedModel, sceneDelegate: sceneDelegate, downloadHelper: downloadHelper)
        return UINavigationController(rootViewController: home)
    }

    func updateUIViewController(_ navigation: UINavigationController, context: Context) {
        guard let home = navigation.viewControllers.first as? LCAppListViewController else { return }
        home.update(columns: columns, darkIcon: darkIcon, strictHiding: strictHiding)
    }
}

extension LCAppGridLayout {
    static let defaultColumns = SharedModel.isPhone ? 4 : 6
}

final class LCAppListViewController: UIViewController, LCAppModelDelegate, UISearchResultsUpdating {
    let sharedModel: SharedModel
    let sceneDelegate: SceneDelegate
    let downloadHelper: DownloadHelper
    private let grid = LCAppGrid()
    private let search = UISearchController(searchResultsController: nil)
    let installProgress = UIProgressView(progressViewStyle: .bar)
    var installObserver: NSKeyValueObservation?
    var installing = false {
        didSet {
            installProgress.isHidden = !installing
            if !installing {
                installObserver = nil
                installProgress.progress = 0
            }
            updateToolbar()
        }
    }
    var exportTemporaryDirectory: URL?
    weak var webController: UIViewController?

    private var columns = LCAppGridLayout.defaultColumns
    private var darkIcon = false
    private var strictHiding = false
    private var lastApps: [LCAppModel] = []
    private var lastHiddenApps: [LCAppModel] = []
    private var unlocked = false
    private var query = ""
    var canEditLayout: Bool { sharedModel.canEditAppGrid && query.isEmpty }

    init(sharedModel: SharedModel, sceneDelegate: SceneDelegate, downloadHelper: DownloadHelper) {
        self.sharedModel = sharedModel
        self.sceneDelegate = sceneDelegate
        self.downloadHelper = downloadHelper
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let exportTemporaryDirectory {
            try? FileManager.default.removeItem(at: exportTemporaryDirectory)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "lc.appList.myApps".loc
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always
        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        definesPresentationContext = true
        if #available(iOS 16.0, *) {
            navigationItem.preferredSearchBarPlacement = .stacked
        }
        navigationItem.hidesSearchBarWhenScrolling = true

        if !sharedModel.canEditAppGrid {
            NotificationCenter.default.addObserver(self, selector: #selector(refreshSharedLayout),
                                                   name: UIScene.didActivateNotification, object: nil)
        }
        grid.controller = self
        let collection = grid.collection
        // Search animates the top inset while the keyboard resizes the host.
        // Keep the grid's top edge fixed even if its height and position animate out of sync.
        collection.layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        collection.frame = view.bounds
        collection.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(collection)
        setContentScrollView(collection, for: .top)
        installProgress.isHidden = !installing
        if LCBuiltInModulesManager.isQuickSwitcherBundled {
            LCAppListHostCoordinator.shared.registerHost(self)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Settings may have changed an icon, lock state or the selected container.
        refresh()
    }

    @objc private func refreshSharedLayout(_ notification: Notification) {
        guard let scene = view.window?.windowScene, notification.object as? UIScene === scene else { return }
        refresh()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Attach after the initial scroll position is set so search starts collapsed.
        if navigationItem.searchController == nil {
            navigationItem.searchController = search
        }
        navigationController?.navigationBar.attachProgressView(installProgress)
        handleAppRequest()
        handlePendingSwitcherLaunch()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        installProgress.removeFromSuperview()
        if isEditing { setEditing(false, animated: false) }
    }

    func update(columns: Int, darkIcon: Bool, strictHiding: Bool) {
        let changed = self.columns != columns || self.darkIcon != darkIcon
            || self.strictHiding != strictHiding || sharedModel.apps != lastApps
            || sharedModel.hiddenApps != lastHiddenApps || sharedModel.isHiddenAppUnlocked != unlocked
        self.columns = columns
        self.darkIcon = darkIcon
        self.strictHiding = strictHiding
        guard isViewLoaded else { return }
        if changed {
            let countChanged = sharedModel.apps.count != lastApps.count || sharedModel.hiddenApps.count != lastHiddenApps.count
            refresh(animateChanges: countChanged && unlocked == sharedModel.isHiddenAppUnlocked)
        }
        if sharedModel.appRequest != nil {
            DispatchQueue.main.async { [weak self] in self?.handleAppRequest() }
        }
    }

    private func refresh(animateChanges: Bool = false) {
        lastApps = sharedModel.apps
        lastHiddenApps = sharedModel.hiddenApps
        unlocked = sharedModel.isHiddenAppUnlocked
        for model in lastApps + lastHiddenApps {
            model.delegate = self
        }

        func results(_ apps: [LCAppModel], hidden: Bool) -> [LCAppModel] {
            let order = sharedModel.gridOrder(hidden: hidden)
            let ordered = order.restore(apps, id: \.gridIdentifier)
            guard !query.isEmpty else { return ordered }
            return ordered.filter {
                $0.displayName.localizedCaseInsensitiveContains(query) || $0.bundleIdentifier.localizedCaseInsensitiveContains(query)
            }
        }

        let visible = results(lastApps, hidden: false)
        // Never let a search or the total count reveal a locked app.
        let showHidden = strictHiding ? unlocked : !lastHiddenApps.isEmpty
        let hidden = unlocked ? results(lastHiddenApps, hidden: true) : []
        let count = visible.count + hidden.count
        var footer: [String] = []
        if showHidden && lastHiddenApps.isEmpty {
            footer.append("lc.appList.hideAppTip".loc)
        }
        if count > 0 || !query.isEmpty {
            footer.append("lc.appList.appCounter %lld".localizeWithFormat(count))
        } else {
            footer.append((sharedModel.multiLCStatus == 2 ? "lc.appList.convertToSharedToShowInLC2" : "lc.appList.installTip").loc)
        }
        if sharedModel.multiLCStatus == 2 {
            footer.append("lc.appList.manageInPrimaryTip".loc)
        }
        grid.display(visible, hidden: showHidden ? hidden : nil,
                     skeletonCount: showHidden && !unlocked ? lastHiddenApps.count : 0,
                     footer: footer.joined(separator: "\n\n"),
                     darkIcon: darkIcon, columns: columns, animateChanges: animateChanges)
        updateToolbar()
        LCSwitcherCatalogManager.syncCatalogAsync(apps: sharedModel.apps, hiddenApps: sharedModel.hiddenApps)
    }

    private func handlePendingSwitcherLaunch() {
        guard LCBuiltInModulesManager.isQuickSwitcherBundled,
              let pending = UserDefaults.standard.dictionary(forKey: "LCPendingSwitcherLaunch") else { return }
        UserDefaults.standard.removeObject(forKey: "LCPendingSwitcherLaunch")
        let ts = (pending["timestamp"] as? Double) ?? 0
        guard ts == 0 || abs(CFAbsoluteTimeGetCurrent() - ts) < 20.0,
              let bundleName = pending["bundleName"] as? String, !bundleName.isEmpty else { return }
        let containerFolder = pending["containerFolder"] as? String
        Task { await launchAppWithBundleId(bundleId: bundleName, container: containerFolder) }
    }

    private func updateToolbar() {
        if isEditing {
            navigationItem.leftBarButtonItems = nil
            navigationItem.rightBarButtonItems = [UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
                self?.setEditing(false, animated: true)
            })]
            return
        }
        var left = [UIBarButtonItem]()
        if sharedModel.multiLCStatus != 2 {
            if installing {
                let spinner = UIActivityIndicatorView(style: .medium)
                spinner.startAnimating()
                left.append(UIBarButtonItem(customView: spinner))
            } else {
                let menu = UIMenu(children: [
                    UIAction(title: "lc.appList.installFromIpa".loc, image: UIImage(systemName: "doc.badge.plus")) { [weak self] _ in
                        self?.chooseIPA()
                    },
                    UIAction(title: "lc.appList.installFromUrl".loc, image: UIImage(systemName: "link.badge.plus")) { [weak self] _ in
                        Task { await self?.startInstallFromUrl() }
                    }
                ])
                left.append(UIBarButtonItem(systemItem: .add, menu: menu))
            }
        }
        if UserDefaults.sideStoreExist() || UserDefaults.stikDebugExist() {
            if UserDefaults.sideStoreExist() {
                left.append(makeSideStoreItem())
            }
            if UserDefaults.stikDebugExist() {
                left.append(makeStikDebugItem())
            }
        } else {
            left.append(UIBarButtonItem(image: UIImage(systemName: "questionmark"), primaryAction: UIAction(title: "lc.helpView.title".loc) { [weak self] _ in
                self?.showHelp()
            }))
        }
        navigationItem.leftBarButtonItems = left
        let link = UIBarButtonItem(image: UIImage(systemName: "link"), primaryAction: UIAction(title: "lc.appList.openLink".loc) { [weak self] _ in
            Task { await self?.promptForLink() }
        })
        link.accessibilityLabel = "lc.appList.openLink".loc
        var right = [link]
        if sharedModel.canEditAppGrid {
            let edit = UIBarButtonItem(image: UIImage(systemName: "square.grid.2x2"), primaryAction: editLayoutAction())
            edit.accessibilityLabel = "lc.appList.editLayout".loc
            edit.isEnabled = canEditLayout && (!lastApps.isEmpty || (unlocked && !lastHiddenApps.isEmpty))
            right.insert(edit, at: 0)
        }
        navigationItem.rightBarButtonItems = right
    }

    private func makeSideStoreItem() -> UIBarButtonItem {
        let button = UIButton(type: .custom)
        button.accessibilityLabel = "SideStore"
        button.addAction(UIAction { [weak self] _ in
            if LCLoopbackPolicy.isSideStoreAutoCheckEnabled {
                LCUtils.openSideStoreWithLoopbackCheck(delegate: self, autoRefreshAll: false)
            } else {
                LCUtils.openSideStore(delegate: self)
            }
        }, for: .primaryActionTriggered)
        button.menu = UIMenu(children: [
            UIAction(title: "一键检测回环并刷新全部应用".loc, image: UIImage(systemName: "arrow.triangle.2.circlepath")) { [weak self] _ in
                LCUtils.openSideStoreWithLoopbackCheck(delegate: self, autoRefreshAll: true)
            },
            UIAction(title: "直接打开内置 SideStore（跳过检测）".loc, image: UIImage(systemName: "arrow.up.forward.app")) { [weak self] _ in
                LCUtils.openSideStore(delegate: self)
            }
        ])

        let icon = BuiltInSideStoreAppInfo.shared.iconIsDarkIcon(darkIcon)
        let imageView = UIImageView(image: icon?.withRenderingMode(.alwaysOriginal) ?? UIImage(systemName: "app"))
        let side = min(32, UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection).lineHeight.rounded())
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.layer.cornerCurve = .continuous
        imageView.layer.cornerRadius = side * 16 / 60
        imageView.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(imageView)
        let height = button.heightAnchor.constraint(equalToConstant: 44)
        height.priority = .defaultHigh
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 44),
            height,
            imageView.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: side),
            imageView.heightAnchor.constraint(equalToConstant: side)
        ])
        return UIBarButtonItem(customView: button)
    }

    private func makeStikDebugItem() -> UIBarButtonItem {
        let button = UIButton(type: .custom)
        button.accessibilityLabel = "StikDebug"
        button.addAction(UIAction { [weak self] _ in
            LCUtils.openStikDebug(delegate: self, multitask: false)
        }, for: .primaryActionTriggered)
        button.menu = UIMenu(children: [
            UIAction(title: "前台完整模式（支持 SideStore 安装的应用）".loc, image: UIImage(systemName: "arrow.up.forward.app")) { [weak self] _ in
                LCUtils.openStikDebug(delegate: self, multitask: false)
            },
            UIAction(title: "多任务浮窗模式".loc, image: UIImage(systemName: "macwindow")) { [weak self] _ in
                LCUtils.openStikDebug(delegate: self, multitask: true)
            }
        ])

        let icon = BuiltInStikDebugAppInfo.shared.iconIsDarkIcon(darkIcon)
        let imageView = UIImageView(image: icon?.withRenderingMode(.alwaysOriginal) ?? UIImage(systemName: "app"))
        let side = min(32, UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection).lineHeight.rounded())
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.layer.cornerCurve = .continuous
        imageView.layer.cornerRadius = side * 16 / 60
        imageView.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(imageView)
        let height = button.heightAnchor.constraint(equalToConstant: 44)
        height.priority = .defaultHigh
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 44),
            height,
            imageView.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: side),
            imageView.heightAnchor.constraint(equalToConstant: side)
        ])
        return UIBarButtonItem(customView: button)
    }

    func editLayoutAction() -> UIAction {
        UIAction(title: "lc.appList.editLayout".loc, image: UIImage(systemName: "square.grid.2x2")) { [weak self] _ in
            self?.setEditing(true, animated: true)
        }
    }

    override func setEditing(_ editing: Bool, animated: Bool) {
        guard editing != isEditing, !editing || canEditLayout else { return }
        super.setEditing(editing, animated: animated)
        if editing {
            view.endEditing(true)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        search.searchBar.isUserInteractionEnabled = !editing
        grid.setEditingLayout(editing)
        updateToolbar()
    }

    func unlockHiddenApps() {
        guard !isEditing, !sharedModel.isHiddenAppUnlocked else { return }
        Task {
            do {
                // The shared model publishes a successful unlock to the grid.
                _ = try await LCUtils.authenticateUser()
            } catch {
                showError(error.localizedDescription)
            }
        }
    }

    func updateSearchResults(for searchController: UISearchController) {
        let text = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard query != text else { return }
        query = text
        refresh()
    }

    func closeNavigationView() {
        navigationController?.popToRootViewController(animated: true)
    }

    func changeAppVisibility(app: LCAppModel) {
        let schemes = UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
        let urls = app.appInfo.urlSchemes() as? [String] ?? []
        if app.appInfo.isHidden {
            sharedModel.apps.removeAll { $0 === app }
            if !sharedModel.hiddenApps.contains(app) { sharedModel.hiddenApps.append(app) }
            schemes.removeObjects(in: urls)
        } else {
            sharedModel.hiddenApps.removeAll { $0 === app }
            if !sharedModel.apps.contains(app) { sharedModel.apps.append(app) }
            schemes.addObjects(from: urls)
        }
    }
}
