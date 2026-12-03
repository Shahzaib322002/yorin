import SwiftUI

/// "Keep N ahead · delete M behind": download ahead while reading and delete after reading as
/// one setting. It is stored as those two settings, so they stay the power-user view of it:
/// rolling downloads are on exactly when both are.
struct RollingDownloads: Equatable {
    /// Unread chapters kept downloaded ahead, as "Download ahead" (1…3).
    var ahead: Int
    /// Which finished chapter goes: 1 is the chapter just finished, 2 the one before it, and
    /// so on; "Delete after reading" stores it from 0 (1…5).
    var behind: Int

    static let aheadRange = 1 ... 3
    static let behindRange = 1 ... 5
    static let standard = RollingDownloads(ahead: 2, behind: 1)

    /// The two settings as rolling downloads, or nil when either is off.
    static func current(downloadAhead: Int, removeAfterReadSlots: Int) -> RollingDownloads? {
        guard downloadAhead > 0, removeAfterReadSlots >= 0 else { return nil }
        return RollingDownloads(
            ahead: min(downloadAhead, aheadRange.upperBound),
            behind: min(removeAfterReadSlots + 1, behindRange.upperBound)
        )
    }

    /// What turning rolling downloads on sets: whichever half is already on keeps its value,
    /// the other takes the standard one.
    static func enabling(downloadAhead: Int, removeAfterReadSlots: Int) -> RollingDownloads {
        RollingDownloads(
            ahead: downloadAhead > 0 ? min(downloadAhead, aheadRange.upperBound) : standard.ahead,
            behind: removeAfterReadSlots >= 0 ? min(removeAfterReadSlots + 1, behindRange.upperBound) : standard.behind
        )
    }

    var downloadAhead: Int {
        ahead
    }

    var removeAfterReadSlots: Int {
        behind - 1
    }

    var summary: String {
        "Keep \(ahead) ahead · delete \(behind) behind"
    }

    /// What "off" stores for both settings.
    static let offDownloadAhead = 0
    static let offRemoveAfterReadSlots = -1
}

/// Settings → Downloads: the rolling downloads switch over the two settings it stands for.
struct RollingDownloadsSection: View {
    @Environment(AppPreferences.self) private var preferences

    var body: some View {
        let options = DownloadOptions.shared
        let rolling = RollingDownloads.current(
            downloadAhead: options.downloadAhead,
            removeAfterReadSlots: preferences.removeAfterReadSlots
        )
        Section {
            Toggle(isOn: Binding(get: { rolling != nil }, set: setOn)) {
                SettingsLabel(
                    "Rolling downloads",
                    subtitle: rolling?.summary ?? "Off",
                    systemImage: "arrow.2.circlepath",
                    color: .teal
                )
            }
            if let rolling {
                Stepper(value: binding(rolling, \.ahead), in: RollingDownloads.aheadRange) {
                    LabeledContent("Keep ahead", value: "\(rolling.ahead) unread")
                }
                Stepper(value: binding(rolling, \.behind), in: RollingDownloads.behindRange) {
                    LabeledContent("Delete behind", value: behindText(rolling.behind))
                }
            }
        } footer: {
            Text("While you read a library series, the next unread chapters download and finished ones are "
                + "deleted, so only a window of chapters stays on the device. Sets \"Download ahead\" and "
                + "\"Delete after reading\" below.")
        }
        .themedRows()
    }

    private func behindText(_ behind: Int) -> String {
        behind == 1 ? "Chapter just read" : "\(behind) chapters back"
    }

    private func setOn(_ on: Bool) {
        let options = DownloadOptions.shared
        if on {
            apply(RollingDownloads.enabling(
                downloadAhead: options.downloadAhead,
                removeAfterReadSlots: preferences.removeAfterReadSlots
            ))
        } else {
            options.downloadAhead = RollingDownloads.offDownloadAhead
            preferences.removeAfterReadSlots = RollingDownloads.offRemoveAfterReadSlots
        }
    }

    private func binding(_ rolling: RollingDownloads, _ keyPath: WritableKeyPath<RollingDownloads, Int>)
        -> Binding<Int> {
        Binding {
            rolling[keyPath: keyPath]
        } set: { value in
            var updated = rolling
            updated[keyPath: keyPath] = value
            apply(updated)
        }
    }

    private func apply(_ rolling: RollingDownloads) {
        let options = DownloadOptions.shared
        if options.downloadAhead != rolling.downloadAhead {
            options.downloadAhead = rolling.downloadAhead
        }
        if preferences.removeAfterReadSlots != rolling.removeAfterReadSlots {
            preferences.removeAfterReadSlots = rolling.removeAfterReadSlots
        }
    }
}
