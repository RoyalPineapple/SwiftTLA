import Foundation
import Testing

/// The composer and the runtime's link parts read the author's struct, never the machine's second state type: no
/// snapshot, no `State`, no machine loaded from the struct to read its state or export. Each line that still does is
/// listed below with the change that removes it, and the list only shrinks.
struct NewPathReadsTheStructTests {
    /// What reads the machine's state instead of the struct.
    static let machineState = try! NSRegularExpression(
        pattern: #"\.snapshot\b|\bSnapshot\b|\.State\b|_heldMachine|formalProjection\(of:|_systemStored|_systemModel\("#)

    /// The folders of the new path.
    static let folders = ["Sources/SwiftTLA/Checker/Links", "Sources/SwiftTLA/Runtime/Links"]

    /// The lines that still read the machine, by file, each until the change named beside it lands.
    static let allowed: [String: [String]] = [
        "OwnedHolding.swift": [
            // A step that does not run in place (in-place step work: every step in place, then this goes).
            "try start(Spec._refinementConfiguration(of: model))._systemStored(model)",
            "if turn { found.removeAll { $0.1.isEmpty && $0.0.snapshot == machine.snapshot } }",
            "guard let next = try? after._systemModel(), let said = try? requests.map(Spec.output) else { return nil }",
        ],
    ]

    @Test("the composer and the link runtime read no second state type")
    func noSecondStateType() throws {
        let root = packageRoot()
        var found: [String: [String]] = [:]
        for folder in Self.folders {
            let directory = root.appendingPathComponent(folder)
            for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) where name.hasSuffix(".swift") {
                let source = try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
                for line in source.split(separator: "\n", omittingEmptySubsequences: false) {
                    let text = String(line)
                    let range = NSRange(text.startIndex..., in: text)
                    guard Self.machineState.firstMatch(in: text, range: range) != nil else { continue }
                    found[name, default: []].append(text.trimmingCharacters(in: .whitespaces))
                }
            }
        }
        #expect(found == Self.allowed)
    }
}
