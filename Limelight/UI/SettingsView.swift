//
//  SettingsView.swift
//  Moonlight
//
//  Stream settings, saved the same way the old settings panel saved them.
//

import SwiftUI

enum ResolutionChoice: Hashable {
    case matchDisplay
    case safeArea
    case preset(width: Int, height: Int)
    case custom

    static let presets: [ResolutionPreset] = [
        ResolutionPreset(name: "720p", width: 1280, height: 720),
        ResolutionPreset(name: "1080p", width: 1920, height: 1080),
        ResolutionPreset(name: "1440p", width: 2560, height: 1440),
        ResolutionPreset(name: "4K", width: 3840, height: 2160, needsHEVC: true),
    ]
}

struct ResolutionPreset: Hashable {
    let name: String
    let width: Int
    let height: Int
    var needsHEVC = false
}

@MainActor
final class SettingsStore: ObservableObject {
    static let bitrateSteps: [Int] = [
        500, 1000, 1500, 2000, 2500, 3000, 4000, 5000, 6000, 7000, 8000, 9000, 10000,
        12000, 15000, 18000, 20000, 30000, 40000, 50000, 60000, 70000, 80000, 100000, 120000, 150000,
    ]

    @Published var resolution: ResolutionChoice = .preset(width: 1280, height: 720) { didSet { resolutionChanged() } }
    /// Percentage of the screen's pixels for Match Display and Match Safe Area
    @Published var renderScale = 100 {
        didSet {
            guard !loading, renderScale != oldValue else { return }
            MLBridge.setScreenMatchScale(renderScale)
            resetBitrate()
        }
    }
    static let renderScales = [50, 75, 100]
    @Published var customWidth = 1920
    @Published var customHeight = 1080
    @Published var framerate = 60 { didSet { if framerate != oldValue { resetBitrate() } } }
    @Published var bitrate = 10000 { didSet { save() } }
    @Published var codec = 0 { didSet { save() } }
    @Published var enableHdr = false { didSet { save() } }
    @Published var framePacing = false { didSet { save() } }
    @Published var absoluteTouch = false { didSet { save() } }
    @Published var onscreenControls = 1 { didSet { save() } }
    @Published var multiController = true { didSet { save() } }
    @Published var swapABXY = false { didSet { save() } }
    @Published var btMouse = false { didSet { save() } }
    @Published var playAudioOnPC = false { didSet { save() } }
    @Published var audioChannels = 2 { didSet { save() } }
    @Published var optimizeGames = true { didSet { save() } }
    @Published var statsOverlay = false { didSet { save() } }

    let supportsHEVC = MLBridge.supportsHEVC()
    let supportsAV1 = MLBridge.supportsAV1()
    let supportsHDR = MLBridge.supportsHDR()
    let supports120 = MLBridge.maximumFramesPerSecond() > 62

    private var loading = true
    private let settings: TemporarySettings
    weak var window: UIWindow?

    init(window: UIWindow?) {
        self.window = window
        settings = MLBridge.loadSettings()

        let width = settings.width?.intValue ?? 1280
        let height = settings.height?.intValue ?? 720
        customWidth = width
        customHeight = height
        renderScale = MLBridge.screenMatchScale()
        switch MLBridge.screenMatchMode() {
        case 1:
            resolution = .safeArea
        case 2:
            resolution = .matchDisplay
        default:
            if ResolutionChoice.presets.contains(where: { $0.width == width && $0.height == height }) {
                resolution = .preset(width: width, height: height)
            } else {
                resolution = .custom
            }
        }
        framerate = settings.framerate?.intValue ?? 60
        if framerate > 60 && !supports120 {
            framerate = 60
        }
        bitrate = settings.bitrate?.intValue ?? 10000
        codec = MLBridge.preferredCodec(for: settings)
        enableHdr = settings.enableHdr
        framePacing = settings.useFramePacing
        absoluteTouch = settings.absoluteTouchMode
        onscreenControls = settings.onscreenControls?.intValue ?? 1
        multiController = settings.multiController
        swapABXY = settings.swapABXYButtons
        btMouse = settings.btMouseSupport
        playAudioOnPC = settings.playAudioOnPC
        audioChannels = settings.audioConfig?.intValue ?? 2
        optimizeGames = settings.optimizeGames
        statsOverlay = settings.statsOverlay
        loading = false
    }

