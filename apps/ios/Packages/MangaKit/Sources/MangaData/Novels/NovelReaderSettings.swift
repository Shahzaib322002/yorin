import Foundation

/// A loosely typed setting value: what a backup key, a profile or the shared reader's `settings` message carries.
public enum NovelSettingValue: Equatable, Sendable, Decodable {
    case bool(Bool)
    case number(Double)
    case string(String)
    case null
    case other

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else {
            self = .other
        }
    }

    public init(_ value: BackupSetting.Value) {
        switch value {
        case let .bool(flag): self = .bool(flag)
        case let .int(number): self = .number(Double(number))
        case let .double(number): self = .number(number)
        case let .string(text): self = .string(text)
        case .strings: self = .other
        }
    }
}

/// One stored key and its value.
public struct NovelSettingEntry: Sendable {
    public var key: String
    public var value: NovelSettingValue

    init(_ key: String, _ value: NovelSettingValue) {
        self.key = key
        self.value = value
    }
}

/// Background, text and link colours as `#RRGGBB`.
public struct NovelReaderColours: Equatable, Sendable {
    public var bg: String
    public var fg: String
    public var link: String
}

/// The novel reader look (docs/NOVELS_PLAN.md, "Reader customisation"): the stored keys of the shared reader's
/// settings model with its defaults, ranges and steps. `apply` is the shared `normalizeSettings`; the golden cases are
/// `contracts/fixtures/novels/reader/settings-cases.json`.
public struct NovelReaderSettings: Equatable, Sendable {
    public var font = "newsreader"
    public var customFontName = ""
    public var fontSize = 18
    public var fontWeight = 400
    public var lineSpacing = 1.6
    public var paragraphSpacing = 1.0
    public var paragraphIndent = 0.0
    public var letterSpacing = 0.0
    public var wordSpacing = 0.0
    public var align = "auto"
    public var hyphenate = true
    public var marginH = 32
    public var marginV = 24
    public var maxWidth = 70
    public var columns = "auto"
    public var mode = "paged"
    public var pageTurn = "slide"
    public var pageTurnSpeed = "normal"
    public var showHeader = true
    public var showFooter = true
    public var theme = "paper"
    public var customBg = "#FBF8F1"
    public var customFg = "#1E1F55"
    public var customLink = "#1E1F55"
    public var dim = 0
    public var followSystem = false
    public var dayTheme = "paper"
    public var nightTheme = "night"
    public var images = "show"
    public var publisherStyles = "on"
    public var chapterTitle = true
    public var dropCap = "auto"
    public var smartQuotes = "auto"
    public var status = "percent"
    public var clock = false
    public var battery = false
    public var header = true
    public var tapZones = "edges"
    public var tapGrid = "prev,menu,next,prev,menu,next,prev,menu,next"
    public var headerLeft = "chapterTitle"
    public var headerCentre = "none"
    public var headerRight = "none"
    public var footerLeft = "pageChapter"
    public var footerCentre = "pageBook"
    public var footerRight = "timeLeftChapter"
    public var invertTaps = false
    public var volumeKeys = false
    public var keepAwake = true
    public var autoScroll = 0
    public var autoPageSeconds = 30
    public var ttsRate = 1.0
    public var ttsVoice = ""

    public init() {}

    public static let fonts = ["newsreader", "atkinson", "system-serif", "system-sans", "custom"]
    public static let themes = ["paper", "sepia", "night", "black", "custom"]
    public static let aligns = ["auto", "start", "justify"]
    public static let autoChoices = ["auto", "on", "off"]
    public static let columnChoices = ["1", "2", "auto"]
    public static let modes = ["paged", "scroll"]
    public static let pageTurns = ["none", "slide", "cover", "fade", "curl", "scroll"]
    public static let pageTurnSpeeds = ["fast", "normal", "slow"]
    public static let statusItems = [
        "none", "chapterTitle", "bookTitle", "pageChapter", "pageBook", "percentBook", "percentChapter",
        "timeLeftChapter", "timeLeftBook", "clock", "battery",
    ]
    public static let tapActions = ["prev", "next", "menu", "bookmark", "none"]
    public static let imageChoices = ["show", "hide"]
    public static let publisherChoices = ["on", "off"]
    public static let statusChoices = ["none", "percent", "page", "timeLeft"]
    public static let tapZoneChoices = ["edges", "sides", "bottom", "grid", "off"]
    public static let margins: [String: Int] = ["s": 16, "m": 32, "l": 56]
    public static let presetMarginV = 24
    public static let minContrast = 4.5

