import Foundation
import MangaCore
import SourceRuntime

extension AixSource {
    /// The settings key Aidoku stores a multi-language source's enabled languages under.
    static let languagesKey = "languages"
    /// The settings key for the chosen site when a source offers several (`allowsBaseUrlSelect`).
    static let urlKey = "url"

    /// Builds the source for an installed package. Nothing runs until the source is first used.
    init(
        package: AixPackage,
        exports: Set<String>,
        extraSettings: [AixSetting],
        iconURL: URL?,
        environment: SourceEnvironment,
        log: @escaping @Sendable (String) -> Void
    ) {
        let info = package.info
        let id = Self.appID(for: info.id)
        let settings = Self.builtInSettings(info: info, config: package.config) + package.settings + extraSettings
        let site = info.baseURL.flatMap(URL.init(string:))
        let network = AixNetwork(
            client: environment.makeClient(site: site),
            rateLimitsEnabled: environment.rateLimitsEnabled
        )
        let defaults = AixDefaults(
            defaults: environment.defaults,
            sourceID: id,
            kinds: Self.kinds(settings),
            fallbacks: Self.fallbacks(settings)
        )
        let name = info.name
        let runtime = AixRuntime(
            label: info.id,
            wasm: package.wasm,
            services: AixHostServices(network: network, defaults: defaults) { message in log("[\(name)] \(message)") }
        )
        self.init(
            id: id,
            name: info.name,
            lang: info.languages.count == 1 ? info.languages[0] : "all",
            baseURL: Self.trimmed(info.baseURL ?? ""),
            supportsLatest: Self.hasLatest(package.listings, exports: exports),
            preferenceDefinitions: Self.uniqueByKey(settings.compactMap(\.preference)),
            iconURL: iconURL,
            isNSFW: (info.contentRating ?? 0) >= 2,
            sourceID: info.id,
            version: info.version,
            languages: info.languages,
            config: package.config,
            preferences: environment.preferences(for: id),
            runtime: runtime,
            network: network,
            exports: exports,
            staticListings: package.listings,
            staticFilters: package.filters
        )
    }

    /// Settings Aidoku adds itself: the languages of a multi-language source, and the site when
    /// the source lets the user pick one.
    static func builtInSettings(info: AixSourceInfo, config: AixSourceConfig) -> [AixSetting] {
        var settings: [AixSetting] = []
        if info.languages.count > 1 {
            let preferred = Locale.preferredLanguages.lazy
                .compactMap { Locale(identifier: $0).language.languageCode?.identifier }
                .first { info.languages.contains($0) }
            let fallback = preferred ?? (info.languages.contains("en") ? "en" : info.languages[0])
            let titles = info.languages.map { Locale.current.localizedString(forIdentifier: $0) ?? $0 }
            let kind: AixSetting.Kind = config.languageSelectType == "multi"
                ? .multiSelect(values: info.languages, titles: titles, defaultValue: [fallback])
                : .select(values: info.languages, titles: titles, defaultValue: fallback)
            settings.append(AixSetting(key: languagesKey, title: "Language", kind: kind))
        }
        if config.allowsBaseUrlSelect == true, let urls = info.urls, urls.count > 1 {
            settings.append(AixSetting(key: urlKey, title: "Site", kind: .select(
                values: urls,
                titles: nil,
                defaultValue: urls[0]
            )))
        }
        return settings
    }

    /// The type each setting is read back as. Sources always read the languages as a list, even
    /// when only one can be picked.
    private static func kinds(_ settings: [AixSetting]) -> [String: AixDefaults.Kind] {
        var kinds = Dictionary(
            settings.compactMap { setting in setting.valueKind.map { (setting.key, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        if kinds[languagesKey] != nil {
            kinds[languagesKey] = .stringArray
        }
        return kinds
    }

    private static func fallbacks(_ settings: [AixSetting]) -> [String: AixDefaults.Value] {
        var fallbacks = Dictionary(
            settings.compactMap { setting in setting.defaultValue.map { (setting.key, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        if case let .string(language)? = fallbacks[languagesKey] {
            fallbacks[languagesKey] = .stringArray([language])
        }
        return fallbacks
    }

    /// Whether one of `source.json`'s listings reads like "Latest". Dynamic listings are only
    /// known once the source runs, so they are not counted.
    private static func hasLatest(_ listings: [AixListing], exports: Set<String>) -> Bool {
        guard exports.contains("get_manga_list") else { return false }
        let popular = listing(in: listings, matching: popularWords) ?? listings.first
        return listing(in: listings.filter { $0 != popular }, matching: latestWords) != nil
    }

    private static func uniqueByKey(_ preferences: [SourcePreference]) -> [SourcePreference] {
        var seen = Set<String>()
        return preferences.filter { seen.insert($0.key).inserted }
    }

    private static func trimmed(_ url: String) -> String {
        url.hasSuffix("/") ? String(url.dropLast()) : url
    }
}
