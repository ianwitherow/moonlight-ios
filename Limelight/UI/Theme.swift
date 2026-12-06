//
//  Theme.swift
//  Moonlight
//
//  Colors, card styling, haptics and small shared views for the SwiftUI interface.
//

import SwiftUI
import UIKit

enum Theme {
    static let accent = Color(red: 0.50, green: 0.56, blue: 1.0)
    static let accentDeep = Color(red: 0.36, green: 0.33, blue: 0.95)
    static let glow = Color(red: 0.35, green: 0.82, blue: 0.95)
    static let online = Color(red: 0.32, green: 0.86, blue: 0.52)
    static let offline = Color(white: 0.5)
    static let warning = Color(red: 1.0, green: 0.72, blue: 0.28)
    static let danger = Color(red: 1.0, green: 0.36, blue: 0.40)

    static let base = Color(red: 0.035, green: 0.04, blue: 0.065)
    static let cardFill = Color.white.opacity(0.055)
    static let cardStroke = Color.white.opacity(0.09)
    static let cornerRadius: CGFloat = 22

    static var accentGradient: LinearGradient {
        LinearGradient(colors: [accent, accentDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// The app's backdrop: near black with soft colored light at the corners
struct AppBackground: View {
    var body: some View {
        ZStack {
            Theme.base
            RadialGradient(colors: [Theme.accentDeep.opacity(0.30), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 560)
            RadialGradient(colors: [Theme.glow.opacity(0.10), .clear],
                           center: .bottomTrailing, startRadius: 0, endRadius: 640)
        }
        .ignoresSafeArea()
    }
}

struct CardModifier: ViewModifier {
    var cornerRadius: CGFloat = Theme.cornerRadius
    var highlighted = false

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Theme.cardFill)
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(highlighted ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.cardStroke),
                                  lineWidth: highlighted ? 1.5 : 1)
            }
    }
}

extension View {
    func card(cornerRadius: CGFloat = Theme.cornerRadius, highlighted: Bool = false) -> some View {
        modifier(CardModifier(cornerRadius: cornerRadius, highlighted: highlighted))
    }
}

/// Shrinks a little while pressed, for tappable cards and tiles
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.965

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

enum Haptics {
    static func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }

    static func error() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

/// A small colored dot that gently pulses while a PC is being checked
struct StatusDot: View {
    let status: HostStatus
    @State private var pulse = false

    var color: Color {
        switch status {
        case .online: return Theme.online
        case .offline: return Theme.offline
        case .checking: return Theme.warning
        }
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .background {
                Circle()
                    .fill(color.opacity(0.45))
                    .frame(width: 8, height: 8)
                    .scaleEffect(pulse ? 2.4 : 1)
                    .opacity(pulse ? 0 : 1)
            }
            .shadow(color: color.opacity(status == .online ? 0.8 : 0), radius: 4)
            .onAppear { updatePulse() }
            .onChange(of: status) { _, _ in updatePulse() }
    }

    private func updatePulse() {
        pulse = false
        guard status != .offline else { return }
        withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) {
            pulse = true
        }
    }
}

/// Section header used above grids
struct SectionHeader: View {
    let title: String
    var detail: String? = nil
    /// Shows a small spinner at the trailing edge while the section refreshes
    var loading = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.title3.weight(.bold))
            if let detail {
                Text(detail)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if loading {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Updating")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: loading)
    }
}

/// Short message shown at the bottom of the screen for a moment
struct Toast: Identifiable, Equatable {
    let id = UUID()
    let icon: String
    let message: String
}

struct ToastView: View {
    let toast: Toast

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: toast.icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.accent)
            Text(toast.message)
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.1)))
        .shadow(color: .black.opacity(0.4), radius: 20, y: 8)
        .padding(.horizontal, 24)
    }
}

/// Dims the screen with a spinner and a message during slow operations
struct BusyOverlay: View {
    let message: String

    var body: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 16) {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                Text(message)
                    .font(.headline)
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 28)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .transition(.opacity)
    }
}
