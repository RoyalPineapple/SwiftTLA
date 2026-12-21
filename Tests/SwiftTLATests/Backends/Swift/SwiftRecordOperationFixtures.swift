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
