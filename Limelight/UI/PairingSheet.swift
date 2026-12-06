//
//  PairingSheet.swift
//  Moonlight
//

import SwiftUI

struct PairingSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                if let session = model.pairing {
                    content(session)
                        .padding(.horizontal, 24)
                        .padding(.top, 8)
                        .padding(.bottom, 32)
                        .frame(maxWidth: 520)
                        .frame(maxWidth: .infinity)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(AppBackground())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ session: PairingSession) -> some View {
        VStack(spacing: 26) {
            icon(for: session.phase)
                .padding(.top, 12)

            VStack(spacing: 8) {
                Text(title(for: session))
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                Text(subtitle(for: session))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            switch session.phase {
            case .starting:
                ProgressView()
                    .controlSize(.large)
                    .padding(.vertical, 20)

            case .waiting(let pin):
                PinDigits(pin: pin)

                HStack(spacing: 12) {
                    Button {
                        UIPasteboard.general.string = pin
                        Haptics.tap()
                        withAnimation { copied = true }
                    } label: {
                        Label(copied ? "Copied" : "Copy PIN", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    if let url = session.webUIURL {
                        Link(destination: url) {
                            Label("Open Web UI", systemImage: "safari")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .controlSize(.large)
                .buttonBorderShape(.capsule)

                HStack(spacing: 10) {
                    ProgressView()
                    Text("Waiting for the PIN to be entered…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                instructions(session)

            case .success:
                EmptyView()

            case .failed(let message):
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(14)
                    .frame(maxWidth: .infinity)
                    .background(Theme.danger.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                Button {
                    model.retryPairing()
                } label: {
                    Label("Try Again", systemImage: "arrow.clockwise")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: session.phase)
    }

    private func icon(for phase: PairingSession.Phase) -> some View {
        let symbol: String
        let colors: [Color]
        switch phase {
        case .success:
            symbol = "checkmark"
            colors = [Theme.online, Color(red: 0.1, green: 0.55, blue: 0.35)]
        case .failed:
            symbol = "xmark"
            colors = [Theme.danger, Color(red: 0.55, green: 0.12, blue: 0.2)]
        default:
            symbol = "lock.shield.fill"
            colors = [Theme.accent, Theme.accentDeep]
        }
        return ZStack {
            Circle()
                .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 84, height: 84)
                .shadow(color: colors[1].opacity(0.6), radius: 20, y: 8)
            Image(systemName: symbol)
                .font(.system(size: 36, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
        }
    }

    private func title(for session: PairingSession) -> String {
        switch session.phase {
        case .success: return "Paired"
        case .failed: return "Pairing Didn't Finish"
        default: return "Pair with \(session.hostName)"
        }
    }

    private func subtitle(for session: PairingSession) -> String {
        switch session.phase {
        case .starting:
            return "Asking the PC for a pairing PIN…"
        case .waiting:
            return session.isGameStream
                ? "Enter this PIN in the dialog GeForce Experience shows on the PC."
                : "Enter this PIN on the PC's PIN page in Sunshine or Apollo."
        case .success:
            return "\(session.hostName) is ready to stream."
        case .failed:
            return "The PC didn't accept the pairing."
        }
    }

    @ViewBuilder
    private func instructions(_ session: PairingSession) -> some View {
        if !session.isGameStream {
            VStack(alignment: .leading, spacing: 12) {
                step(1, "On the PC, open the web UI at `localhost:47990`, or tap **Open Web UI** to use this device.")
                step(2, "Go to the **PIN** page and enter the PIN above.")
                step(3, "Give this device a name you'll recognize and submit.")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(cornerRadius: 16)
        }
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.caption.weight(.heavy))
                .frame(width: 22, height: 22)
                .background(Theme.accent.opacity(0.25), in: Circle())
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The PIN as large separate digits
struct PinDigits: View {
    let pin: String

    var body: some View {
        HStack(spacing: 12) {
            ForEach(Array(pin.enumerated()), id: \.offset) { _, digit in
                Text(String(digit))
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .frame(width: 62, height: 78)
                    .background {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.white.opacity(0.07))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Theme.accentGradient, lineWidth: 1.5)
                    }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("PIN \(pin.map(String.init).joined(separator: " "))")
        .textSelection(.enabled)
    }
}

struct AddHostSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var error: String?
    @State private var working = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("192.168.1.10 or my-pc.local", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($focused)
                        .onSubmit(add)
                        .disabled(working)
                } header: {
                    Text("IP Address or Hostname")
                } footer: {
                    Text("Use this if your PC doesn't show up on its own. It needs Sunshine or Apollo running, and to be on this network or reachable over a VPN.")
                }

                if let error {
                    Section {
                        Label {
                            Text(error)
                                .font(.callout)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Theme.warning)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle("Add Computer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else {
                        Button("Add", action: add)
                            .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .onAppear {
                focused = true
            }
        }
    }

    private func add() {
        guard !working else { return }
        working = true
        withAnimation { error = nil }
        model.addHost(address: address) { message in
            working = false
            if let message {
                withAnimation { error = message }
            } else {
                dismiss()
            }
        }
    }
}
