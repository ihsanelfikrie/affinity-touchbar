import AppKit
import Foundation

enum ControlKind: String, Codable {
    case button
    case brushSizeSlider
    case fontSizeSlider
    case opacitySlider
    case flowSlider
    case flowPopoverSlider
    case segmentedGroup
    case popoverGroup
    case divider
}

enum ActionType: String, Codable {
    case keystroke
    case menu
    case menuOrKey
    case url
    case shellScript
    case sequence
    case createArtboard
    case createSafeArea
    case affinityScript
}

struct ArtboardSpec: Codable {
    var width: Double
    var height: Double
    var slides: Int
    var gap: Double
    var target: String // "currentDoc" or "newDoc"
    var carouselMode: String? // "seamless" or "grid"

    var resolvedSlides: Int { max(1, min(12, slides)) }
    var resolvedGap: Double { max(0, gap) }
    var resolvedTarget: String { (target == "newDoc") ? "newDoc" : "currentDoc" }
    var resolvedCarouselMode: String { (carouselMode == "grid") ? "grid" : "seamless" }
}

struct SafeAreaSpec: Codable {
    var preset: String // "reels916", "feed34", "square11", "carousel3x", "custom"
    var width: Double
    var height: Double
    var marginTop: Double?
    var marginRight: Double?
    var marginBottom: Double?
    var marginLeft: Double?
    var columns: Int?
    var rows: Int?
    var lockLayer: Bool?

    var resolvedLockLayer: Bool { lockLayer ?? true }
}

struct ArtboardTemplate: Codable {
    var id: String
    var name: String
    var category: String
    var width: Double
    var height: Double
    var slides: Int
    var gap: Double
    var target: String
    var carouselMode: String?
    var sfSymbol: String?
    var tintHex: String?
}

final class AffinityAction: Codable {
    var type: ActionType
    var key: String?
    var modifiers: [String]?
    var menuPaths: [[String]]?
    var fallbackTitles: [String]?
    var url: String?
    var command: String?
    var hudLabel: String?
    var steps: [AffinityAction]?
    var stepDelayMs: Int?
    var artboard: ArtboardSpec?
    var safeArea: SafeAreaSpec?
    var scriptName: String?
    var scriptCode: String?

    init(
        type: ActionType,
        key: String? = nil,
        modifiers: [String]? = nil,
        menuPaths: [[String]]? = nil,
        fallbackTitles: [String]? = nil,
        url: String? = nil,
        command: String? = nil,
        hudLabel: String? = nil,
        steps: [AffinityAction]? = nil,
        stepDelayMs: Int? = nil,
        artboard: ArtboardSpec? = nil,
        safeArea: SafeAreaSpec? = nil,
        scriptName: String? = nil,
        scriptCode: String? = nil
    ) {
        self.type = type
        self.key = key
        self.modifiers = modifiers
        self.menuPaths = menuPaths
        self.fallbackTitles = fallbackTitles
        self.url = url
        self.command = command
        self.hudLabel = hudLabel
        self.steps = steps
        self.stepDelayMs = stepDelayMs
        self.artboard = artboard
        self.safeArea = safeArea
        self.scriptName = scriptName
        self.scriptCode = scriptCode
    }
}

struct TouchBarControl: Codable {
    var id: String
    var kind: ControlKind
    var title: String
    var sfSymbol: String?
    var width: Double?
    var tintHex: String?
    var iconOnly: Bool?
    var action: AffinityAction?
    var subItems: [TouchBarControl]?
}

struct TouchBarMode: Codable {
    var id: String
    var title: String
    var sfSymbol: String
    var accentHex: String
    var items: [TouchBarControl]
}

struct PresetConfig: Codable {
    var version: Int
    var targetBundleIds: [String]
    var showHUD: Bool
    var placement: Int
    var brushStepPoints: Double?
    var showControlStripTray: Bool?
    var enableTextHotkeys: Bool?
    var scrollEnabled: Bool?
    var artboardTemplates: [ArtboardTemplate]?
    var modes: [TouchBarMode]

