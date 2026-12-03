import MediaRuntime
import SwiftUI

/// A media source's settings, from its `getSettings()`: text, secret (kept in the Keychain), switch, choice and
/// number fields. Each change reaches the script immediately.
struct MediaSourceSettingsView: View {
    let sourceID: Int64

    @Environment(AppModel.self) private var app
    @State private var definitions: [MediaSettingDef] = []
    @State private var values: [String: JSONValue] = [:]
    @State private var loaded = false

    var body: some View {
        Form {
            if definitions.isEmpty, loaded {
                Text("This source has no settings.").foregroundStyle(.secondary)
            }
            Section {
                ForEach(definitions) { definition in
                    field(definition)
                }
            } footer: {
                if definitions.contains(where: \.isSecret) {
                    Text("Keys and passwords are kept in the Keychain, never in backups.")
                }
            }
            .themedRows()
            if let source = app.media.source(id: sourceID) {
                Section("About") {
                    LabeledContent("Version", value: source.version)
                    LabeledContent("Repository", value: AppModel.repositoryLabel(source.repository))
                    if !source.isVerified {
                        HStack {
                            Text("Integrity")
                            Spacer()
                            UnverifiedBadge()
                        }
                    }
                }
                .themedRows()
            }
        }
        .themedBackground()
        .navigationTitle(app.media.sourceName(id: sourceID))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            definitions = await app.media.manager.settingDefinitions(for: sourceID)
            values = await app.media.manager.settingValues(for: sourceID)
            loaded = true
        }
    }

    @ViewBuilder
    private func field(_ definition: MediaSettingDef) -> some View {
        switch MediaSettingField.kind(of: definition) {
        case .toggle:
            Toggle(definition.label, isOn: Binding {
                values[definition.key]?.bool ?? definition.defaultValue?.bool ?? false
            } set: { set(.bool($0), definition) })
        case .choice:
            Picker(definition.label, selection: Binding {
                values[definition.key]?.string ?? definition.defaultValue?.string ?? definition.options.first?
                    .value ?? ""
            } set: { set(.string($0), definition) }) {
                ForEach(definition.options, id: \.value) { Text($0.label).tag($0.value) }
            }
        case .number:
            LabeledContent(definition.label) {
                TextField("0", text: Binding {
                    MediaSettingField.numberText(values[definition.key] ?? definition.defaultValue)
                } set: { text in
                    if let number = Double(text.replacingOccurrences(of: ",", with: ".")) {
                        set(.number(number), definition)
                    }
                })
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
            }
        case .secret:
            SecureField(definition.label, text: textBinding(definition))
                .textContentType(.password)
        case .text:
            TextField(definition.label, text: textBinding(definition))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }

    private func textBinding(_ definition: MediaSettingDef) -> Binding<String> {
        Binding {
            values[definition.key]?.string ?? definition.defaultValue?.string ?? ""
        } set: { set(.string($0), definition) }
    }

    private func set(_ value: JSONValue, _ definition: MediaSettingDef) {
        values[definition.key] = value
        Task { try? await app.media.manager.setSetting(value, key: definition.key, for: sourceID) }
    }
}

/// How a setting is edited. Sources declare text, secret, bool and enum; a text setting whose default is a number is
/// edited as a number.
enum MediaSettingField: Equatable {
    case text, secret, toggle, choice, number

    static func kind(of definition: MediaSettingDef) -> MediaSettingField {
        if definition.isSecret {
            return .secret
        }
        switch definition.kind {
        case .bool: return .toggle
        case .enum: return definition.options.isEmpty ? .text : .choice
        case .secret: return .secret
        case .text:
            if case .number = definition.defaultValue {
                return .number
            }
            return .text
        }
    }

    static func numberText(_ value: JSONValue?) -> String {
        guard case let .number(number)? = value else { return value?.string ?? "" }
        return number.rounded() == number ? String(Int(number)) : String(number)
    }
}
