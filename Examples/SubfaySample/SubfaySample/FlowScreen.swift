import SwiftUI

/// One flow per screen: what it does, its inputs and buttons, and the log underneath.
struct FlowScreen<Content: View>: View {
    let title: String
    let explanation: String
    @ViewBuilder let content: Content

    var body: some View {
        Form {
            Section {
                Text(explanation).font(.callout).foregroundStyle(.secondary)
                content
            }
            LogView()
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
    }
}

/// A button that runs one flow and is disabled while it runs.
struct ActionButton: View {
    let label: String
    let action: () async -> Void
    @State private var running = false

    init(_ label: String, action: @escaping () async -> Void) {
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(label) {
            running = true
            Task {
                await action()
                running = false
            }
        }
        .disabled(running)
    }
}
