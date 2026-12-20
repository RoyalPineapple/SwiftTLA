import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct CheckedOutputTests {
    static let source = """
    struct Batch: Hashable, Sendable { let items: [Int] }
    @Effects enum Out: Sendable { case send(batch: Batch), stop }
    @TLAModel(effects: Out.self)
    struct Batches {
        private(set) var sent = false
        @Action mutating func send(reverse: Bool) throws {
            try #when(!sent)
            effects.send(batch: Batch(items: reverse ? [2, 1] : [1, 2]))
            sent = true
        }
    }
    """

    @Test func capturesTypedOutput() throws {
        let result = Gate.check(source: Self.source, file: "Batches.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        _ = try model.exported()
    }
}

extension CheckedOutputTests {
    @Test func resolvesCasesAcrossFiles() throws {
        let values = """
        enum Packet: Hashable, Sendable { case data(items: [Int]), stop }
        @Effects enum Out: Sendable {
            case share(members: Set<Int>, words: [Int: String], packet: Packet, note: String?)
        }
        """
        let sender = """
        @TLAModel(effects: Out.self)
        struct Sender {
            var sent = false
            @Action mutating func send() {
                effects.share(members: [2, 1], words: [1: "one"], packet: .data(items: []), note: nil)
                sent = true
            }
        }
        """
        let result = Gate.check(sources: [("Sender.swift", sender), ("Values.swift", values)])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        _ = try model.exported()
    }

    @Test func anActionCannotReadArrivingRequests() {
        let input = Self.source.replacingOccurrences(of: "sent = true", with: "sent = effects.stop().wasOnlyRequest")
        let result = Gate.check(source: input, file: "Sender.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.map(\.message) == ["Read `wasOnlyRequest` in a state claim."])
    }

    @Test func rejectsUnknownPayloadAtDeclaration() throws {
        let result = Gate.check(sources: [
            ("Sender.swift", "@TLAModel(effects: Out.self) struct Sender { var sent = false }"),
            ("Values.swift", "@Effects enum Out { case send(item: Double) }")
        ])
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.map(\.span.file) == ["Values.swift"])
    }

    @Test(arguments: ["effects.send(batch: [1])", "effects.send(other: Batch(items: []))", "effects.send()"])
    func rejectsBadCalls(_ call: String) {
        let input = Self.source.replacingOccurrences(of: "effects.send(batch: Batch(items: reverse ? [2, 1] : [1, 2]))", with: call)
        let result = Gate.check(source: input, file: "Sender.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }
}
