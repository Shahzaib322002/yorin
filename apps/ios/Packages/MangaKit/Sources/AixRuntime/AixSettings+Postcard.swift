import Foundation

/// Settings from `get_settings` (`DynamicSettings`), which serialise `aidoku::Setting`: the
/// type name, the common fields, then `SettingValue` as a postcard enum.
extension AixSetting {
    /// One setting, or a group's or page's settings flattened.
    static func read(from reader: inout PostcardReader) throws -> [AixSetting] {
        let type = try reader.string()
        let key = try reader.string()
        let title = try reader.string()
        _ = try reader.optionalString() // notification
        _ = try reader.optionalString() // requires
        _ = try reader.optionalString() // requires_false
        _ = try reader.optionalStrings() // refreshes
        let variant = try reader.varint()
        switch variant {
        case 0: // Group { footer, items }
            _ = try reader.optionalString()
            return try reader.array { try read(from: &$0) }.flatMap(\.self)
        case 10: // Page { items, inline_title, auth_to_open, icon, info }
            let items = try reader.array { try read(from: &$0) }.flatMap(\.self)
            _ = try reader.optionalBool()
            _ = try reader.optionalBool()
            _ = try reader.optional { try skipPageIcon(&$0) }
            _ = try reader.optionalString()
            return items
        default:
            let kind = try readKind(variant, type: type, from: &reader)
            return [AixSetting(key: key, title: title, kind: kind)]
        }
    }

    private static func readKind(_ variant: UInt64, type: String, from reader: inout PostcardReader) throws -> Kind {
        switch variant {
        case 1, 2, 12: return try readSelection(variant, from: &reader)
        case 3: // Toggle { subtitle, auth_to_disable, default }
            let subtitle = try reader.optionalString()
            _ = try reader.optionalBool()
            return try .toggle(subtitle: subtitle, defaultValue: reader.bool())
        case 4: // Stepper { minimum, maximum, step, default }
            return try .stepper(
                minimum: reader.f64(),
                maximum: reader.f64(),
                step: reader.optional { try $0.f64() },
                defaultValue: reader.optional { try $0.f64() }
            )
        case 5: // Segment { options, default }
            return try .segment(options: reader.strings(), defaultValue: reader.optional { try Int($0.int32()) })
        case 6: return try readText(from: &reader)
        case 7: return .unsupported(type: type) // Button
        case 8: // Link { url, external }
            _ = try reader.string()
            _ = try reader.optionalBool()
            return .unsupported(type: type)
        case 9:
            try skipLogin(&reader)
            return .unsupported(type: type)
        case 11: // EditableList { line_limit, inline, placeholder, default }
            _ = try reader.optional { try $0.int32() }
            _ = try reader.bool()
            _ = try reader.optionalString()
            return try .editableList(defaultValue: reader.optionalStrings())
        default:
            throw PostcardReader.Failure(description: "Unknown setting variant \(variant)")
        }
    }

    /// Select, MultiSelect and Picker: `values`, `titles`, then their own fields.
    private static func readSelection(_ variant: UInt64, from reader: inout PostcardReader) throws -> Kind {
        let values = try reader.strings()
        let titles = try reader.optionalStrings()
        if variant == 12 {
            return try .select(values: values, titles: titles, defaultValue: reader.optionalString())
        }
        _ = try reader.optionalBool() // auth_to_open
        if variant == 1 {
            return try .select(values: values, titles: titles, defaultValue: reader.optionalString())
        }
        return try .multiSelect(values: values, titles: titles, defaultValue: reader.optionalStrings())
    }

    /// Text { placeholder, autocapitalization_type, autocorrection_disabled, keyboard_type,
    /// return_key_type, secure, default }.
    private static func readText(from reader: inout PostcardReader) throws -> Kind {
        let placeholder = try reader.optionalString()
        _ = try reader.optional { try $0.int32() }
        _ = try reader.optionalBool()
        _ = try reader.optional { try $0.int32() }
        _ = try reader.optional { try $0.int32() }
        let secure = try reader.optionalBool() ?? false
        return try .text(placeholder: placeholder, secure: secure, defaultValue: reader.optionalString())
    }

    /// Login { method, url, url_key, logout_title, pkce, token_url, callback_scheme, use_email,
    /// local_storage_keys, clear_cookies_on_log_out }.
    private static func skipLogin(_ reader: inout PostcardReader) throws {
        _ = try reader.string()
        _ = try reader.optionalString()
        _ = try reader.optionalString()
        _ = try reader.optionalString()
        _ = try reader.bool()
        _ = try reader.optionalString()
        _ = try reader.optionalString()
        _ = try reader.bool()
        _ = try reader.optionalStrings()
        _ = try reader.bool()
    }

    /// `PageIcon`: "system" with name, color and inset, or "url" with a URL.
    private static func skipPageIcon(_ reader: inout PostcardReader) throws {
        if try reader.string() == "system" {
            _ = try reader.string()
            _ = try reader.string()
            _ = try reader.optional { try $0.int32() }
        } else {
            _ = try reader.string()
        }
    }
}
