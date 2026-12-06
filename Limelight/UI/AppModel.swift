//
//  AppModel.swift
//  Moonlight
//
//  State and actions behind the SwiftUI interface. This carries over what the
//  old MainFrameViewController did (discovery, pairing, app lists, launching,
//  quitting, shortcuts) and publishes plain value snapshots for the views.
//

import SwiftUI
import UIKit

enum HostStatus: Equatable {
    case checking, online, offline
}

struct HostItem: Identifiable, Equatable {
    let id: String
    var name: String
    var status: HostStatus
    var pairState: PairState
    var address: String?
    var runningAppId: String?
    var runningAppName: String?
    var appCount: Int
    var previewApps: [AppItem]
    var canWake: Bool
    var isGameStream: Bool

    var isPaired: Bool { pairState == .paired }

    var statusText: String {
        switch status {
        case .checking:
            return "Checking…"
        case .offline:
            return "Offline"
        case .online:
            if pairState == .unpaired {
                return "Not paired"
            }
            if let runningAppName {
                return "Playing \(runningAppName)"
            }
            return "Online"
        }
    }

    /// The PC's web UI (Sunshine and Apollo serve it on port 47990), where pairing PINs go
    var webUIURL: URL? {
        guard !isGameStream, var host = address, !host.isEmpty else { return nil }
        if host.hasPrefix("[") {
            // [IPv6]:port
            if let end = host.firstIndex(of: "]") {
                host = String(host[host.startIndex...end])
            }
        } else if host.filter({ $0 == ":" }).count == 1 {
            // IPv4 or name with a port
            host = String(host.split(separator: ":")[0])
        } else if host.contains(":") {
            // Bare IPv6
            host = "[\(host)]"
        }
        return URL(string: "https://\(host):47990/pin")
    }
}

struct AppItem: Identifiable, Equatable, Hashable {
    var id: String { appId }
    let appId: String
    let hostId: String
    var name: String
    var hidden: Bool
    var hdr: Bool
    var running: Bool
    var artPath: String?
}

struct PairingSession: Identifiable, Equatable {
    enum Phase: Equatable {
        case starting
        case waiting(pin: String)
        case success
        case failed(String)
    }

    let id = UUID()
    let hostId: String
    let hostName: String
    let webUIURL: URL?
    let isGameStream: Bool
    var phase: Phase
}

struct AlertItem: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    var showsHelp = false
}

@MainActor
final class AppModel: NSObject, ObservableObject {
    static let shared = AppModel()

    // Snapshots for the views
    @Published private(set) var hosts: [HostItem] = []
    @Published private(set) var appsByHost: [String: [AppItem]] = [:]
    @Published private(set) var connectingHostIds: Set<String> = []
    @Published private(set) var refreshingHostIds: Set<String> = []
    @Published private(set) var quittingHostIds: Set<String> = []
    @Published private(set) var boxArtVersion = 0
    @Published private(set) var isStreaming = false
    @Published private(set) var networkTestRunning = false

    // Navigation and presentation
    @Published var openHostId: String?
    @Published var pairing: PairingSession?
    @Published var alert: AlertItem?
    @Published var offlineHostId: String?
    @Published var removeHostId: String?
    @Published var isSettingsPresented = false
    @Published var isAddHostPresented = false
    @Published var toast: Toast?

    let isDemo: Bool

    private var hostObjects: [String: TemporaryHost] = [:]
    private var discovery: DiscoveryManager?
    private var assetManager: AppAssetManager?
    private var clientCert: Data?
    private let pairQueue = OperationQueue()
    private var pollTimer: Timer?
    private var started = false
    private var inBackground = false
    private var pairingHost: TemporaryHost?
    private weak var rootController: UIViewController?
    private weak var streamController: UIViewController?
    private var knownArtPaths = Set<String>()
    private var artBumpPending = false
    private var toastTask: Task<Void, Never>?

    override init() {
#if DEBUG
        isDemo = UserDefaults.standard.bool(forKey: "MLDemo")
#else
        isDemo = false
#endif
        super.init()
    }

    // MARK: - Lifecycle

