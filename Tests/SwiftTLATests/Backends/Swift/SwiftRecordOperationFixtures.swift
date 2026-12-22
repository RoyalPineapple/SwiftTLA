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

/// A step body is the author's own Swift, so `swiftc` refuses a bad write in it. Compiles each write in its own
/// copy of the record model and returns the writes with no error on their own line.
func writesSwiftAccepts(_ writes: [(target: String, replacement: String)], mutableFields: Bool = false) throws -> [String] {
    let files = writes.enumerated().map { index, write in
        var source = swiftRecordSource(target: write.target, replacement: write.replacement)
            .replacingOccurrences(of: "struct RecordMachine", with: "struct RecordMachine\(index)")
            .replacingOccurrences(of: "@TLAName(\"Records\")", with: "@TLAName(\"Records\(index)\")")
            .replacingOccurrences(of: "@TLAName(\"records\")", with: "@TLAName(\"records\(index)\")")
        if mutableFields {
            source = source.replacingOccurrences(of: "let count: Int; let ready: Bool", with: "var count: Int; var ready: Bool")
        }
        return (name: "Write\(index).swift", source: "import SwiftTLA\nimport SwiftTLAMacros\n" + source)
    }
    let build = try runExternalGeneratedConsumer(files: files, run: false)
    return zip(writes, files).compactMap { write, file in
        let line = file.source.split(separator: "\n", omittingEmptySubsequences: false)
            .firstIndex { $0.contains("\(write.target) = \(write.replacement)") }.map { $0 + 1 }
        let refused = line.map { build.output.contains("\(file.name):\($0):") } ?? false
        return build.status != 0 && refused ? nil : "\(write.target) = \(write.replacement)"
    }
}
