import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct CompactMapGateTests {
    private func exported(_ source: String) throws -> String {
        let result = Gate.check(source: source, file: "Payloads.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first).exported().tla
    }

    @Test func setComprehensionBindsPayloadsOnlyInsideTheMatchingCase() throws {
        let source = """
            @TLAModel struct Payloads {
                enum Message: Hashable { case vote(id: Int, approved: Bool), empty }
                private(set) var id = 100
                private(set) var messages: Set<Message> = []
                var senders: Set<Int> {
                    Set(messages.compactMap { message -> Int? in
                        if case let .vote(id, _) = message { return id }
                        return nil
                    })
                }
            }
            """
        let tla = try exported(source)
        #expect(tla.contains("senders == UNION {"))
        #expect(tla.contains("THEN LET id2 == message.id IN {id2} ELSE {}"))
        #expect(tla.contains("message \\in messages"))
        #expect(!tla.contains("CONSTANT None"))
    }

    @Test func orderedCompactionPreservesDuplicatesAndKeepsTrapsInsideTheGuard() throws {
        let source = """
            @TLAModel struct Events {
                enum Event: Hashable { case item(value: Int), idle }
                private(set) var entries: [Event] = [.idle, .item(value: 2), .item(value: 2)]
                var values: [Int] {
                    entries.compactMap { event -> Int? in
                        guard case .item(let value) = event else { return nil }
                        return 10 / value
                    }
                }
            }
            """
        let tla = try exported(source)
        #expect(tla.contains("values == SwiftFlatten("))
        #expect(tla.contains("IN <<SwiftDiv(10, value)>> ELSE <<>>"))
        #expect(tla.contains("value /= 0"))
    }

    @Test func aCollectionResultSuppliesTheOptionalTypeForAnUnannotatedClosure() throws {
        let source = """
            @TLAModel struct Payloads {
                private(set) var xs = [1, 2]
                var odds: Set<Int> { Set(xs.compactMap { x in if x == 1 { x } else { nil } }) }
                var evens: [Int] { xs.compactMap { x in if x == 1 { nil } else { x } } }
            }
            """
        let tla = try exported(source)
        #expect(tla.contains("THEN {x} ELSE {}"))
        #expect(tla.contains("THEN <<>> ELSE <<x2>>"))
    }

    @Test func anOptionalLookupIsReadOncePerElement() throws {
        let source = """
            @TLAModel struct Table {
                private(set) var table = [1: 5]
                var values: [Int] { [1, 2, 1].compactMap { table[$0] } }
            }
            """
        let tla = try exported(source)
        #expect(tla.contains("LET candidate =="))
        #expect(tla.contains("IF candidate = None THEN <<>> ELSE <<candidate>>"))
    }

    @Test(arguments: [
        "xs.compactMap { [snapshot = xs] item -> Int? in item }",
        "xs.compactMap { item -> Bool? in item }",
        "xs.compactMap { item in if item == 0 { true } else { nil } }",
        "xs.compactMap(42) { item -> Int? in item }",
        "Set(xs).compactMap { item -> Int? in item }"
    ])
    func unknownOrUnorderedClosuresAreRefused(expression: String) {
        let source = """
            @TLAModel struct Rejected {
                private(set) var xs = [1, 2]
                var result: [Int] { \(expression) }
            }
            """
        let result = Gate.check(source: source, file: "Rejected.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }
}