    static let defaultArtboardTemplates: [ArtboardTemplate] = [
        ArtboardTemplate(
            id: "tpl_ig_feed_34",
            name: "IG Feed 3:4",
            category: "Social",
            width: 1080,
            height: 1440,
            slides: 1,
            gap: 100,
            target: "currentDoc",
            carouselMode: "seamless",
            sfSymbol: "rectangle.portrait",
            tintHex: "#DB2777"
        ),
        ArtboardTemplate(
            id: "tpl_ig_story",
            name: "IG Story / Reels 9:16",
            category: "Social",
            width: 1080,
            height: 1920,
            slides: 1,
            gap: 100,
            target: "currentDoc",
            carouselMode: "seamless",
            sfSymbol: "iphone",
            tintHex: "#7C3AED"
        ),
        ArtboardTemplate(
            id: "tpl_ig_square",
            name: "IG Square 1:1",
            category: "Social",
            width: 1080,
            height: 1080,
            slides: 1,
            gap: 100,
            target: "currentDoc",
            carouselMode: "seamless",
            sfSymbol: "square",
            tintHex: "#2563EB"
        ),
        ArtboardTemplate(
            id: "tpl_carousel_3x",
            name: "Carousel 3x (3:4 Seamless)",
            category: "Carousel",
            width: 1080,
            height: 1440,
            slides: 3,
            gap: 100,
            target: "currentDoc",
            carouselMode: "seamless",
            sfSymbol: "rectangle.3.group",
            tintHex: "#0D9488"
        ),
        ArtboardTemplate(
            id: "tpl_carousel_5x",
            name: "Carousel 5x (3:4 Grid)",
            category: "Carousel",
            width: 1080,
            height: 1440,
            slides: 5,
            gap: 120,
            target: "newDoc",
            carouselMode: "grid",
            sfSymbol: "square.grid.3x2",
            tintHex: "#D97706"
        ),
        ArtboardTemplate(
            id: "tpl_youtube_16_9",
            name: "YouTube / Slide 16:9",
            category: "Video & Presentation",
            width: 1920,
            height: 1080,
            slides: 1,
            gap: 100,
            target: "newDoc",
            carouselMode: "seamless",
            sfSymbol: "play.rectangle",
            tintHex: "#DC2626"
        ),
        ArtboardTemplate(
            id: "tpl_a4_portrait",
            name: "Poster A4 Portrait (300 DPI px)",
            category: "Print",
            width: 2480,
            height: 3508,
            slides: 1,
            gap: 100,
            target: "newDoc",
            carouselMode: "seamless",
            sfSymbol: "doc.plaintext",
            tintHex: "#0284C7"
        )
    ]

    static let defaultBundleIds = [
        "com.canva.affinity",
        "com.seriflabs.affinitydesigner",
        "com.seriflabs.affinitydesigner2",
        "com.seriflabs.affinityphoto",
        "com.seriflabs.affinityphoto2",
        "com.seriflabs.affinitypublisher",
        "com.seriflabs.affinitypublisher2"
    ]
}

enum SafeSymbol {
    static func image(_ name: String?, pointSize: CGFloat = 12, weight: NSFont.Weight = .medium) -> NSImage? {
        guard let name, !name.isEmpty else { return nil }
        if #available(macOS 11.0, *) {
            guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
            let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
            return img.withSymbolConfiguration(cfg)
        }
        return nil
    }
}

enum TouchBarHardware {
    static var modelIdentifier: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "MacBookPro" }
        var model = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return String(cString: model)
    }

    static var hasPhysicalEscapeKey: Bool {
        let model = modelIdentifier
        if model.hasPrefix("MacBookPro13,") || model.hasPrefix("MacBookPro14,") || model.hasPrefix("MacBookPro15,") {
            return false
        }
        return true
    }

    static var architectureLabel: String {
        #if arch(arm64)
        return "Apple Silicon (arm64)"
        #elseif arch(x86_64)
        return "Intel (x86_64)"
        #else
        return "macOS"
        #endif
    }

    static func recommendedCenterWidth(placement: Int) -> CGFloat {
        if placement == 1 {
            return hasPhysicalEscapeKey ? 760 : 700
        }
        return hasPhysicalEscapeKey ? 440 : 382
    }
}

final class PresetStore {
    private(set) var config: PresetConfig
    private let fm = FileManager.default

    var appSupportDir: URL {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("AffinityTouchBar", isDirectory: true)
    }

    var userPresetsURL: URL {
        appSupportDir.appendingPathComponent("presets.json")
    }

    var bundledPresetsURL: URL? {
        Bundle.main.url(forResource: "default_presets", withExtension: "json")
    }