    /// The `#RRGGBB` base themes.
    public static let baseColours: [String: NovelReaderColours] = [
        "paper": NovelReaderColours(bg: "#FBF8F1", fg: "#1E1F55", link: "#1E1F55"),
        "sepia": NovelReaderColours(bg: "#F2E6CF", fg: "#3B2E1E", link: "#3B2E1E"),
        "night": NovelReaderColours(bg: "#17131F", fg: "#E9DFCB", link: "#E9DFCB"),
        "black": NovelReaderColours(bg: "#000000", fg: "#C9C6B4", link: "#C9C6B4"),
    ]

    // MARK: Normalising

    // swiftlint:disable function_body_length cyclomatic_complexity
    /// Merges a partial, untrusted object over `self`: every value is validated, clamped and snapped to its step; what
    /// is wrong keeps the current value. The old keys `justify` and `margin` are read first so new keys win.
    public mutating func apply(_ input: [
        String: NovelSettingValue
    ]) {
        func number(_ key: String, _ range: ClosedRange<Double>) -> Double? {
            if case let .number(value)? = input[key], value.isFinite {
                return min(max(value, range.lowerBound), range.upperBound)
            }
            return nil
        }
        func stepped(_ key: String, _ range: ClosedRange<Double>, _ step: Double) -> Double? {
            number(key, range).map { Self.step($0, step) }
        }
        func whole(_ key: String, _ range: ClosedRange<Int>) -> Int? {
            number(key, Double(range.lowerBound) ... Double(range.upperBound)).map { Int(Self.jsRound($0)) }
        }
        func flag(_ key: String) -> Bool? {
            if case let .bool(value)? = input[key] {
                value
            } else {
                nil
            }
        }
        func choice(_ key: String, _ allowed: [String]) -> String? {
            if case let .string(text)? = input[key], allowed.contains(text) {
                text
            } else {
                nil
            }
        }
        func colour(_ key: String) -> String? {
            if case let .string(text)? = input[key] {
                Self.normalizeHex(text)
            } else {
                nil
            }
        }

        var newMarginH = marginH
        var newMarginV = marginV
        if case let .string(preset)? = input["margin"], let value = Self.margins[preset] {
            newMarginH = value
            newMarginV = Self.presetMarginV
        }
        var newAlign = align
        if let justify = flag("justify") {
            newAlign = justify ? "justify" : "start"
        }
        newAlign = choice("align", Self.aligns) ?? newAlign
        let enteringJustify = newAlign == "justify" && align != "justify"
        hyphenate = flag("hyphenate") ?? (enteringJustify ? true : hyphenate)
        align = newAlign

        font = choice("font", Self.fonts) ?? font
        if case let .string(name)? = input["customFontName"] {
            customFontName = Self.plainText(name, max: 100)
        }
        fontSize = whole("fontSize", 12 ... 40) ?? fontSize
        fontWeight = stepped("fontWeight", 300 ... 700, 100).map { Int($0) } ?? fontWeight
        lineSpacing = stepped("lineSpacing", 1 ... 2.5, 0.05) ?? lineSpacing
        paragraphSpacing = stepped("paragraphSpacing", 0 ... 2, 0.1) ?? paragraphSpacing
        paragraphIndent = stepped("paragraphIndent", 0 ... 3, 0.1) ?? paragraphIndent
        letterSpacing = stepped("letterSpacing", -0.05 ... 0.2, 0.01) ?? letterSpacing
        wordSpacing = stepped("wordSpacing", 0 ... 0.5, 0.01) ?? wordSpacing

        marginH = whole("marginH", 0 ... 160) ?? newMarginH
        marginV = whole("marginV", 0 ... 120) ?? newMarginV
        if case let .number(width)? = input["maxWidth"], width.isFinite {
            maxWidth = width <= 0 ? 0 : Int(Self.jsRound(min(max(width, 40), 120)))
        }
        switch input["columns"] {
        case .number(1)?, .string("1")?: columns = "1"
        case .number(2)?, .string("2")?: columns = "2"
        case .string("auto")?: columns = "auto"
        default: break
        }
        mode = choice("mode", Self.modes) ?? mode
        pageTurn = choice("pageTurn", Self.pageTurns) ?? pageTurn
        pageTurnSpeed = choice("pageTurnSpeed", Self.pageTurnSpeeds) ?? pageTurnSpeed
        showHeader = flag("showHeader") ?? showHeader
        showFooter = flag("showFooter") ?? showFooter

        theme = choice("theme", Self.themes) ?? theme
        customBg = colour("customBg") ?? customBg
        customFg = colour("customFg") ?? customFg
        customLink = colour("customLink") ?? customLink
        dim = whole("dim", 0 ... 60) ?? dim
        followSystem = flag("followSystem") ?? followSystem
        dayTheme = choice("dayTheme", Self.themes) ?? dayTheme
        nightTheme = choice("nightTheme", Self.themes) ?? nightTheme

        images = choice("images", Self.imageChoices) ?? images
        publisherStyles = choice("publisherStyles", Self.publisherChoices) ?? publisherStyles
        chapterTitle = flag("chapterTitle") ?? chapterTitle
        dropCap = choice("dropCap", Self.autoChoices) ?? dropCap
        smartQuotes = choice("smartQuotes", Self.autoChoices) ?? smartQuotes

        status = choice("status", Self.statusChoices) ?? status
        clock = flag("clock") ?? clock
        battery = flag("battery") ?? battery
        header = flag("header") ?? header
        tapZones = choice("tapZones", Self.tapZoneChoices) ?? tapZones
        if case let .string(grid)? = input["tapGrid"] {
            let cells = grid.split(separator: ",", omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            if cells.count == 9, cells.allSatisfy(Self.tapActions.contains) {
                tapGrid = cells.joined(separator: ",")
            }
        }
        headerLeft = choice("headerLeft", Self.statusItems) ?? headerLeft
        headerCentre = choice("headerCentre", Self.statusItems) ?? headerCentre
        headerRight = choice("headerRight", Self.statusItems) ?? headerRight
        footerLeft = choice("footerLeft", Self.statusItems) ?? footerLeft
        footerCentre = choice("footerCentre", Self.statusItems) ?? footerCentre
        footerRight = choice("footerRight", Self.statusItems) ?? footerRight
        invertTaps = flag("invertTaps") ?? invertTaps
        volumeKeys = flag("volumeKeys") ?? volumeKeys
        keepAwake = flag("keepAwake") ?? keepAwake
        autoScroll = whole("autoScroll", 0 ... 10) ?? autoScroll
        autoPageSeconds = whole("autoPageSeconds", 5 ... 120) ?? autoPageSeconds
        ttsRate = stepped("ttsRate", 0.5 ... 2, 0.05) ?? ttsRate
        if case let .string(voice)? = input["ttsVoice"] {
            let kept = voice.unicodeScalars.filter { $0.value >= 32 && $0.value != 127 }
            ttsVoice = String(String.UnicodeScalarView(kept).prefix(200))
        }
    }

    // swiftlint:enable function_body_length cyclomatic_complexity

    public func applying(_ input: [String: NovelSettingValue]) -> NovelReaderSettings {
        var copy = self
        copy.apply(input)
        return copy
    }

    /// Rounds half up (towards +infinity), as the shared reader does.
    static func jsRound(_ value: Double) -> Double {
        (value + 0.5).rounded(.down)
    }

    static func step(_ value: Double, _ step: Double) -> Double {
        jsRound(jsRound(value / step) * step * 1000) / 1000
    }

    /// `#RGB` or `#RRGGBB` (any case) as upper case `#RRGGBB`, else nil.
    public static func normalizeHex(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#") else { return nil }
        let digits = trimmed.dropFirst()
        guard digits.allSatisfy(\.isASCIIHex) else { return nil }
        switch digits.count {
        case 3: return "#" + digits.map { "\($0)\($0)" }.joined().uppercased()
        case 6: return "#" + digits.uppercased()
        default: return nil
        }
    }

    /// A plain text value: control characters, quotes, backslashes and `; { } < >` dropped, trimmed, cut at `max`.
    static func plainText(_ text: String, max: Int) -> String {
        let banned = Set(#""'\;{}<>"#.unicodeScalars)
        let kept = text.unicodeScalars.filter { $0.value >= 32 && $0.value != 127 && !banned.contains($0) }
        return String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces).prefix(max).description
    }

    // MARK: Values

    /// Every stored key with its value, in the order of the backup table.
    public var values: [NovelSettingEntry] {
        [
            .init("font", .string(font)),
            .init("customFontName", .string(customFontName)),
            .init("fontSize", .number(Double(fontSize))),
            .init("fontWeight", .number(Double(fontWeight))),
            .init("lineSpacing", .number(lineSpacing)),
            .init("paragraphSpacing", .number(paragraphSpacing)),
            .init("paragraphIndent", .number(paragraphIndent)),
            .init("letterSpacing", .number(letterSpacing)),
            .init("wordSpacing", .number(wordSpacing)),
            .init("align", .string(align)),
            .init("hyphenate", .bool(hyphenate)),
            .init("marginH", .number(Double(marginH))),
            .init("marginV", .number(Double(marginV))),
            .init("maxWidth", .number(Double(maxWidth))),
            .init("columns", .string(columns)),
            .init("mode", .string(mode)),
            .init("pageTurn", .string(pageTurn)),
            .init("pageTurnSpeed", .string(pageTurnSpeed)),
            .init("showHeader", .bool(showHeader)),
            .init("showFooter", .bool(showFooter)),
            .init("theme", .string(theme)),
            .init("customBg", .string(customBg)),
            .init("customFg", .string(customFg)),
            .init("customLink", .string(customLink)),
            .init("dim", .number(Double(dim))),
            .init("followSystem", .bool(followSystem)),
            .init("dayTheme", .string(dayTheme)),
            .init("nightTheme", .string(nightTheme)),
            .init("images", .string(images)),
            .init("publisherStyles", .string(publisherStyles)),
            .init("chapterTitle", .bool(chapterTitle)),
            .init("dropCap", .string(dropCap)),
            .init("smartQuotes", .string(smartQuotes)),
            .init("status", .string(status)),
            .init("clock", .bool(clock)),
            .init("battery", .bool(battery)),
            .init("header", .bool(header)),
            .init("tapZones", .string(tapZones)),
            .init("tapGrid", .string(tapGrid)),
            .init("headerLeft", .string(headerLeft)),
            .init("headerCentre", .string(headerCentre)),
            .init("headerRight", .string(headerRight)),
            .init("footerLeft", .string(footerLeft)),
            .init("footerCentre", .string(footerCentre)),
            .init("footerRight", .string(footerRight)),
            .init("invertTaps", .bool(invertTaps)),
            .init("volumeKeys", .bool(volumeKeys)),
            .init("keepAwake", .bool(keepAwake)),
            .init("autoScroll", .number(Double(autoScroll))),
            .init("autoPageSeconds", .number(Double(autoPageSeconds))),
            .init("ttsRate", .number(ttsRate)),
            .init("ttsVoice", .string(ttsVoice)),
        ]
    }

    /// The stored keys as a dictionary (a profile's `settings`, a `settings` message).
    public var dictionary: [String: NovelSettingValue] {
        Dictionary(uniqueKeysWithValues: values.map { ($0.key, $0.value) })
    }

    /// JSON-ready plain values of `dictionary` (`Int` for whole numbers).
    public var jsonObject: [String: Any] {
        var out: [String: Any] = [:]
        for entry in values {
            let (key, value) = (entry.key, entry.value)
            switch value {
            case let .bool(flag): out[key] = flag
            case let .number(number): out[key] = number == number.rounded() ? Int(number) : number
            case let .string(text): out[key] = text
            default: break
            }
        }
        return out
    }

    // MARK: Colours

    /// The theme in use: with `followSystem`, `dayTheme` or `nightTheme` by the system appearance.
    public func effectiveTheme(systemDark: Bool) -> String {
        followSystem ? (systemDark ? nightTheme : dayTheme) : theme
    }

    /// Background, text and link colours (`#RRGGBB`) of a theme; custom text and link are kept at 4.5:1.
    public func colours(of theme: String) -> NovelReaderColours {
        if theme == "custom" {
            return NovelReaderColours(
                bg: customBg,
                fg: Self.ensureContrast(customFg, against: customBg),
                link: Self.ensureContrast(customLink, against: customBg)
            )
        }
        return Self.baseColours[theme] ?? Self.baseColours["paper"]!
    }

    public func colours(systemDark: Bool) -> NovelReaderColours {
        colours(of: effectiveTheme(systemDark: systemDark))
    }

    /// True when the colours of the shown theme are dark (the status bar and controls follow it).
    public func isDark(systemDark: Bool) -> Bool {
        Self.luminance(colours(systemDark: systemDark).bg) < 0.18
    }

    static func rgb(_ hex: String) -> [Double] {
        let number = Int(hex.dropFirst(), radix: 16) ?? 0
        return [Double((number >> 16) & 255), Double((number >> 8) & 255), Double(number & 255)]
    }

    static func luminance(_ hex: String) -> Double {
        let channels = rgb(hex)
        func linear(_ channel: Double) -> Double {
            let value = channel / 255
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(channels[0]) + 0.7152 * linear(channels[1]) + 0.0722 * linear(channels[2])
    }

    /// WCAG 2 contrast ratio of two `#RRGGBB` colours, 1...21.
    public static func contrastRatio(_ first: String, _ second: String) -> Double {
        let one = luminance(first)
        let two = luminance(second)
        return (max(one, two) + 0.05) / (min(one, two) + 0.05)
    }

    /// `foreground` as it is when it reaches `minContrast` against `background`, else mixed towards black or white
    /// (whichever reaches more) in 5 % steps until it does.
    public static func ensureContrast(_ foreground: String, against background: String) -> String {
        if contrastRatio(foreground, background) >= minContrast {
            return foreground
        }
        let towards = contrastRatio("#000000", background) >= contrastRatio("#FFFFFF", background) ? 0.0 : 255.0
        let channels = rgb(foreground)
        for step in 1 ..< 20 {
            func mix(_ channel: Double) -> Int {
                Int(jsRound(channel + (towards - channel) * Double(step) / 20))
            }
            let candidate = String(format: "#%02X%02X%02X", mix(channels[0]), mix(channels[1]), mix(channels[2]))
            if contrastRatio(candidate, background) >= minContrast {
                return candidate
            }
        }
        return towards == 0 ? "#000000" : "#FFFFFF"
    }

    /// Custom text or link below 4.5:1 against the custom background (the sheet warns).
    public var customContrastIsLow: Bool {
        Self.contrastRatio(customFg, customBg) < Self.minContrast
            || Self.contrastRatio(customLink, customBg) < Self.minContrast
    }
}

private extension Character {
    var isASCIIHex: Bool {
        isASCII && isHexDigit
    }
}

/// A named set of reader settings (`novels.profiles`): at most 5, applied in one tap.
public struct NovelReaderProfile: Equatable, Sendable, Identifiable {
    public var name: String
    public var settings: NovelReaderSettings

    public var id: String {
        name.lowercased()
    }

    public init(name: String, settings: NovelReaderSettings) {
        self.name = name
        self.settings = settings
    }

    public static let maxCount = 5
    public static let maxName = 40

    /// A name as profiles keep it: control characters dropped, trimmed, at most 40 characters.
    public static func cleanName(_ text: String) -> String {
        let kept = text.unicodeScalars.filter { $0.value >= 32 && $0.value != 127 }
        return String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces).prefix(maxName).description
    }

    /// `novels.profiles`: invalid JSON or not an array gives none; empty and repeated names (case-insensitive) are
    /// skipped; each profile's settings are normalised over the defaults.
    public static func parse(json: String) -> [NovelReaderProfile] {
        guard let data = json.data(using: .utf8),
              let items = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return [] }
        var out: [NovelReaderProfile] = []
        for item in items {
            guard out.count < maxCount, let object = item as? [String: Any], let raw = object["name"] as? String
            else { continue }
            let name = cleanName(raw)
            guard !name.isEmpty, !out.contains(where: { $0.id == name.lowercased() }) else { continue }
            var settings = NovelReaderSettings()
            if let stored = object["settings"] as? [String: Any],
               let blob = try? JSONSerialization.data(withJSONObject: stored),
               let input = try? JSONDecoder().decode([String: NovelSettingValue].self, from: blob) {
                settings.apply(input)
            }
            out.append(NovelReaderProfile(name: name, settings: settings))
        }
        return out
    }

    public static func json(_ profiles: [NovelReaderProfile]) -> String {
        let items = profiles.prefix(maxCount).map {
            ["name": $0.name, "settings": $0.settings.jsonObject] as [String: Any]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: items, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }
}
