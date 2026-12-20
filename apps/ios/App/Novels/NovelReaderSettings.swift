import MangaData
import SwiftUI
import UIKit

/// The reader's colours as SwiftUI colours: the web reader paints the page, these paint the native chrome around it so
/// both match. Custom text and link are kept at 4.5:1, as the reader keeps them.
struct NovelReaderPalette: Equatable {
    var background: Color
    var text: Color
    var link: Color
    var isDark: Bool

    init(settings: NovelReaderSettings, systemDark: Bool) {
        let colours = settings.colours(systemDark: systemDark)
        background = Color(hexString: colours.bg)
        text = Color(hexString: colours.fg)
        link = Color(hexString: colours.link)
        isDark = settings.isDark(systemDark: systemDark)
    }
}

extension Color {
    /// `#RRGGBB`; anything else is black.
    init(hexString: String) {
        let number = UInt32(hexString.dropFirst(), radix: 16) ?? 0
        self.init(hex: number)
    }

    /// The colour as upper case `#RRGGBB` (sRGB).
    var hexString: String {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: nil)
        func byte(_ value: CGFloat) -> Int {
            Int((min(max(value, 0), 1) * 255).rounded())
        }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }
}

@MainActor
extension NovelReaderSettings {
    /// The `settings` object of the bridge (shared/novel-reader/README.md): the stored keys, then the runtime ones.
    func bridge(systemDark: Bool, reduceMotion: Bool, wpm: Int) -> [String: Any] {
        var out = jsonObject
        let custom = NovelCustomFont.current
        if font == "custom", custom == nil {
            out["font"] = "newsreader"
        }
        out["reduceMotion"] = reduceMotion
        out["systemDark"] = systemDark
        out["wpm"] = wpm
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        out["batteryLevel"] = level >= 0 ? Double(level) : NSNull()
        var faces = NovelReaderFonts.bundledFaces
        if let custom {
            faces.append(["family": custom.family, "url": custom.url.absoluteString, "weight": "100 900"])
            out["customFontName"] = custom.family
        }
        out["fontFaces"] = faces
        return out
    }
}

/// The bundled fonts (SIL OFL, `Resources/NovelFonts`), served by the scheme handler.
enum NovelReaderFonts {
    static let bundledFaces: [[String: String]] = [
        ["family": "Newsreader", "url": "yorin-book://app/fonts/Newsreader.ttf", "weight": "200 800"],
        [
            "family": "Newsreader",
            "url": "yorin-book://app/fonts/Newsreader-Italic.ttf",
            "weight": "200 800",
            "style": "italic",
        ],
        [
            "family": "Atkinson Hyperlegible",
            "url": "yorin-book://app/fonts/AtkinsonHyperlegible-Regular.ttf",
            "weight": "400",
        ],
        [
            "family": "Atkinson Hyperlegible",
            "url": "yorin-book://app/fonts/AtkinsonHyperlegible-Bold.ttf",
            "weight": "700",
        ],
        [
            "family": "Atkinson Hyperlegible",
            "url": "yorin-book://app/fonts/AtkinsonHyperlegible-Italic.ttf",
            "weight": "400",
            "style": "italic",
        ],
    ]
}

/// The font file the reader imported (TTF, OTF, WOFF, WOFF2), kept in Application Support/NovelFonts. One font at a
/// time; the file is not in backups, its family name travels as `novels.customFontName`.
enum NovelCustomFont {
    static let extensions = ["ttf", "otf", "woff", "woff2"]

    struct Imported: Equatable {
        var file: URL
        var family: String

        var url: URL {
            URL(string: "yorin-book://app/userfont/\(file.lastPathComponent)")!
        }
    }

    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("NovelFonts", isDirectory: true)
    }

    /// The imported font, when there is one.
    static var current: Imported? {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        guard let file = files.first(where: { extensions.contains($0.pathExtension.lowercased()) }) else { return nil }
        let name = UserDefaults.standard.string(forKey: nameKey)
        return Imported(file: file, family: name ?? file.deletingPathExtension().lastPathComponent)
    }

    private static let nameKey = "novel_custom_font_name"

    /// Copies the picked file in (replacing the last one) and returns the family name the reader uses.
    static func importFont(from source: URL) throws -> Imported {
        let ext = source.pathExtension.lowercased()
        guard extensions.contains(ext) else { throw CocoaError(.fileReadUnsupportedScheme) }
        let scoped = source.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                source.stopAccessingSecurityScopedResource()
            }
        }
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("custom.\(ext)")
        try FileManager.default.copyItem(at: source, to: file)
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        var target = file
        try? target.setResourceValues(excluded)
        let family = source.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: #"["'\\;{}<>]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = String((family.isEmpty ? "Custom font" : family).prefix(100))
        UserDefaults.standard.set(name, forKey: nameKey)
        CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        return Imported(file: file, family: name)
    }

    static func remove() {
        try? FileManager.default.removeItem(at: directory)
        UserDefaults.standard.removeObject(forKey: nameKey)
    }

    /// The bytes of a served file name, nothing outside the folder.
    static func data(named name: String) -> (Data, String)? {
        let safe = (name as NSString).lastPathComponent
        let file = directory.appendingPathComponent(safe)
        guard extensions.contains(file.pathExtension.lowercased()), let data = try? Data(contentsOf: file) else {
            return nil
        }
        return (data, NovelReaderScheme.mimeType(forExtension: file.pathExtension))
    }
}

