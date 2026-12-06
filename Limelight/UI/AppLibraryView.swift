//
//  AppLibraryView.swift
//  Moonlight
//
//  A PC's apps: what's playing now, then a searchable grid of box art.
//

import SwiftUI

struct AppLibraryView: View {
    let hostId: String

    @EnvironmentObject private var model: AppModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var query = ""
    @State private var showHidden = false
    @State private var pendingLaunch: AppItem?

    private var host: HostItem? { model.host(hostId) }
    private var allApps: [AppItem] { model.apps(for: hostId) }

    private var runningApp: AppItem? {
        allApps.first { $0.running }
    }

    private var visibleApps: [AppItem] {
        var apps = allApps.filter { showHidden || !$0.hidden }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            apps = apps.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
        }
        return apps
    }

    private var hiddenCount: Int { allApps.filter(\.hidden).count }
    private var isLoading: Bool {
        model.refreshingHostIds.contains(hostId) || model.connectingHostIds.contains(hostId)
    }

    private var tileWidth: CGFloat { sizeClass == .regular ? 150 : 104 }

    /// A handful of apps fit on one screen; search only earns its space past that
    private var showsSearch: Bool { allApps.count > 8 || !query.isEmpty }

    private var sectionHeader: some View {
        SectionHeader(title: query.isEmpty ? "Library" : "Results",
                      detail: allApps.isEmpty ? nil : "\(visibleApps.count)",
                      loading: isLoading && !allApps.isEmpty)
    }

    /// The heading, with the search field beside it on wide screens and below it on narrow ones
    @ViewBuilder
    private var libraryHeader: some View {
        if showsSearch {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    sectionHeader
                    LibrarySearchField(text: $query)
                        .frame(width: 260)
                }
                .frame(minWidth: 560)

                VStack(alignment: .leading, spacing: 12) {
                    sectionHeader
                    LibrarySearchField(text: $query)
                }
            }
        } else {
            sectionHeader
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if let host, host.status == .offline {
                    OfflineBanner(host: host)
                }

                if let running = runningApp, query.isEmpty {
                    NowPlayingCard(app: running, hostId: hostId)
                }

                VStack(alignment: .leading, spacing: 14) {
                    libraryHeader

                    if allApps.isEmpty {
                        if isLoading {
                            LoadingTiles(tileWidth: tileWidth)
                        } else {
                            EmptyLibrary()
                        }
                    } else if visibleApps.isEmpty {
                        Text("No apps match \u{201C}\(query)\u{201D}")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 120)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth, maximum: tileWidth * 1.35), spacing: 14, alignment: .top)],
                                  alignment: .leading, spacing: 18) {
                            ForEach(visibleApps) { app in
                                AppTile(app: app, runningApp: runningApp) { tapped in
                                    handleTap(tapped)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 32)
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: runningApp?.appId)
            .animation(.easeInOut(duration: 0.25), value: showHidden)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(AppBackground())
        .navigationTitle(host?.name ?? "Apps")
        .navigationBarTitleDisplayMode(.large)
        .refreshable {
            await model.refreshAppsAndWait(hostId)
        }
        .toolbar {
            // A single item: iPhone Duo's folded screen puts toolbar buttons in a
            // side rail, where an item holding a spinner showed as an empty bubble.
            // The refresh spinner sits next to the Library heading instead.
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle(isOn: $showHidden) {
                        Label("Show Hidden Apps", systemImage: "eye")
                    }
                    .disabled(hiddenCount == 0 && !showHidden)

                    Button {
                        model.refreshApps(hostId)
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }

                    if let host {
                        Divider()
                        if host.canWake {
                            Button {
                                model.wake(hostId)
                            } label: {
                                Label("Wake PC", systemImage: "power")
                            }
                        }
                        if let url = host.webUIURL {
                            Link(destination: url) {
                                Label("Open Web UI", systemImage: "safari")
                            }
                        }
                        Button {
                            model.testNetwork()
                        } label: {
                            Label("Test Network", systemImage: "network")
                        }
                    }

                    Divider()
                    Button {
                        model.isSettingsPresented = true
                    } label: {
                        Label("Stream Settings", systemImage: "slider.horizontal.3")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("More")
            }
        }
        .confirmationDialog(confirmationTitle, isPresented: pendingLaunchBinding, titleVisibility: .visible) {
            if let app = pendingLaunch, let running = runningApp {
                Button("Resume \(running.name)") {
                    model.launch(running)
                }
                Button("Quit \(running.name) and Start \(app.name)", role: .destructive) {
                    model.quitThenLaunch(app)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only one app can stream at a time. Unsaved progress in \(runningApp?.name ?? "the running app") may be lost if you quit it.")
        }
    }

    private var confirmationTitle: String {
        "\(runningApp?.name ?? "Another app") is running"
    }

    private var pendingLaunchBinding: Binding<Bool> {
        Binding(get: { pendingLaunch != nil }, set: { if !$0 { pendingLaunch = nil } })
    }

    private func handleTap(_ app: AppItem) {
        if let running = runningApp, running.appId != app.appId {
            Haptics.tap()
            pendingLaunch = app
        } else {
            model.launch(app)
        }
    }
}

// MARK: - Now playing

struct NowPlayingCard: View {
    let app: AppItem
    let hostId: String
    @EnvironmentObject private var model: AppModel
    @State private var confirmQuit = false

    private var quitting: Bool { model.quittingHostIds.contains(hostId) }

    private var art: some View {
        BoxArtView(app: app, showsTitleOnPlaceholder: false)
            .frame(width: 72, height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.5), radius: 12, y: 6)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("NOW PLAYING", systemImage: "dot.radiowaves.left.and.right")
                .font(.caption.weight(.heavy))
                .foregroundStyle(Theme.online)
                .symbolEffect(.variableColor.iterative, options: .repeating)

            Text(app.name)
                .font(.title2.weight(.bold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            Button {
                model.launch(app)
            } label: {
                Label("Resume", systemImage: "play.fill")
                    .font(.headline)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)

            Button(role: .destructive) {
                confirmQuit = true
            } label: {
                Group {
                    if quitting {
                        ProgressView()
                    } else {
                        Label("Quit", systemImage: "xmark")
                            .lineLimit(1)
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(Theme.danger)
            .disabled(quitting)
        }
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }

    var body: some View {
        // Buttons beside the title when there's room, below it when there isn't
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                art
                titleBlock
                Spacer(minLength: 16)
                buttons
                    .frame(width: 280)
            }
            .frame(minWidth: 620)

            VStack(spacing: 16) {
                HStack(spacing: 16) {
                    art
                    titleBlock
                    Spacer(minLength: 0)
                }
                buttons
            }
        }
        .padding(16)
        .background {
            // The app's art, blurred, behind the card
            ZStack {
                BoxArtView(app: app, showsTitleOnPlaceholder: false)
                    .scaleEffect(1.6)
                    .blur(radius: 40)
                    .opacity(0.55)
                LinearGradient(colors: [Theme.base.opacity(0.35), Theme.base.opacity(0.75)],
                               startPoint: .top, endPoint: .bottom)
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .strokeBorder(Theme.online.opacity(0.35), lineWidth: 1)
        }
        .transition(.asymmetric(insertion: .scale(scale: 0.95).combined(with: .opacity), removal: .opacity))
        .confirmationDialog("Quit \(app.name)?", isPresented: $confirmQuit, titleVisibility: .visible) {
            Button("Quit App", role: .destructive) {
                model.quitRunningApp(on: hostId)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Unsaved progress may be lost.")
        }
    }
}

// MARK: - Tiles

struct AppTile: View {
    let app: AppItem
    let runningApp: AppItem?
    let onTap: (AppItem) -> Void

    @EnvironmentObject private var model: AppModel

    var body: some View {
        Button {
            onTap(app)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                BoxArtView(app: app, showsTitleOnPlaceholder: false)
                    .aspectRatio(3 / 4, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(app.running ? Theme.online : Color.white.opacity(0.08),
                                          lineWidth: app.running ? 2.5 : 1)
                    }
                    .overlay(alignment: .topLeading) {
                        // Small enough to leave the art readable; the green
                        // border and the Now Playing card say the rest
                        if app.running {
                            Image(systemName: "play.fill")
                                .font(.system(size: 9, weight: .black))
                                .foregroundStyle(.black)
                                .frame(width: 22, height: 22)
                                .background(Theme.online, in: Circle())
                                .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                                .padding(6)
                                .accessibilityLabel("Playing")
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 4) {
                            if app.hidden {
                                badge("eye.slash.fill")
                            }
                        }
                        .padding(7)
                    }
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                    .opacity(app.hidden ? 0.45 : 1)

                Text(app.name)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(app.hidden ? .secondary : .primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.94))
        .contextMenu {
            Button {
                model.launch(app.running || runningApp == nil ? app : runningApp!)
            } label: {
                if app.running {
                    Label("Resume", systemImage: "play.fill")
                } else if let runningApp {
                    Label("Resume \(runningApp.name)", systemImage: "play.fill")
                } else {
                    Label("Start", systemImage: "play.fill")
                }
            }
            if let runningApp, !app.running {
                Button(role: .destructive) {
                    model.quitThenLaunch(app)
                } label: {
                    Label("Quit \(runningApp.name) and Start", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            if app.running {
                Button(role: .destructive) {
                    model.quitRunningApp(on: app.hostId)
                } label: {
                    Label("Quit App", systemImage: "xmark.circle")
                }
            } else {
                Button {
                    model.setHidden(!app.hidden, for: app)
                } label: {
                    if app.hidden {
                        Label("Show in Library", systemImage: "eye")
                    } else {
                        Label("Hide from Library", systemImage: "eye.slash")
                    }
                }
            }
        } preview: {
            BoxArtView(app: app)
                .frame(width: 240, height: 320)
                .environmentObject(model)
        }
    }

    private func badge(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.caption2.weight(.bold))
            .padding(6)
            .background(.ultraThinMaterial, in: Circle())
    }
}

/// Search for the library, sized and placed with the content rather than the navigation bar
struct LibrarySearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField("Search", text: $text)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Color.white.opacity(0.08), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color.white.opacity(focused ? 0.22 : 0.06))
        }
        .contentShape(Capsule())
        .onTapGesture {
            focused = true
        }
        .animation(.easeInOut(duration: 0.15), value: focused)
    }
}

struct LoadingTiles: View {
    let tileWidth: CGFloat
    @State private var shimmer = false

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth, maximum: tileWidth * 1.35), spacing: 14)],
                  alignment: .leading, spacing: 18) {
            ForEach(0..<6, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(shimmer ? 0.10 : 0.05))
                        .aspectRatio(3 / 4, contentMode: .fit)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.white.opacity(shimmer ? 0.10 : 0.05))
                        .frame(width: tileWidth * 0.7, height: 10)
                }
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever()) {
                shimmer = true
            }
        }
    }
}

struct EmptyLibrary: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("No Apps")
                .font(.headline)
            Text("Add apps in Sunshine or Apollo's web UI on your PC, then pull down to refresh.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

struct OfflineBanner: View {
    let host: HostItem
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(host.name) is offline")
                    .font(.subheadline.weight(.bold))
                Text("Apps can't start until it's back.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if host.canWake {
                Button("Wake") {
                    model.wake(host.id)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(Theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Theme.warning.opacity(0.3))
        }
    }
}
