import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

func swiftRecordModel(target: String = "packet", replacement: String = "Packet(count: saved.count + 1, ready: true)") throws -> MacroCompilation {
    let source = Parser.parse(source: swiftRecordSource(target: target, replacement: replacement))
    let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
    return try ModelSourceCompiler.parseForExpansion(model).model
}

func swiftRecordSource(target: String = "packet", replacement: String = "Packet(count: saved.count + 1, ready: true)") -> String {
    """
        @TLAName("Records") @TLAModel
        struct RecordMachine {
            struct Packet: Hashable, Sendable { let count: Int; let ready: Bool }
            struct Other: Hashable, Sendable { let count: Int; let ready: Bool }
            private(set) var packet: Packet = Packet(count: 0, ready: false)

            @TLAName("records") @SwiftTLAMacros.Process
            private static func run() async throws {
                try await advance()
            }

            @Step private mutating func advance() {
                let saved = packet
                \(target) = \(replacement)
            }

            @TLAName("Bounded") @Invariant var bounded: Bool { packet.count <= 1 }
        }
        """
}

/// Compile a valid model first so a Gate refusal cannot stand in for a Swift diagnostic at a client write.
func checkRecordWrites(model: String, setup: String, writes: [(String, [String])]) throws {
    let source = """
        import SwiftTLA

        @main struct Client {
            static func main() {
                \(setup)
                \(writes.map { $0.0 }.joined(separator: "\n        "))
                print(packet)
            }
        }
        """
    let build = try runExternalGeneratedConsumer(files: [("Records.swift", model), ("Writes.swift", source)], run: false)
    try #require(build.status != 0, "\(build.output)")
    let errors = build.output.split(whereSeparator: \.isNewline).filter { $0.contains(": error:") }
    let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
    for (write, reasons) in writes {
        let line = try #require(lines.firstIndex { $0.contains(write) }) + 1
        let matched = errors.contains { error in
            error.contains("Writes.swift:\(line):") && reasons.allSatisfy { error.contains($0) }
        }
        #expect(matched, "\(write) — \(build.output)")
    }
}