    /// The size the stream will have with the current choice, in pixels
    var streamSize: (width: Int, height: Int) {
        switch resolution {
        case .matchDisplay:
            let size = MLBridge.screenStreamSize(for: window, excludeSafeArea: false)
            return (Int(size.width), Int(size.height))
        case .safeArea:
            let size = MLBridge.screenStreamSize(for: window, excludeSafeArea: true)
            return (Int(size.width), Int(size.height))
        case .preset(let width, let height):
            return (width, height)
        case .custom:
            return (customWidth, customHeight)
        }
    }

    var maxCustomDimension: Int { supportsHEVC ? 8192 : 4096 }

    var matchesScreen: Bool {
        resolution == .matchDisplay || resolution == .safeArea
    }

    /// Devices still on the old 1280x720 default switch once to the screen's own
    /// shape, which Apollo's virtual display streams without black bars. Half the
    /// pixels keeps it light enough for a VPN; Settings can raise it.
    static func adoptScreenMatchDefault(window: UIWindow?) {
        let key = "MLScreenMatchDefaultAdopted"
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)

        let settings = MLBridge.loadSettings()
        guard MLBridge.screenMatchMode() == 0,
              settings.width?.intValue == 1280, settings.height?.intValue == 720 else { return }

        MLBridge.setScreenMatchScale(50)
        let store = SettingsStore(window: window)
        // Resets the bitrate for the new size and saves
        store.resolution = .matchDisplay
        MLBridge.log("Switched the default resolution to Match Display at 50%", level: .info)
    }

    func commitCustomSize() {
        let limit = maxCustomDimension
        customWidth = min(max(customWidth, 256), limit) & ~1
        customHeight = min(max(customHeight, 256), limit) & ~1
        resetBitrate()
    }

    private func resolutionChanged() {
        guard !loading else { return }
        resetBitrate()
    }

    /// Recommended bitrate for the resolution and frame rate, the same formula as Moonlight Qt
    static func defaultBitrate(width: Int, height: Int, fps: Int) -> Int {
        let frameRateFactor = (fps <= 60 ? Float(fps) : (sqrtf(Float(fps) / 60) * 60)) / 30
        let table: [(pixels: Int, factor: Float)] = [
            (640 * 360, 1), (854 * 480, 2), (1280 * 720, 5),
            (1920 * 1080, 10), (2560 * 1440, 20), (3840 * 2160, 40),
        ]
        let pixels = width * height
        var resolutionFactor = table.last!.factor
        for (index, entry) in table.enumerated() {
            if pixels == entry.pixels {
                resolutionFactor = entry.factor
                break
            }
            if pixels < entry.pixels {
                if index == 0 {
                    resolutionFactor = entry.factor
                } else {
                    let previous = table[index - 1]
                    resolutionFactor = Float(pixels - previous.pixels) / Float(entry.pixels - previous.pixels)
                        * (entry.factor - previous.factor) + previous.factor
                }
                break
            }
        }
        let value = Int((resolutionFactor * frameRateFactor).rounded()) * 1000
        return min(value, 100000)
    }

    func resetBitrate() {
        guard !loading else { return }
        let size = streamSize
        bitrate = Self.defaultBitrate(width: size.width, height: size.height, fps: framerate)
    }

    var bitrateIndex: Double {
        get {
            Double(Self.bitrateSteps.firstIndex(where: { bitrate <= $0 }) ?? Self.bitrateSteps.count - 1)
        }
        set {
            let index = min(max(Int(newValue.rounded()), 0), Self.bitrateSteps.count - 1)
            bitrate = Self.bitrateSteps[index]
        }
    }

    var bitrateText: String {
        let mbps = Double(bitrate) / 1000
        return mbps == mbps.rounded() ? "\(Int(mbps)) Mbps" : String(format: "%.1f Mbps", mbps)
    }

    func save() {
        guard !loading else { return }
        let size = streamSize
        settings.width = NSNumber(value: size.width)
        settings.height = NSNumber(value: size.height)
        settings.framerate = NSNumber(value: framerate)
        settings.bitrate = NSNumber(value: bitrate)
        settings.audioConfig = NSNumber(value: audioChannels)
        settings.onscreenControls = NSNumber(value: onscreenControls)
        settings.optimizeGames = optimizeGames
        settings.multiController = multiController
        settings.swapABXYButtons = swapABXY
        settings.playAudioOnPC = playAudioOnPC
        settings.useFramePacing = framePacing
        settings.enableHdr = enableHdr && supportsHDR
        settings.btMouseSupport = btMouse
        settings.absoluteTouchMode = absoluteTouch
        settings.statsOverlay = statsOverlay

        let match: Int
        switch resolution {
        case .safeArea: match = 1
        case .matchDisplay: match = 2
        default: match = 0
        }
        MLBridge.setScreenMatchMode(match)
        MLBridge.save(settings, preferredCodec: codec)
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var store: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var customFocused: Bool

    init(window: UIWindow?) {
        _store = StateObject(wrappedValue: SettingsStore(window: window))
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    videoSection.id("video")
                    controlsSection.id("controls")
                    audioSection.id("audio")
                    advancedSection.id("advanced")
                    tipsSection.id("tips")
                    aboutSection.id("about")
                }
                .scrollContentBackground(.hidden)
                // Rows stretched across a landscape screen are hard to scan
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
#if DEBUG
                .onAppear {
                    // Testing hook for simulator screenshots: -MLDemoScroll controls|audio|...
                    if let target = UserDefaults.standard.string(forKey: "MLDemoScroll") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            proxy.scrollTo(target, anchor: .top)
                        }
                    }
                }
