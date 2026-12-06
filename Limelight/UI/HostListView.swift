//
//  HostListView.swift
//  Moonlight
//
//  The list of PCs: a card grid on phones, a sidebar on wide screens.
//

import SwiftUI

struct HostListView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        ScrollView {
            if model.hosts.isEmpty {
                EmptyHostsView()
                    .padding(.top, 40)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300, maximum: 520), spacing: 16, alignment: .top)], spacing: 16) {
                    ForEach(model.hosts) { host in
                        HostCard(host: host)
                    }
                    AddComputerCard()
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                SearchingFooter()
                    .padding(.top, 20)
                    .padding(.bottom, 32)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(AppBackground())
        .navigationTitle("Computers")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    model.isAddHostPresented = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add Computer")

                Button {
                    model.isSettingsPresented = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
            }
        }
    }
}

struct HostCard: View {
    let host: HostItem
    @EnvironmentObject private var model: AppModel

    private var isConnecting: Bool {
        model.connectingHostIds.contains(host.id)
    }

    var body: some View {
        Button {
            model.open(host.id)
        } label: {
            VStack(alignment: .leading, spacing: 16) {
                header
                if host.status == .online && !host.isPaired && host.pairState == .unpaired {
                    pairPrompt
                } else if !host.previewApps.isEmpty && host.isPaired {
                    preview
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(highlighted: host.runningAppName != nil && host.status == .online)
            .opacity(host.status == .offline ? 0.75 : 1)
            .contentShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .contextMenu {
            HostMenuItems(host: host)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            HostIcon(host: host, size: 52)

            VStack(alignment: .leading, spacing: 5) {
                Text(host.name)
                    .font(.title3.weight(.bold))
                    .lineLimit(1)
                    .foregroundStyle(.primary)

                HStack(spacing: 7) {
                    if isConnecting {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Connecting…")
                    } else {
                        StatusDot(status: host.status)
                        Text(host.statusText)
                            .lineLimit(1)
                    }
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(host.runningAppName != nil && host.status == .online ? Theme.online : .secondary)
            }

            Spacer(minLength: 8)

            Image(systemName: host.status == .offline ? "power" : "chevron.right")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.tertiary)
        }
    }

    private var pairPrompt: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.open.fill")
                .foregroundStyle(Theme.accent)
            Text("Tap to pair this device with the PC")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(12)
        .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var preview: some View {
        HStack(spacing: 8) {
            ForEach(host.previewApps) { app in
                BoxArtView(app: app, showsTitleOnPlaceholder: false)
                    .frame(width: 54, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(app.running ? Theme.online : Color.white.opacity(0.08),
                                          lineWidth: app.running ? 2 : 1)
                    }
            }
            let extra = host.appCount - host.previewApps.filter { !$0.hidden }.count
            if extra > 0 {
                Text("+\(extra)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 54, height: 72)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            Spacer(minLength: 0)
        }
    }
}

/// A rounded tile with the PC symbol and a status badge
struct HostIcon: View {
    let host: HostItem
    var size: CGFloat = 52

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(host.status == .online ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.white.opacity(0.08)))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: host.isGameStream ? "cpu" : "desktopcomputer")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(host.status == .online ? .white : .secondary)
            }
            .overlay(alignment: .bottomTrailing) {
                if host.status == .online {
                    Image(systemName: host.isPaired ? "checkmark.circle.fill" : "lock.circle.fill")
                        .font(.system(size: size * 0.32, weight: .bold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, host.isPaired ? Theme.online : Theme.warning)
                        .background(Circle().fill(Theme.base).padding(1))
                        .offset(x: size * 0.1, y: size * 0.1)
                }
            }
            .shadow(color: host.status == .online ? Theme.accentDeep.opacity(0.45) : .clear, radius: 10, y: 4)
    }
}

/// Actions for a PC, shared by its context menu and the offline options
struct HostMenuItems: View {
    let host: HostItem
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if host.status != .offline {
            Button {
                model.open(host.id)
            } label: {
                Label(host.isPaired ? "Show Apps" : "Pair", systemImage: host.isPaired ? "square.grid.2x2" : "lock.open")
            }
        }
        if host.canWake {
            Button {
                model.wake(host.id)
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
        if host.address != nil {
            Button {
                model.copyAddress(host.id)
            } label: {
                Label("Copy Address", systemImage: "doc.on.doc")
            }
        }
        Divider()
        Button(role: .destructive) {
            model.removeHostId = host.id
        } label: {
            Label("Remove Computer", systemImage: "trash")
        }
    }
}

struct AddComputerCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Button {
            model.isAddHostPresented = true
        } label: {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .frame(width: 52, height: 52)
                    .overlay {
                        Image(systemName: "plus")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                    }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Add Computer")
                        .font(.headline)
                    Text("Enter an IP address or hostname")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.1), style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(.primary)
    }
}

struct SearchingFooter: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text("Looking for more computers on this network")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
    }
}

struct EmptyHostsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var sweep = false

    var body: some View {
        VStack(spacing: 22) {
            ZStack {
                ForEach(0..<3) { ring in
                    Circle()
                        .strokeBorder(Theme.accent.opacity(0.35), lineWidth: 1.5)
                        .frame(width: 120, height: 120)
                        .scaleEffect(sweep ? 2.0 : 0.6)
                        .opacity(sweep ? 0 : 0.9)
                        .animation(.easeOut(duration: 2.4).repeatForever(autoreverses: false).delay(Double(ring) * 0.8),
                                   value: sweep)
                }
                Circle()
                    .fill(Theme.accentGradient)
                    .frame(width: 96, height: 96)
                    .shadow(color: Theme.accentDeep.opacity(0.6), radius: 24, y: 8)
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(height: 200)
            .onAppear { sweep = true }

            VStack(spacing: 10) {
                Text("Looking for Computers")
                    .font(.title2.weight(.bold))
                Text("Moonlight finds PCs running Sunshine or Apollo on your network. If yours doesn't show up, add it by its IP address.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            Button {
                model.isAddHostPresented = true
            } label: {
                Label("Add Computer", systemImage: "plus")
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)

            Link(destination: URL(string: "https://github.com/moonlight-stream/moonlight-docs/wiki/Setup-Guide")!) {
                Text("How to set up a PC for streaming")
                    .font(.subheadline.weight(.medium))
            }
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
    }
}

/// The PC list as a sidebar, for wide layouts
struct HostSidebar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            Section {
                ForEach(model.hosts) { host in
                    Button {
                        model.open(host.id)
                    } label: {
                        HStack(spacing: 12) {
                            HostIcon(host: host, size: 38)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(host.name)
                                    .font(.headline)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    if model.connectingHostIds.contains(host.id) {
                                        ProgressView().controlSize(.mini)
                                        Text("Connecting…")
                                    } else {
                                        StatusDot(status: host.status)
                                        Text(host.statusText).lineLimit(1)
                                    }
                                }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(model.openHostId == host.id ? Theme.accent.opacity(0.22) : Color.clear)
                            .padding(.horizontal, 8)
                    )
                    .contextMenu {
                        HostMenuItems(host: host)
                    }
                }
            } footer: {
                if model.hosts.isEmpty {
                    Text("Looking for computers on this network…")
                }
            }

            Section {
                Button {
                    model.isAddHostPresented = true
                } label: {
                    Label("Add Computer", systemImage: "plus.circle")
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .navigationTitle("Computers")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.isSettingsPresented = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
            }
        }
    }
}
