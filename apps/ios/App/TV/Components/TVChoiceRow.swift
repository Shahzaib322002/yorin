import SwiftUI

/// A row that opens a list of choices (a dialog the remote can walk) and shows the current one on the right.
struct TVChoiceRow<Value: Hashable>: View {
    let id: String
    let title: String
    var first = false
    var detail: String?
    let choices: [Value]
    let selection: Value
    let label: (Value) -> String
    let choose: (Value) -> Void
    @State private var open = false

    var body: some View {
        TVListRow(id: id, title: title, detail: detail, trailing: label(selection), first: first) { open = true }
            .confirmationDialog(title, isPresented: $open, titleVisibility: .visible) {
                ForEach(choices, id: \.self) { value in
                    Button(value == selection ? "\(label(value))  ✓" : label(value)) { choose(value) }
                }
                Button("Cancel", role: .cancel) {}
            }
    }
}

/// A row that flips a setting: On or Off on the right.
struct TVToggleRow: View {
    let id: String
    let title: String
    var detail: String?
    let isOn: Bool
    let toggle: () -> Void

    var body: some View {
        TVListRow(id: id, title: title, detail: detail, trailing: isOn ? "On" : "Off", action: toggle)
            .accessibilityValue(isOn ? "On" : "Off")
    }
}