    func attach(to controller: UIViewController) {
        rootController = controller
    }

    var window: UIWindow? {
        rootController?.view.window
    }

    func start() {
        guard !started else { return }
        started = true

#if DEBUG
        // Testing hook for simulator screenshots: -MLOrientation landscape|portrait
        if let orientation = UserDefaults.standard.string(forKey: "MLOrientation") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated {
                    let mask: UIInterfaceOrientationMask = orientation == "landscape" ? .landscapeRight : .portrait
                    self.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
                }
            }
        }
#endif

#if DEBUG
        if isDemo {
            loadDemoData()
            return
        }
#endif

        // Same order as the old main screen: client identity, saved PCs, then discovery
        CryptoManager.generateKeyPairUsingSSL()
        clientCert = CryptoManager.readCertFromFile()

        // Settings can't be saved until the device ID exists, which a fresh
        // install only gets here
        _ = IdManager.getUniqueId()
        SettingsStore.adoptScreenMatchDefault(window: window)

        let saved = MLBridge.savedHosts()
        for host in saved {
            hostObjects[host.uuid] = host
        }
        assetManager = AppAssetManager(callback: self)
        discovery = DiscoveryManager(hosts: saved, andCallback: self)

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(appDidBecomeActive),
                           name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(appWillResignActive),
                           name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(pendingShortcutAction),
                           name: Notification.Name("MLPendingShortcutAction"), object: nil)

        discovery?.startDiscovery()
        rebuild()
        updateShortcuts()

        // Discovery changes host state on its own threads; the old screen
        // re-read it every second, so do the same. Not during a stream: nothing
        // shows it then, and the main thread is busy with touch input.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard !self.isStreaming else { return }
                self.rebuild()
            }
        }

        // Like before, go straight to a lone PC's apps
        var openLonePC = saved.count == 1
#if DEBUG
        if UserDefaults.standard.bool(forKey: "MLNoAutoOpen") {
            openLonePC = false
        }
#endif
        if openLonePC, let only = saved.first {
            autoOpen(only)
        }
        handlePendingShortcut()

#if DEBUG
        // Testing hook: add a PC by address at launch (-MLAutoAdd 192.168.1.6)
        if let address = UserDefaults.standard.string(forKey: "MLAutoAdd"), saved.isEmpty {
            addHost(address: address) { error in
                if let error {
                    MLBridge.log("Auto add failed: \(error)", level: .error)
                }
            }
        }
