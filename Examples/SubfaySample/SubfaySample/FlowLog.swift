import Foundation
import SwiftUI

/// The log under every screen: each SDK call, its result and any error.
@MainActor
final class FlowLog: ObservableObject {
    enum Kind { case call, ok, error, info }

    struct Line: Identifiable {
        let id = UUID()
        let at = Date()
        let kind: Kind
        let text: String
    }

    @Published private(set) var lines: [Line] = []

    func write(_ kind: Kind, _ text: String, _ data: Any? = nil) {
        let body = data.map { "\(text)\n\(Self.format($0))" } ?? text
        lines.insert(Line(kind: kind, text: body), at: 0)
    }

    func clear() { lines.removeAll() }

    /// Runs one SDK call; logs it and returns nil on failure instead of throwing.
    @discardableResult
    func run<T>(_ label: String, _ call: () async throws -> T) async -> T? {
        write(.call, "→ \(label)")
        do {
            let result = try await call()
            write(.ok, "✓ \(label)", result)
            return result
        } catch {
            write(.error, "✗ \(label)", error.localizedDescription)
            return nil
        }
    }

    private static func format(_ data: Any) -> String {
        if data is Void { return "done" }
        if let text = data as? String { return text }
        if let encodable = data as? Encodable {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let json = try? encoder.encode(AnyEncodable(encodable)), let text = String(data: json, encoding: .utf8) {
                return text
            }
        }
        return String(describing: data)
    }
}

private struct AnyEncodable: Encodable {
    let value: Encodable
    init(_ value: Encodable) { self.value = value }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}

struct LogView: View {
    @EnvironmentObject private var log: FlowLog

    var body: some View {
        Section {
            if log.lines.isEmpty {
                Text("Calls and their results show here.").foregroundStyle(.secondary)
            }
            ForEach(log.lines) { line in
                Text("\(line.at.formatted(date: .omitted, time: .standard)) \(line.text)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(color(line.kind))
            }
        } header: {
            HStack {
                Text("Log")
                Spacer()
                Button("Clear") { log.clear() }
            }
        }
    }

    private func color(_ kind: FlowLog.Kind) -> Color {
        switch kind {
        case .ok: return .green
        case .error: return .red
        case .info: return .blue
        case .call: return .secondary
        }
    }
}
