//
//  RootView.swift
//  Moonlight
//
//  The interface's root: a navigation stack on phones and a split view on wide
//  screens (iPad, iPhone Duo unfolded), plus the app-wide sheets and alerts.
//

import SwiftUI
import UIKit

@objc(MLRootViewControllerFactory)
final class RootViewControllerFactory: NSObject {
    @MainActor @objc static func makeRootViewController() -> UIViewController {
        let model = AppModel.shared
        let controller = RootHostingController(rootView: AnyView(RootView().environmentObject(model)))
        model.attach(to: controller)
        return controller
    }
}

final class RootHostingController: UIHostingController<AnyView> {
    override var preferredStatusBarStyle: UIStatusBarStyle {
        .lightContent
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .phone ? .allButUpsideDown : .all
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL

    private static let troubleshootingURL = URL(string: "https://github.com/moonlight-stream/moonlight-docs/wiki/Troubleshooting")!

    var body: some View {
        GeometryReader { geo in
            Group {
                if sizeClass == .regular && geo.size.width >= 700 {
                    SplitLayout()
                } else {
                    StackLayout()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea(.keyboard)
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        .sheet(item: $model.pairing, onDismiss: { model.pairingSheetDismissed() }) { _ in
            PairingSheet()
                .environmentObject(model)
        }
        .sheet(isPresented: $model.isSettingsPresented) {
            SettingsView(window: model.window)
                .environmentObject(model)
        }
        .sheet(isPresented: $model.isAddHostPresented) {
            AddHostSheet()
                .environmentObject(model)
                .presentationDetents([.medium, .large])
        }
        .alert(model.alert?.title ?? "", isPresented: alertBinding, presenting: model.alert) { alert in
            if alert.showsHelp {
                Button("Troubleshooting Guide") {
                    openURL(Self.troubleshootingURL)
                }
            }
            Button("OK", role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
        .confirmationDialog(offlineTitle, isPresented: offlineBinding, titleVisibility: .visible,
                            presenting: model.host(model.offlineHostId)) { host in
            if host.canWake {
                Button("Wake PC") {
                    model.wake(host.id)
                }
            }
            Button("Test Network") {
                model.testNetwork()
            }
            Button("Troubleshooting Guide") {
                openURL(Self.troubleshootingURL)
            }
            Button("Remove Computer", role: .destructive) {
                model.removeHostId = host.id
            }
            Button("Cancel", role: .cancel) {}
        } message: { host in
            Text(host.canWake
                 ? "Make sure it's turned on and connected to the network, or wake it from here."
                 : "Make sure it's turned on and connected to the network. Wake-on-LAN isn't available until Moonlight has seen the PC online.")
        }
        .alert("Remove \(model.host(model.removeHostId)?.name ?? "Computer")?", isPresented: removeBinding,
               presenting: model.removeHostId) { id in
            Button("Remove", role: .destructive) {
                model.remove(id)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("You'll need to pair again to stream from it.")
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                ToastView(toast: toast)
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onTapGesture {
                        withAnimation { model.toast = nil }
                    }
            }
        }
        .overlay {
            if model.networkTestRunning {
                BusyOverlay(message: "Testing your network…")
            }
        }
        .onAppear {
            model.start()
        }
    }

    private var offlineTitle: String {
        "\(model.host(model.offlineHostId)?.name ?? "This PC") is offline"
    }

    private var alertBinding: Binding<Bool> {
        Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })
    }

    private var offlineBinding: Binding<Bool> {
        Binding(get: { model.offlineHostId != nil }, set: { if !$0 { model.offlineHostId = nil } })
    }

    private var removeBinding: Binding<Bool> {
        Binding(get: { model.removeHostId != nil }, set: { if !$0 { model.removeHostId = nil } })
    }
}

/// Phones: PC cards, then a PC's apps pushed on top
struct StackLayout: View {
    @EnvironmentObject private var model: AppModel

    private var path: Binding<[String]> {
        Binding(get: { model.openHostId.map { [$0] } ?? [] },
                set: { model.openHostId = $0.last })
    }

    var body: some View {
        NavigationStack(path: path) {
            HostListView()
                .navigationDestination(for: String.self) { hostId in
                    AppLibraryView(hostId: hostId)
                }
        }
    }
}

/// Wide screens: PCs in a sidebar, the chosen PC's apps beside them
struct SplitLayout: View {
    @EnvironmentObject private var model: AppModel
    @State private var columns: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            HostSidebar()
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 360)
        } detail: {
            NavigationStack {
                if let hostId = model.openHostId {
                    AppLibraryView(hostId: hostId)
                        .id(hostId)
                } else {
                    SplitPlaceholder()
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
    }
}

struct SplitPlaceholder: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
            AppBackground()
            if model.hosts.isEmpty {
                EmptyHostsView()
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(Theme.accentGradient)
                    Text("Choose a Computer")
                        .font(.title2.weight(.bold))
                    Text("Pick a PC on the left to see its apps and games.")
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .padding(32)
            }
        }
    }
}