#endif
    }

    @objc private func appDidBecomeActive() {
        inBackground = false
        guard !isStreaming else { return }

        // Reset state first so PCs removed earlier can be found again
        discovery?.resetDiscoveryState()
        discovery?.startDiscovery()

        // Refresh the open PC's apps and what it's playing
        if let id = openHostId, let host = hostObjects[id], host.pairState == .paired {
            refresh(host)
        }
        handlePendingShortcut()
    }

    @objc private func appWillResignActive() {
        inBackground = true
        discovery?.stopDiscovery()
    }

    @objc private func pendingShortcutAction() {
        handlePendingShortcut()
    }

    private func handlePendingShortcut() {
        guard let delegate = UIApplication.shared.delegate as? AppDelegate,
              let uuid = delegate.pcUuidToLoad else { return }
        let match = hostObjects[uuid]
        delegate.pcUuidToLoad = nil
        if let handler = delegate.shortcutCompletionHandler {
            handler(match != nil)
            delegate.shortcutCompletionHandler = nil
        }
        if let match, openHostId != match.uuid, !isStreaming {
            autoOpen(match, force: true)
        }
    }

    // MARK: - Threading helpers

    nonisolated private func runInBackground(_ work: @escaping @Sendable () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async(execute: work)
    }

    nonisolated private func runOnMain(_ work: @escaping @Sendable @MainActor () -> Void) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                work()
            }
        }
    }

    // MARK: - Snapshots

    func rebuild() {
        if isDemo { return }

        var newHosts: [HostItem] = []
        var newApps: [String: [AppItem]] = [:]

        for host in hostObjects.values {
            let current = host.currentGame
            let runningId = (current == nil || current == "0") ? nil : current

            var items: [AppItem] = []
            for app in MLBridge.apps(for: host) {
                guard let appId = app.id else { continue }
                var artPath: String? = nil
                if let path = MLBridge.boxArtPath(for: app) {
                    if knownArtPaths.contains(path) || FileManager.default.fileExists(atPath: path) {
                        knownArtPaths.insert(path)
                        artPath = path
                    }
                }
                items.append(AppItem(appId: appId,
                                     hostId: host.uuid,
                                     name: app.name ?? "Untitled",
                                     hidden: app.hidden,
                                     hdr: app.hdrSupported,
                                     running: appId == runningId,
                                     artPath: artPath))
            }
            items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            newApps[host.uuid] = items

            let running = items.first(where: { $0.running })
            var preview = items.filter { !$0.hidden && !$0.running && $0.artPath != nil }
            if let running {
                preview.insert(running, at: 0)
            }

            let status: HostStatus
            switch host.state {
            case .online: status = .online
            case .offline: status = .offline
            default: status = .checking
            }

            newHosts.append(HostItem(id: host.uuid,
                                     name: host.name,
                                     status: status,
                                     pairState: host.pairState,
                                     address: host.activeAddress,
                                     runningAppId: running?.appId,
                                     runningAppName: running?.name,
                                     appCount: items.filter { !$0.hidden }.count,
                                     previewApps: Array(preview.prefix(4)),
                                     canWake: MLBridge.hasMacAddress(host),
                                     isGameStream: host.isNvidiaServerSoftware))
        }

        newHosts.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if newHosts != hosts {
            hosts = newHosts
        }
        if newApps != appsByHost {
            appsByHost = newApps
        }
    }

    func host(_ id: String?) -> HostItem? {
        guard let id else { return nil }
        return hosts.first { $0.id == id }
    }

    func apps(for hostId: String) -> [AppItem] {
        appsByHost[hostId] ?? []
    }

    private func temporaryApp(_ item: AppItem) -> TemporaryApp? {
        guard let host = hostObjects[item.hostId] else { return nil }
        return MLBridge.apps(for: host).first { $0.id == item.appId }
    }

    // MARK: - Opening a PC

    private enum ConnectResult {
        case online, offline, failed
    }

    /// Opens a PC the user tapped: its apps if paired, pairing if not,
    /// or the offline options if it can't be reached
    func open(_ hostId: String) {
        guard let host = hostObjects[hostId] else { return }
        Haptics.tap()

        if host.state == .offline {
            offlineHostId = hostId
            return
        }

        // Fast path: known good, so show the saved apps right away and refresh behind them
        if host.state == .online && host.pairState == .paired && !host.appList.isEmpty {
            openHostId = hostId
            refreshApps(host, interactive: true)
            return
        }

        guard !connectingHostIds.contains(hostId) else { return }
        connect(host, interactive: true) { result in
            switch result {
            case .offline:
                self.offlineHostId = hostId
            case .failed:
                break
            case .online:
                if host.pairState == .paired {
                    self.openHostId = hostId
                    self.refreshApps(host, interactive: true)
                } else {
                    self.beginPairing(host)
                }
            }
        }
    }

    /// Opens a PC without the user tapping it (launch, shortcuts). Only goes in when it's paired.
    private func autoOpen(_ host: TemporaryHost, force: Bool = false) {
        let hostId = host.uuid
        connect(host, interactive: false) { result in
            guard result == .online, host.pairState == .paired else { return }
            guard !self.isStreaming, self.pairing == nil, force || self.openHostId == nil else { return }
            self.openHostId = hostId
            self.refreshApps(host, interactive: false)
        }
    }

    /// Re-reads a paired PC's status and apps, without changing what's on screen
    private func refresh(_ host: TemporaryHost) {
        connect(host, interactive: false) { result in
            guard result == .online, host.pairState == .paired else { return }
            self.refreshApps(host, interactive: false)
        }
    }

    /// Waits for the PC's status to be known, then asks it for serverinfo
    private func connect(_ host: TemporaryHost, interactive: Bool,
                         then completion: @escaping @MainActor (ConnectResult) -> Void) {
        let hostId = host.uuid
        connectingHostIds.insert(hostId)
        let disc = discovery

        runInBackground {
            var waits = 0
            while host.state == .unknown && waits < 30 {
                Thread.sleep(forTimeInterval: 0.5)
                waits += 1
            }

            guard host.state == .online else {
                self.runOnMain {
                    self.connectingHostIds.remove(hostId)
                    self.rebuild()
                    completion(.offline)
                }
                return
            }

            // Exempt the PC from discovery while handling the request
            disc?.pauseDiscovery(for: host)
            let error = MLBridge.refreshServerInfo(for: host)
            disc?.resumeDiscovery(for: host)

            self.runOnMain {
                self.connectingHostIds.remove(hostId)
                if let error {
                    host.state = .offline
                    if interactive {
                        Haptics.error()
                        self.alert = AlertItem(title: "Couldn't Connect", message: error, showsHelp: true)
                    }
                    self.rebuild()
                    completion(.failed)
                    return
                }
                self.rebuild()
                completion(.online)
            }
        }
    }

    // MARK: - Apps

    func refreshApps(_ hostId: String) {
        guard let host = hostObjects[hostId] else { return }
        refreshApps(host, interactive: true)
    }

    /// For pull to refresh
    func refreshAppsAndWait(_ hostId: String) async {
        guard let host = hostObjects[hostId] else { return }
        refresh(host)
        // Give the refresh time to start, then wait for it to finish
        try? await Task.sleep(nanoseconds: 300_000_000)
        while connectingHostIds.contains(hostId) || refreshingHostIds.contains(hostId) {
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    private func refreshApps(_ host: TemporaryHost, interactive: Bool) {
        let hostId = host.uuid
        guard !refreshingHostIds.contains(hostId) else { return }
        refreshingHostIds.insert(hostId)
        let disc = discovery

        runInBackground {
            disc?.pauseDiscovery(for: host)
            let error = MLBridge.refreshAppList(for: host)
            disc?.resumeDiscovery(for: host)

            self.runOnMain {
                self.refreshingHostIds.remove(hostId)
                if let error {
                    host.state = .offline
                    if interactive && self.openHostId == hostId {
                        Haptics.error()
                        self.alert = AlertItem(title: "Connection Interrupted", message: error, showsHelp: true)
                        self.openHostId = nil
                    }
                } else {
                    self.assetManager?.stopRetrieving()
                    self.assetManager?.retrieveAssets(from: host)
                    self.updateShortcuts()
                }
                self.rebuild()
            }
        }
    }

    func setHidden(_ hidden: Bool, for item: AppItem) {
        guard let app = temporaryApp(item) else { return }
        app.hidden = hidden
        MLBridge.save(app)
        Haptics.tap()
        rebuild()
    }

    // MARK: - Pairing

    private func beginPairing(_ host: TemporaryHost) {
        guard let cert = clientCert else { return }
        let item = self.host(host.uuid)
        pairingHost = host
        pairing = PairingSession(hostId: host.uuid,
                                 hostName: host.name,
                                 webUIURL: item?.webUIURL,
                                 isGameStream: host.isNvidiaServerSoftware,
                                 phase: .starting)
        let disc = discovery
        let queue = pairQueue

        runInBackground {
            // Polling the server while pairing causes the server to screw up
            disc?.stopDiscoveryBlocking()
            let http = HttpManager(host: host)
            if let pairManager = PairManager(manager: http, clientCert: cert, callback: self) {
                queue.addOperation(pairManager)
            }
        }
    }

    func retryPairing() {
        guard let session = pairing, let host = hostObjects[session.hostId] else { return }
        pairing = nil
        // Let the sheet go away before the new one comes up
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            MainActor.assumeIsolated {
                self.beginPairing(host)
            }
        }
    }

    /// The pairing sheet went away (cancelled, swiped down, or finished)
    func pairingSheetDismissed() {
        if pairingHost != nil {
            // Cancelled while still waiting. The PC keeps waiting for the PIN
            // for a while, but there's nothing more to show.
            discovery?.startDiscovery()
        }
    }

    private func showPairingPIN(_ pin: String) {
        pairing?.phase = .waiting(pin: pin)
    }

    private func pairingSucceeded(_ serverCert: Data?) {
        guard let host = pairingHost else { return }
        pairingHost = nil
        if let serverCert {
            host.serverCert = serverCert
        }
        host.pairState = .paired
        discovery?.startDiscovery()

        guard pairing != nil else {
            // Cancelled on this device, but the PIN went in anyway: keep the pairing
            refreshApps(host, interactive: false)
            return
        }

        Haptics.success()
        pairing?.phase = .success
        rebuild()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            MainActor.assumeIsolated {
                self.pairing = nil
                self.openHostId = host.uuid
                self.refreshApps(host, interactive: true)
            }
        }
    }

    private func pairingFailed(_ message: String) {
        pairingHost = nil
        discovery?.startDiscovery()
        guard pairing != nil else { return }
        Haptics.error()
        pairing?.phase = .failed(message)
    }

    // MARK: - Streaming

    func launch(_ item: AppItem) {
        guard let app = temporaryApp(item) else { return }
#if DEBUG
        if isDemo {
            showToast(icon: "play.fill", "Demo: would start \(item.name)")
            return
        }
#endif
        startStream(app)
    }

    /// Quits the running app, then starts another
    func quitThenLaunch(_ item: AppItem) {
        quitRunningApp(on: item.hostId) {
            self.launch(item)
        }
    }

    private func startStream(_ app: TemporaryApp) {
        guard !isStreaming, let presenter = topViewController() else { return }
        assetManager?.stopRetrieving()

        let config = MLBridge.streamConfiguration(for: app, window: window)
        let hostId = app.host?.uuid
        let controller = MLBridge.streamViewController(configuration: config) {
            MainActor.assumeIsolated {
                self.streamFinished(hostId: hostId)
            }
        }

        Haptics.tap()
        isStreaming = true
        // The old screen stopped discovery while streaming, so the PC isn't polled
        discovery?.stopDiscovery()
        streamController = controller
        presenter.present(controller, animated: true)
    }

    private func streamFinished(hostId: String?) {
        if let presenting = streamController?.presentingViewController {
            presenting.dismiss(animated: true)
        }
        streamController = nil
        isStreaming = false

        // Back on the PC list or apps: refresh discovery and what's playing
        if !inBackground {
            discovery?.resetDiscoveryState()
            discovery?.startDiscovery()
        }
        if let hostId, let host = hostObjects[hostId] {
            refresh(host)
        }
    }

    private func topViewController() -> UIViewController? {
        var top = rootController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }

    // MARK: - Quitting

    func quitRunningApp(on hostId: String, then next: (@MainActor () -> Void)? = nil) {
#if DEBUG
        if isDemo {
            showToast(icon: "xmark.circle", "Demo: would quit the running app")
            return
        }
#endif
        guard let host = hostObjects[hostId], !quittingHostIds.contains(hostId) else { return }
        quittingHostIds.insert(hostId)
        let disc = discovery

        runInBackground {
            disc?.pauseDiscovery(for: host)
            let error = MLBridge.quitApp(on: host)
            disc?.resumeDiscovery(for: host)

            self.runOnMain {
                self.quittingHostIds.remove(hostId)
                self.rebuild()
                if let error {
                    Haptics.error()
                    self.alert = AlertItem(title: "Couldn't Quit", message: error)
                } else {
                    Haptics.success()
                    next?()
                }
            }
        }
    }

    // MARK: - PC actions

    func wake(_ hostId: String) {
        guard let host = hostObjects[hostId] else { return }
        let name = host.name
        runInBackground {
            MLBridge.wake(host)
            self.runOnMain {
                Haptics.success()
                self.showToast(icon: "power", "Wake signal sent to \(name). It can take a minute to come online.")
            }
        }
    }

    func testNetwork() {
        guard !networkTestRunning else { return }
#if DEBUG
        if isDemo {
            alert = AlertItem(title: "Network Test", message: "This network doesn't appear to be blocking Moonlight.")
            return
        }
#endif
        withAnimation { networkTestRunning = true }
        runInBackground {
            let result = MLBridge.networkTestResult()
            self.runOnMain {
                withAnimation { self.networkTestRunning = false }
                self.alert = AlertItem(title: "Network Test", message: result)
            }
        }
    }

    func remove(_ hostId: String) {
        guard let host = hostObjects[hostId] else { return }
        discovery?.removeHost(fromDiscovery: host)
        MLBridge.deleteSavedHost(host)
        hostObjects[hostId] = nil
        if openHostId == hostId {
            openHostId = nil
        }
        Haptics.success()
        rebuild()
        updateShortcuts()
    }

    func copyAddress(_ hostId: String) {
        guard let address = host(hostId)?.address else { return }
        UIPasteboard.general.string = address
        showToast(icon: "doc.on.doc", "Address copied")
    }

    /// Adds a PC by address. Calls back with nil on success or the error to show.
    func addHost(address: String, completion: @escaping @MainActor (String?) -> Void) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion("Enter the PC's IP address or hostname.")
            return
        }