    init() {
        let bundledConfig = Self.loadBundledConfig()
        self.config = bundledConfig
        ensureUserPresetFileMatchesVersion(bundledVersion: bundledConfig.version)
        if let userLoaded = Self.loadConfig(from: userPresetsURL) {
            self.config = userLoaded
        }
    }

    func reload() -> Bool {
        guard let loaded = Self.loadConfig(from: userPresetsURL) else { return false }
        self.config = loaded
        return true
    }

    @discardableResult
    func saveConfig(_ newConfig: PresetConfig) -> Bool {
        do {
            try fm.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(newConfig)
            try data.write(to: userPresetsURL, options: .atomic)
            self.config = newConfig
            return true
        } catch {
            return false
        }
    }

    func exportPresets(to url: URL) -> Bool {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(config)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func importPresets(from url: URL) -> Bool {
        guard let loaded = Self.loadConfig(from: url) else { return false }
        return saveConfig(loaded)
    }

    func resetToDefaults() -> Bool {
        guard let bundled = bundledPresetsURL,
              let data = try? Data(contentsOf: bundled),
              let decoded = try? JSONDecoder().decode(PresetConfig.self, from: data) else {
            return false
        }
        do {
            try fm.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
            try data.write(to: userPresetsURL, options: .atomic)
            self.config = decoded
            return true
        } catch {
            return false
        }
    }

    func openUserPresetsFile() {
        ensureUserPresetFileMatchesVersion(bundledVersion: config.version)
        NSWorkspace.shared.open(userPresetsURL)
    }

    private func ensureUserPresetFileMatchesVersion(bundledVersion: Int) {
        try? fm.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: userPresetsURL.path) {
            writeBundledToUser()
            return
        }
        if let existing = Self.loadConfig(from: userPresetsURL), existing.version < bundledVersion {
            let backupURL = appSupportDir.appendingPathComponent("presets.v\(existing.version).bak.json")
            try? fm.removeItem(at: backupURL)
            try? fm.moveItem(at: userPresetsURL, to: backupURL)
            writeBundledToUser()
        }
    }

    private func writeBundledToUser() {
        if let bundled = bundledPresetsURL, let data = try? Data(contentsOf: bundled) {
            try? data.write(to: userPresetsURL, options: .atomic)
        } else if let encoded = try? JSONEncoder().encode(config) {
            try? encoded.write(to: userPresetsURL, options: .atomic)
        }
    }

    private static func loadBundledConfig() -> PresetConfig {
        if let bundled = Bundle.main.url(forResource: "default_presets", withExtension: "json"),
           let cfg = loadConfig(from: bundled) {
            return cfg
        }
        return fallbackConfig()
    }

    private static func loadConfig(from url: URL) -> PresetConfig? {
        guard let data = try? Data(contentsOf: url),
              var decoded = try? JSONDecoder().decode(PresetConfig.self, from: data) else { return nil }
        if decoded.artboardTemplates == nil {
            decoded.artboardTemplates = PresetConfig.defaultArtboardTemplates
        }
        if decoded.scrollEnabled == nil {
            decoded.scrollEnabled = true
        }
        return decoded
    }

    private static func fallbackConfig() -> PresetConfig {
        PresetConfig(
            version: 1,
            targetBundleIds: PresetConfig.defaultBundleIds,
            showHUD: true,
            placement: 0,
            brushStepPoints: 6.5,
            showControlStripTray: true,
            enableTextHotkeys: true,
            scrollEnabled: true,
            artboardTemplates: PresetConfig.defaultArtboardTemplates,
            modes: [
                TouchBarMode(
                    id: "brush",
                    title: "Brush",
                    sfSymbol: "paintbrush.pointed",
                    accentHex: "#7C3AED",
                    items: [
                        TouchBarControl(id: "brush_size_slider", kind: .brushSizeSlider, title: "Size", width: 128),
                        TouchBarControl(id: "brush_opacity_slider", kind: .opacitySlider, title: "Op", width: 186)
                    ]
                )
            ]
        )
    }
}

extension NSColor {
    convenience init?(hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        let r = CGFloat((value & 0xFF0000) >> 16) / 255.0
        let g = CGFloat((value & 0x00FF00) >> 8) / 255.0
        let b = CGFloat(value & 0x0000FF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}
