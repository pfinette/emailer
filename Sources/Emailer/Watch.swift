import Foundation

// W hands a thread to Dodo as a waiting todo with a check-back date and the Gmail link,
// then takes the thread out of the view, as E does. Needs the `dodo` CLI in ~/.local/bin.

extension Desk {
    nonisolated static let dodo = NSHomeDirectory() + "/.local/bin/dodo"

    var canWatch: Bool { !demo && FileManager.default.isExecutableFile(atPath: Self.dodo) }

    /// The subject without reply and forward marks, or a leading "Please review:".
    nonisolated static func watchTitle(_ subject: String) -> String {
        var s = subject.trimmingCharacters(in: .whitespaces)
        while let r = s.range(of: #"^(re|fwd?|aw|wg|please review)\s*:\s*"#, options: [.regularExpression, .caseInsensitive]) {
            s.removeSubrange(r)
        }
        return s.isEmpty ? "(no subject)" : s
    }

    /// "2026-12-26" as "Sat, Dec 26".
    nonisolated static func day(_ iso: String) -> String {
        let p = DateFormatter()
        p.dateFormat = "yyyy-MM-dd"
        guard let d = p.date(from: iso) else { return iso }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return f.string(from: d)
    }

    /// Runs the dodo CLI and returns what it prints. Dodo's own error line becomes the error.
    @discardableResult
    nonisolated static func runDodo(_ args: [String]) async throws -> Data {
        try await Task.detached {
            let p = Process(), out = Pipe(), err = Pipe()
            p.executableURL = URL(fileURLWithPath: dodo)
            p.arguments = args
            p.standardOutput = out
            p.standardError = err
            try p.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let msg = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            guard p.terminationStatus == 0 else {
                let line = msg.split(separator: "\n").first.map(String.init) ?? "dodo failed"
                throw DodoFail(line.replacingOccurrences(of: "dodo: ", with: "").capitalizedFirst)
            }
            return data
        }.value
    }
}

struct DodoTodo: Decodable, Sendable {
    let id: String
    let date: String?
}

struct DodoFail: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
