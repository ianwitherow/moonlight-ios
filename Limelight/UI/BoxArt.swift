//
//  BoxArt.swift
//  Moonlight
//

import SwiftUI
import UIKit

/// Decoded box art, kept in memory and loaded off the main thread
final class BoxArtCache: @unchecked Sendable {
    static let shared = BoxArtCache()

    private let cache = NSCache<NSString, UIImage>()

    init() {
        cache.countLimit = 300
    }

    func cached(_ path: String) -> UIImage? {
        cache.object(forKey: path as NSString)
    }

    func forget(_ path: String) {
        cache.removeObject(forKey: path as NSString)
    }

    func load(_ path: String) async -> UIImage? {
        if let image = cached(path) {
            return image
        }
        let image = await Task.detached(priority: .utility) { () -> UIImage? in
            guard let image = UIImage(contentsOfFile: path) else { return nil }
            // GeForce Experience's generic box art: our own placeholder looks better
            let size = image.size
            if (size.width == 130 && size.height == 180) || (size.width == 628 && size.height == 888) {
                return nil
            }
            return image.preparingForDisplay() ?? image
        }.value
        if let image {
            cache.setObject(image, forKey: path as NSString)
        }
        return image
    }
}

/// An app's box art, or a generated cover when there isn't any
struct BoxArtView: View {
    let app: AppItem
    var showsTitleOnPlaceholder = true

    @EnvironmentObject private var model: AppModel
    @State private var loaded: UIImage?

    var body: some View {
        let image = loaded ?? app.artPath.flatMap { BoxArtCache.shared.cached($0) }
        ZStack {
            if let image {
                // Fill the space we're given without growing past it: a bare
                // scaledToFill image takes its overflow as its own size, which
                // spread the blurred art behind the Now Playing card as a haze
                Color.clear
                    .overlay {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipped()
            } else {
                PlaceholderArt(name: app.name, showsTitle: showsTitleOnPlaceholder)
            }
        }
        .task(id: "\(app.artPath ?? "-")#\(model.boxArtVersion)") {
            guard let path = app.artPath else {
                loaded = nil
                return
            }
            loaded = await BoxArtCache.shared.load(path)
        }
    }
}

/// A cover drawn from the app's name: a stable color, a fitting symbol and the title
struct PlaceholderArt: View {
    let name: String
    var showsTitle = true

    private static let palettes: [(Color, Color)] = [
        (Color(red: 0.36, green: 0.33, blue: 0.95), Color(red: 0.16, green: 0.12, blue: 0.45)),
        (Color(red: 0.12, green: 0.62, blue: 0.85), Color(red: 0.05, green: 0.20, blue: 0.42)),
        (Color(red: 0.86, green: 0.30, blue: 0.52), Color(red: 0.36, green: 0.08, blue: 0.30)),
        (Color(red: 0.20, green: 0.72, blue: 0.55), Color(red: 0.05, green: 0.28, blue: 0.27)),
        (Color(red: 0.95, green: 0.55, blue: 0.25), Color(red: 0.45, green: 0.14, blue: 0.10)),
        (Color(red: 0.58, green: 0.36, blue: 0.92), Color(red: 0.22, green: 0.10, blue: 0.40)),
    ]

    private var palette: (Color, Color) {
        // A stable hash, so an app keeps its color between launches
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFFFF }
        return Self.palettes[sum % Self.palettes.count]
    }

    private var symbol: String {
        let lower = name.lowercased()
        if lower.contains("virtual display") { return "display" }
        if lower.contains("desktop") { return "desktopcomputer" }
        if lower.contains("steam") { return "gamecontroller.fill" }
        if lower.contains("playnite") || lower.contains("launcher") { return "square.grid.2x2.fill" }
        if lower.contains("music") || lower.contains("spotify") { return "music.note" }
        if lower.contains("video") || lower.contains("plex") || lower.contains("netflix") || lower.contains("youtube") {
            return "play.rectangle.fill"
        }
        if lower.contains("browser") || lower.contains("chrome") || lower.contains("edge") || lower.contains("firefox") {
            return "globe"
        }
        return "gamecontroller.fill"
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack {
                LinearGradient(colors: [palette.0, palette.1], startPoint: .topLeading, endPoint: .bottomTrailing)

                // Soft light and a large faint symbol for depth
                Circle()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: width * 1.1)
                    .blur(radius: width * 0.18)
                    .offset(x: -width * 0.35, y: -width * 0.55)
                Image(systemName: symbol)
                    .font(.system(size: width * 0.85, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.07))
                    .rotationEffect(.degrees(-12))
                    .offset(x: width * 0.28, y: width * 0.38)

                VStack(spacing: width * 0.07) {
                    Image(systemName: symbol)
                        .font(.system(size: width * 0.24, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
                    if showsTitle {
                        Text(name)
                            .font(.system(size: max(11, width * 0.105), weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .minimumScaleFactor(0.7)
                            .padding(.horizontal, width * 0.09)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}