#endif
            }
            .background(AppBackground())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear {
                if store.resolution == .custom {
                    store.commitCustomSize()
                }
                store.save()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if customFocused {
                            store.commitCustomSize()
                        }
                        store.save()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    // MARK: Video

    private var videoSection: some View {
        Section {
            Picker(selection: $store.resolution) {
                Text("Match Display").tag(ResolutionChoice.matchDisplay)
                Text("Match Safe Area").tag(ResolutionChoice.safeArea)
                ForEach(ResolutionChoice.presets.filter { !$0.needsHEVC || store.supportsHEVC }, id: \.self) { preset in
                    Text(preset.name)
                        .tag(ResolutionChoice.preset(width: preset.width, height: preset.height))
                }
                Text("Custom").tag(ResolutionChoice.custom)
            } label: {
                SettingLabel("Resolution", symbol: "rectangle.dashed", color: .blue,
                             detail: "\(store.streamSize.width) × \(store.streamSize.height)")
            }

            if store.matchesScreen {
                Picker(selection: $store.renderScale) {
                    ForEach(SettingsStore.renderScales, id: \.self) { scale in
                        Text("\(scale)%").tag(scale)
                    }
                } label: {
                    SettingLabel("Scale", symbol: "arrow.up.left.and.arrow.down.right", color: .indigo)
                }
            }

            if store.resolution == .custom {
                HStack {
                    Text("Size")
                    Spacer()
                    TextField("Width", value: $store.customWidth, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 70)
                        .focused($customFocused)
                    Text("×").foregroundStyle(.secondary)
                    TextField("Height", value: $store.customHeight, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 70)
                        .focused($customFocused)
                }
                .onChange(of: customFocused) { _, focused in
                    if !focused {
                        store.commitCustomSize()
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                SettingLabel("Frame Rate", symbol: "speedometer", color: .orange)
                Picker("Frame Rate", selection: $store.framerate) {
                    Text("30 FPS").tag(30)
                    Text("60 FPS").tag(60)
                    if store.supports120 {
                        Text("120 FPS").tag(120)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SettingLabel("Bitrate", symbol: "gauge.with.dots.needle.50percent", color: .green)
                    Spacer()
                    Text(store.bitrateText)
                        .font(.body.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .contentTransition(.numericText())
                        .animation(.snappy, value: store.bitrate)
                }
                Slider(value: Binding(get: { store.bitrateIndex }, set: { store.bitrateIndex = $0 }),
                       in: 0...Double(SettingsStore.bitrateSteps.count - 1), step: 1)
            }
            .padding(.vertical, 4)

            Picker(selection: $store.codec) {
                Text("Automatic").tag(0)
                Text("H.264").tag(1)
                if store.supportsHEVC {
                    Text("HEVC").tag(2)
                }
                if store.supportsAV1 {
                    Text("AV1").tag(3)
                }
            } label: {
                SettingLabel("Video Codec", symbol: "film", color: .purple)
            }

            Toggle(isOn: $store.enableHdr) {
                SettingLabel("HDR", symbol: "sun.max.fill", color: .yellow,
                             detail: store.supportsHDR ? nil : "Not supported on this device")
            }
            .disabled(!store.supportsHDR)

            Picker(selection: $store.framePacing) {
                Text("Lowest Latency").tag(false)
                Text("Smoothest Video").tag(true)
            } label: {
                SettingLabel("Frame Pacing", symbol: "metronome", color: .teal)
            }
        } header: {
            Text("Video")
        } footer: {
            Text(videoFooter)
        }
    }

    private var videoFooter: String {
        switch store.resolution {
        case .matchDisplay:
            return "Streams in the shape of the screen you start on, so Apollo fills it with no black bars. A lower scale sends fewer pixels and plays smoother over a VPN."
        case .safeArea:
            return "Like Match Display, minus the camera cutout. A lower scale sends fewer pixels and plays smoother over a VPN."
        default:
            return "Changing the resolution or frame rate resets the bitrate to a recommended value."
        }
    }

    // MARK: Controls

    private var controlsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                SettingLabel("Touch Mode", symbol: "hand.tap", color: .pink)
                Picker("Touch Mode", selection: $store.absoluteTouch) {
                    Text("Trackpad").tag(false)
                    Text("Touchscreen").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(store.absoluteTouch
                     ? "Taps go exactly where you touch. Pinch to zoom, drag with two fingers to pan."
                     : "Drag to move the pointer and tap to click, like a laptop trackpad.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)

            Picker(selection: $store.onscreenControls) {
                Text("Off").tag(0)
                Text("Automatic").tag(1)
                Text("Simple").tag(2)
                Text("Full").tag(3)
            } label: {
                SettingLabel("On-Screen Controls", symbol: "gamecontroller", color: .indigo,
                             detail: store.absoluteTouch ? "Only in Trackpad mode" : nil)
            }
            .disabled(store.absoluteTouch)

            Toggle(isOn: $store.multiController) {
                SettingLabel("Multiple Controllers", symbol: "person.2", color: .blue,
                             detail: "Each connected controller is a separate player")
            }

            Toggle(isOn: $store.swapABXY) {
                SettingLabel("Swap A/B and X/Y", symbol: "arrow.left.arrow.right", color: .gray,
                             detail: "For Nintendo-style controllers")
            }

            Toggle(isOn: $store.btMouse) {
                SettingLabel("Citrix X1 Mouse", symbol: "computermouse", color: .gray)
            }
        } header: {
            Text("Controls")
        }
    }

    // MARK: Audio

    private var audioSection: some View {
        Section("Audio") {
            Picker(selection: $store.audioChannels) {
                Text("Stereo").tag(2)
                Text("5.1 Surround").tag(6)
                Text("7.1 Surround").tag(8)
            } label: {
                SettingLabel("Channels", symbol: "hifispeaker.2", color: .red)
            }

            Toggle(isOn: $store.playAudioOnPC) {
                SettingLabel("Play Audio on PC", symbol: "speaker.wave.2", color: .orange,
                             detail: "Also play sound through the PC's speakers")
            }
        }
    }

    // MARK: Advanced

    private var advancedSection: some View {
        Section {
            Toggle(isOn: $store.statsOverlay) {
                SettingLabel("Performance Overlay", symbol: "chart.xyaxis.line", color: .green,
                             detail: "Frame rate, latency and decoder stats")
            }
            Toggle(isOn: $store.optimizeGames) {
                SettingLabel("Optimize Game Settings", symbol: "wand.and.stars", color: .purple,
                             detail: "Lets GeForce Experience tune games for streaming")
            }
        } header: {
            Text("Advanced")
        }
    }

    // MARK: Tips

    private var tipsSection: some View {
        Section("While Streaming") {
            TipRow(symbol: "hand.tap", text: "Tap with three fingers to show or hide the keyboard.")
            TipRow(symbol: "arrow.right.to.line", text: "Swipe in from the left edge of the screen to disconnect.")
            TipRow(symbol: "gamecontroller", text: "On a controller, hold Start, Select, L1 and R1 together to disconnect.")
            TipRow(symbol: "hand.draw", text: "Touchscreen mode: drag with two fingers to pan and pinch to zoom.")
        }
    }

    // MARK: About

    private var aboutSection: some View {
        Section {
            HStack {
                Text("Version")
                Spacer()
                Text(versionText)
                    .foregroundStyle(.secondary)
            }
            Link(destination: URL(string: "https://github.com/moonlight-stream/moonlight-docs/wiki/Troubleshooting")!) {
                Label("Troubleshooting Guide", systemImage: "questionmark.circle")
            }
            Link(destination: URL(string: "https://github.com/moonlight-stream/moonlight-docs/wiki/Setup-Guide")!) {
                Label("Setting Up a PC", systemImage: "book")
            }
        } header: {
            Text("About")
        } footer: {
            Text("Moonlight Duo is a build of Moonlight for iOS with iPhone Duo support.")
        }
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}

/// A settings row label with a colored symbol tile and optional detail line
struct SettingLabel: View {
    let title: String
    let symbol: String
    let color: Color
    var detail: String?

    init(_ title: String, symbol: String, color: Color, detail: String? = nil) {
        self.title = title
        self.symbol = symbol
        self.color = color
        self.detail = detail
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct TipRow: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 28)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }
}