/// Where the settings live: `novel_reader_settings_v2` (the stored keys as JSON) for everyone,
/// `novel_reader_settings_v2_<novel id>` for a title that has its own, and `novel_reader_profiles`.
enum NovelReaderSettingsStore {
    private static let globalKey = "novel_reader_settings_v2"
    private static let legacyKey = "novel_reader_settings"
    private static let profilesKey = "novel_reader_profiles"

    private static func key(_ novelID: Int64) -> String {
        "\(globalKey)_\(novelID)"
    }

    static func global() -> NovelReaderSettings {
        read(globalKey) ?? migrateLegacy(legacyKey) ?? NovelReaderSettings()
    }

    /// A restore applies the `novels.*` keys it finds on top of the current global settings, and the profiles.
    static func applyBackup(_ settings: [BackupSetting]) {
        guard let restored = NovelSettingsBackup.apply(settings, to: global()) else { return }
        write(restored.settings, key: globalKey)
        if let profiles = restored.profiles {
            saveProfiles(profiles)
        }
    }

    /// The `novels.*` keys a backup carries.
    static func backupSettings() -> [BackupSetting] {
        NovelSettingsBackup.settings(global(), profiles: profiles())
    }

    static func override(for novelID: Int64) -> NovelReaderSettings? {
        read(key(novelID)) ?? migrateLegacy("\(legacyKey)_\(novelID)")
    }

    /// The settings a title reads with.
    static func effective(for novelID: Int64) -> NovelReaderSettings {
        override(for: novelID) ?? global()
    }

    static func save(_ settings: NovelReaderSettings, novelID: Int64, perTitle: Bool) {
        write(settings, key: perTitle ? key(novelID) : globalKey)
    }

    static func clearOverride(for novelID: Int64) {
        UserDefaults.standard.removeObject(forKey: key(novelID))
        UserDefaults.standard.removeObject(forKey: "\(legacyKey)_\(novelID)")
    }

    static func profiles() -> [NovelReaderProfile] {
        NovelReaderProfile.parse(json: UserDefaults.standard.string(forKey: profilesKey) ?? "[]")
    }

    static func saveProfiles(_ profiles: [NovelReaderProfile]) {
        UserDefaults.standard.set(NovelReaderProfile.json(profiles), forKey: profilesKey)
    }

    private static func read(_ key: String) -> NovelReaderSettings? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let input = try? JSONDecoder().decode([String: NovelSettingValue].self, from: data) else { return nil }
        return NovelReaderSettings().applying(input)
    }

    private static func write(_ settings: NovelReaderSettings, key: String) {
        if let data = try? JSONSerialization.data(withJSONObject: settings.jsonObject) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// The first version's settings (theme, font, size, spacing, margin, justify, layout, follow system), read once.
    private static func migrateLegacy(_ key: String) -> NovelReaderSettings? {
        struct Legacy: Decodable {
            var theme: String
            var font: String
            var fontSize: Int
            var lineSpacing: Double
            var margin: String
            var justify: Bool
            var layout: String
            var followSystem: Bool
        }
        guard let data = UserDefaults.standard.data(forKey: key),
              let old = try? JSONDecoder().decode(Legacy.self, from: data) else { return nil }
        let dark = ["night", "black"].contains(old.theme)
        let input: [String: NovelSettingValue] = [
            "theme": .string(old.theme), "font": .string(old.font), "fontSize": .number(Double(old.fontSize)),
            "lineSpacing": .number(old.lineSpacing), "margin": .string(old.margin), "justify": .bool(old.justify),
            "mode": .string(old.layout), "followSystem": .bool(old.followSystem),
            "dayTheme": .string(dark ? "paper" : old.theme), "nightTheme": .string(dark ? old.theme : "night"),
        ]
        let settings = NovelReaderSettings().applying(input)
        write(settings, key: key.replacingOccurrences(of: legacyKey, with: globalKey))
        UserDefaults.standard.removeObject(forKey: key)
        return settings
    }
}