#if DEBUG
        if isDemo {
            completion("Demo mode can't add PCs.")
            return
        }
#endif
        guard let disc = discovery else { return }

        runInBackground {
            disc.discoverHost(trimmed) { host, error in
                if let host {
                    let newHostId = host.uuid
                    self.runOnMain {
                        self.hostObjects[newHostId] = host
                        self.rebuild()
                        self.updateShortcuts()
                        Haptics.success()
                        completion(nil)
                        // Pair right away if it needs it
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            MainActor.assumeIsolated {
                                self.open(newHostId)
                            }
                        }
                    }
                } else {
                    var message = error ?? "Moonlight couldn't find a PC at that address."
                    if MLBridge.networkBlocksHostPorts() {
                        message += "\n\nYour device's network connection is blocking Moonlight. Streaming may not work while connected to this network."
                    }
                    let finalMessage = message
                    self.runOnMain {
                        Haptics.error()
                        completion(finalMessage)
                    }
                }
            }
        }
    }

    // MARK: - Shortcuts

    private func updateShortcuts() {
        // Pair state may be unknown if we haven't polled it yet, but the app list
        // count persists for paired PCs
        let paired = hostObjects.values
            .filter { !$0.appList.isEmpty }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        UIApplication.shared.shortcutItems = paired.map { host in
            UIApplicationShortcutItem(type: "PC",
                                      localizedTitle: host.name,
                                      localizedSubtitle: nil,
                                      icon: UIApplicationShortcutIcon(type: .play),
                                      userInfo: ["UUID": host.uuid as NSString])
        }
    }

    // MARK: - Toasts

    func showToast(icon: String, _ message: String) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            toast = Toast(icon: icon, message: message)
        }
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.3)) {
                self.toast = nil
            }
        }
    }

    // MARK: - Box art

    fileprivate func boxArtArrived(path: String?) {
        if let path {
            BoxArtCache.shared.forget(path)
            knownArtPaths.insert(path)
        }
        // Many arrive at once; redraw once for the batch
        guard !artBumpPending else { return }
        artBumpPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            MainActor.assumeIsolated {
                self.artBumpPending = false
                self.rebuild()
                self.boxArtVersion += 1
            }
        }
    }

