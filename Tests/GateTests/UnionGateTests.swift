import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct UnionGateTests {
    @Test func untaggedAlternativesKeepTheNativeRecordShapesAndSentinels() async throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/UpstreamParity/ValidationModels/RecordUnionValues.swift")
        let source = try String(contentsOf: path, encoding: .utf8)
        // The fourth model nests five union constructors inside a record and
        // an initial choice. Keep its debug build below a Darwin worker's 512 KB.
        let result: Gate.Result = await withCheckedContinuation { continuation in
            let thread = Thread {
                continuation.resume(returning: Gate.check(source: source, file: path.path))
            }
            thread.stackSize = 448 * 1024
            thread.start()
        }
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let modules = try result.models.map { try $0.exported() }
        try #require(modules.count == 4)
        let sentinel = modules[0]
        #expect(sentinel.configuration.contains("CONSTANT NoBlock = NoBlock"))
        #expect(sentinel.tla.contains("Init == value = NoBlock"))
        #expect(sentinel.tla.contains("account |-> \"NoBlock\""))
        #expect(sentinel.tla.contains("signature |-> \"NoBlock\""))
        #expect(sentinel.tla.contains("value' = NoBlock"))
        #expect(sentinel.tla.contains("LET signed == value IN signed.block.balance"))
        #expect(sentinel.tla.contains("advance_defined == value /= NoBlock =>"))
        #expect(sentinel.configuration.contains("INVARIANT advance_defined"))
        #expect(!sentinel.tla.contains("first |->"))
        #expect(modules[1].tla.contains("value = [a |-> <<1>>, c |-> TRUE]"))
        let mixed = modules[2].tla
        for literal in ["TRUE", "FALSE", "0", "-1"] {
            #expect(mixed.contains("value = [value |-> \(literal)]"))
        }
        #expect(!mixed.contains("value \\in {[value |->"))
        #expect(modules[3].tla.contains("ledger = \"hash\" :> NoBlock"))
        #expect(modules[3].tla.contains("pending = <<NoBlock>>"))
        #expect(modules[3].tla.contains("block |-> [previous |-> \"hash\", rep |-> \"public\", type |-> \"change\"]"))
    }

    @Test func projectingTheWrongAlternativeHasADefinednessCheck() throws {
        let result = Gate.check(source: """
            @TLAModel struct Selection {
                struct Left: Hashable { let a: Int }
                struct Right: Hashable { let b: Int }
                private(set) var pair: OneOf<Left, Right> = OneOf<Left, Right>.first(Left(a: 0))
                @Action mutating func wrong() { pair = .first(Left(a: pair.secondValue!.b)) }
            }
            """, file: "Selection.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.configuration.contains("INVARIANT wrong_defined"))
        #expect(module.tla.contains("wrong_defined == IF DOMAIN pair = {\"b\"} THEN TRUE ELSE FALSE"))
    }

    @Test(arguments: [
        ("typealias Value = OneOf<Count, Count>", "same formal value"),
        ("typealias Value = OneOf<Count, Alias>", "same formal value"),
        ("typealias Value = OneOf<Count, String>", "plain enum cases"),
        ("typealias Value = OneOf<Empty, String>", "plain enum cases"),
        ("typealias Value = OneOf<Int, Empty>", "plain enum cases"),
        ("typealias Value = OneOf<Empty, Int>", "plain enum cases"),
        ("typealias Value = OneOf<[Count], Empty>", "plain enum cases"),
        ("typealias Value = OneOf<Count, Int>", "plain enum cases"),
        ("typealias Value = OneOf<Count, Raw>", "plain enum cases"),
        ("typealias Value = OneOf<Count>", "both types"),
        ("typealias Value = OneOf<Count, Empty>\nprivate(set) var v: Value = .second(Count(value: 2))", "value0 needs"),
        ("typealias Value = OneOf<Count, Flag>\nprivate(set) var v: Value = .first(Count(value: 0))", "literal alternatives"),
        ("""
            typealias Value = OneOf<Count, Flag>
            private(set) var v: Value = #anyOf(Set<Value>([.first(Count(value: 1)), .second(Flag(value: false))]))
            @Invariant var present: Bool { v.firstValue != nil }
            """, "literal alternatives")
    ] as [(String, String)])
    func invalidUnionsAreRefused(_ declaration: String, _ reason: String) {
        let result = Gate.check(source: """
            @TLAModel struct InvalidUnion {
                struct Count: Hashable { let value: Int }
                struct Alias: Hashable { let value: Int }
                struct Flag: Hashable { let value: Bool }
                enum Empty: CaseIterable { case empty }
                enum Raw: String { case empty }
                \(declaration)
                private(set) var ready = true
                @Action mutating func finish() { ready = false }
            }
            """, file: "InvalidUnion.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains(reason) }, "\(result.diagnostics)")
    }
}

extension UnionGateTests {
    @Test func aStoredHashDoesNotReplaceSwiftHashing() {
        let result = Gate.check(source: """
            struct Block: Hashable { let hash: String }
            @TLAModel struct Chain {
                private(set) var block = Block(hash: "start")
                @Action mutating func stop() { block = Block(hash: "end") }
            }
            """, file: "Chain.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.count == 1)
    }
}
