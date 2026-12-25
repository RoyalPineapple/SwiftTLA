import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct CheckedOutputTests {
    static let source = """
    struct Batch: Hashable, Sendable { let items: [Int] }
    @TLAModel
    struct Batches {
        @Outputs enum Output: Sendable { case send(batch: Batch), stop }

        private(set) var sent = false
        @Action mutating func send(reverse: Bool) throws {
            try #when(!sent)
            outputs.send(batch: Batch(items: reverse ? [2, 1] : [1, 2]))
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
        """
        let sender = """
        @TLAModel
        struct Sender {
            @Outputs enum Output: Sendable {
                case share(members: Set<Int>, words: [Int: String], packet: Packet, note: String?)
            }
            private(set) var sent = false
            @Action mutating func send() {
                outputs.share(members: [2, 1], words: [1: "one"], packet: .data(items: []), note: nil)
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
        let input = Self.source.replacingOccurrences(of: "sent = true", with: "sent = lastOutputs.isEmpty")
        let result = Gate.check(source: input, file: "Sender.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.map(\.message) == [
            "`lastOutputs` is what the move into this state said, which only the checker knows. Read it only in an @Invariant."
        ])
    }

    @Test func theOldArrivalSpellingNamesTheNewOne() {
        let input = Self.source.replacingOccurrences(of: "sent = true", with: "sent = outputs.stop().wasOnlyRequest")
        let result = Gate.check(source: input, file: "Sender.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.map(\.message).first?.contains("lastOutputs == [.name(...)]") == true)
    }

    @Test func rejectsUnknownPayloadAtDeclaration() throws {
        let result = Gate.check(sources: [
            ("Values.swift", "enum Packet: Hashable, Sendable { case data(items: [Int]), stop }"),
            ("Sender.swift", """
            @TLAModel struct Sender {
                @Outputs enum Output { case send(item: Double) }
                private(set) var sent = false
            }
            """)
        ])
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
        #expect(Set(result.diagnostics.map(\.span.file)) == ["Sender.swift"])
    }

    @Test(arguments: ["outputs.send(batch: [1])", "outputs.send(other: Batch(items: []))", "outputs.send()"])
    func rejectsBadCalls(_ call: String) {
        let input = Self.source.replacingOccurrences(of: "outputs.send(batch: Batch(items: reverse ? [2, 1] : [1, 2]))", with: call)
        let result = Gate.check(source: input, file: "Sender.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }
}