#if DEBUG
    // MARK: - Demo data for screenshots (launch with -MLDemo YES)

    private func loadDemoData() {
        func apps(_ hostId: String, _ names: [String], running: String? = nil) -> [AppItem] {
            names.enumerated().map { index, name in
                AppItem(appId: "\(index + 1)", hostId: hostId, name: name, hidden: name == "Steam Big Picture",
                        hdr: index % 3 == 0, running: name == running, artPath: nil)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }

        let gameList = ["Desktop", "Virtual Display", "Steam Big Picture", "Cyberpunk 2077", "Forza Horizon 5",
                        "Hades II", "Elden Ring", "Balatro", "Hollow Knight: Silksong", "Microsoft Flight Simulator",
                        "Baldur's Gate 3", "Rocket League"]
        let main = apps("demo-1", gameList, running: "Hades II")
        appsByHost = [
            "demo-1": main,
            "demo-2": apps("demo-2", ["Desktop", "Steam Big Picture", "Stardew Valley"]),
            "demo-3": [],
        ]
        hosts = [
            HostItem(id: "demo-1", name: "DAVESTATION", status: .online, pairState: .paired,
                     address: "192.168.1.6", runningAppId: main.first { $0.running }?.appId,
                     runningAppName: "Hades II", appCount: main.filter { !$0.hidden }.count,
                     previewApps: Array(main.filter { !$0.hidden }.prefix(4)), canWake: true, isGameStream: false),
            HostItem(id: "demo-2", name: "Living Room PC", status: .offline, pairState: .paired,
                     address: "192.168.1.20", runningAppId: nil, runningAppName: nil, appCount: 3,
                     previewApps: [], canWake: true, isGameStream: false),
            HostItem(id: "demo-3", name: "Studio Mac", status: .online, pairState: .unpaired,
                     address: "192.168.1.31", runningAppId: nil, runningAppName: nil, appCount: 0,
                     previewApps: [], canWake: false, isGameStream: false),
        ]

        let screen = UserDefaults.standard.string(forKey: "MLDemoScreen") ?? ""
        let landscape = UserDefaults.standard.bool(forKey: "MLDemoLandscape")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            MainActor.assumeIsolated {
                if landscape, let scene = self.window?.windowScene {
                    scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }
                }
                switch screen {
                case "stream":
                    // A stream to nowhere: shows the loading screen, then the failure alert
                    self.openHostId = "demo-1"
                    let host = TemporaryHost()
                    host.uuid = "demo-stream"
                    host.name = "Nowhere"
                    host.activeAddress = "127.0.0.1"
                    host.httpsPort = 47984
                    let app = TemporaryApp()
                    app.id = "1"
                    app.name = "Hades II"
                    app.host = host
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        MainActor.assumeIsolated {
                            self.startStream(app)
                        }
                    }
                case "library":
                    self.openHostId = "demo-1"
                case "settings":
                    self.isSettingsPresented = true
                case "add":
                    self.isAddHostPresented = true
                case "pairing":
                    self.pairing = PairingSession(hostId: "demo-3", hostName: "Studio Mac",
                                                  webUIURL: URL(string: "https://192.168.1.31:47990/pin"),
                                                  isGameStream: false, phase: .waiting(pin: "4164"))
                case "offline":
                    self.offlineHostId = "demo-2"
                default:
                    break
                }
            }
        }
    }
