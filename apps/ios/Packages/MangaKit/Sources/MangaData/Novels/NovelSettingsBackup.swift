import Foundation

/// The global novel reader look as `novels.*` keys of the backup's settings (`ShioriExtras` field 5): every stored key
/// of the shared reader's settings model under its own name, plus `novels.profiles` and the old `novels.justify` and
/// `novels.margin` for older builds (docs/media-backup-format.md). A value that is out of range or unknown is skipped,
/// so the setting keeps its value; keys of other groups are left alone.
public enum NovelSettingsBackup {
    public static let prefix = "novels."
    public static let profilesKey = "novels.profiles"

    /// What a restore reads: the settings and, when the backup has the key, the profiles.
    public struct Restored: Equatable, Sendable {
        public var settings: NovelReaderSettings
        public var profiles: [NovelReaderProfile]?
    }

    public static func settings(
        _ values: NovelReaderSettings,
        profiles: [NovelReaderProfile] = []
    ) -> [BackupSetting] {
        var out: [BackupSetting] = values.values.map { entry in
            let key = entry.key
            let value = entry.value
            let converted: BackupSetting.Value = switch value {
            case let .bool(flag): .bool(flag)
            case let .number(number):
                if number == number.rounded(), Self.isIntegerKey(key) {
                    .int(Int64(number))
                } else {
                    .double(number)
                }
            case let .string(text): .string(text)
            case .null, .other: .string("")
            }
            return BackupSetting(key: prefix + key, value: converted)
        }
        // Old keys, kept for older builds; the new ones win on read.
        out.append(BackupSetting(key: "\(prefix)justify", value: .bool(values.align == "justify")))
        let nearest = NovelReaderSettings.margins.min {
            abs($0.value - values.marginH) < abs($1.value - values.marginH)
        }
        out.append(BackupSetting(key: "\(prefix)margin", value: .string(nearest?.key ?? "m")))
        out.append(BackupSetting(key: profilesKey, value: .string(NovelReaderProfile.json(profiles))))
        return out
    }

    private static let integerKeys: Set = [
        "fontSize", "fontWeight", "marginH", "marginV", "maxWidth", "dim", "autoScroll", "autoPageSeconds",
    ]

    private static func isIntegerKey(_ key: String) -> Bool {
        integerKeys.contains(key)
    }

    /// `base` with the `novels.*` keys of `settings` applied, or nil when there are none.
    public static func apply(_ settings: [BackupSetting], to base: NovelReaderSettings) -> Restored? {
        let own = settings.filter { $0.key.hasPrefix(prefix) }
        guard !own.isEmpty else { return nil }
        var input: [String: NovelSettingValue] = [:]
        var profiles: [NovelReaderProfile]?
        for setting in own {
            let key = String(setting.key.dropFirst(prefix.count))
            if key == "profiles" {
                if case let .string(json) = setting.value {
                    profiles = NovelReaderProfile.parse(json: json)
                }
            } else {
                input[key] = NovelSettingValue(setting.value)
            }
        }
        return Restored(settings: base.applying(input), profiles: profiles)
    }
}