#endif
}

// MARK: - Callbacks from the Objective-C networking code (background threads)

extension AppModel: DiscoveryCallback {
    nonisolated func updateAllHosts(_ hosts: [Any]!) {
        let list = (hosts ?? []).compactMap { $0 as? TemporaryHost }
        runOnMain {
            var objects: [String: TemporaryHost] = [:]
            for host in list {
                objects[host.uuid] = host
            }
            self.hostObjects = objects
            self.rebuild()
            self.updateShortcuts()
        }
    }
}

extension AppModel: PairCallback {
    nonisolated func startPairing(_ PIN: String!) {
        let pin = PIN ?? ""
        // Synchronous so the PIN is up before any failure callback can arrive
        DispatchQueue.main.sync {
            MainActor.assumeIsolated {
                self.showPairingPIN(pin)
            }
        }
    }

    nonisolated func pairSuccessful(_ serverCert: Data!) {
        let cert = serverCert
        runOnMain {
            self.pairingSucceeded(cert)
        }
    }

    nonisolated func pairFailed(_ message: String!) {
        let text = (message?.isEmpty == false) ? message! : "Pairing failed."
        runOnMain {
            self.pairingFailed(text)
        }
    }

    nonisolated func alreadyPaired() {
        runOnMain {
            self.pairingSucceeded(nil)
        }
    }
}

extension AppModel: AppAssetCallback {
    nonisolated func receivedAsset(for app: TemporaryApp!) {
        let path = app.flatMap { MLBridge.boxArtPath(for: $0) }
        runOnMain {
            self.boxArtArrived(path: path)
        }
    }
}
