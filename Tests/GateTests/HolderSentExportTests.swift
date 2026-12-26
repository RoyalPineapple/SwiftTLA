import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A member action without `@In` takes the values its holder sends. Inside the holder the call is written out with the
/// holder's own value, so the holder's graph has the moves the holder can make and no others; alone, the member has
/// nothing to try, so it has no module of its own.
struct HolderSentExportTests {
    static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("CheckFixtures/HolderSentFixtures.swift")

    static func read(replacing original: String = "", with mutant: String = "") throws -> Gate.Result {
        let source = try String(contentsOf: file, encoding: .utf8)
        let input = original.isEmpty ? source : source.replacingOccurrences(of: original, with: mutant)
        try #require(original.isEmpty || input != source, "the mutation did not apply")
        return Gate.check(source: input, file: file.path)
    }

    static func model(_ name: String) throws -> Model {
        let result = try read()
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == name })
    }

    @Test func aParameterWithoutValuesTakesWhatTheHolderSends() throws {
        let summer = try Self.model("HeldSummer")
        #expect(summer.checkedOnlyInHolder)
        #expect(summer.actions.first { $0.name.swift == "sum" }?.parameters.map(\.domain) == [.sentByHolder])
        #expect(throws: ExportDefect.self) { try summer.exported() }
        #expect(try !Self.model("SumAsker").checkedOnlyInHolder)
    }

    /// The holder's own inputs still need their values.
    @Test func aHoldersOwnInputStillNeedsItsValues() throws {
        let messages = try Self.read(replacing: "@Action mutating func restart() throws {",
            with: "@Action mutating func restart(to count: Int) throws {").diagnostics.map(\.message)
        #expect(messages.contains { $0.hasPrefix("Say which values `count` can take with `@In(...)`") }, "\(messages)")
    }

    @Test func aPromiseForEachValueNeedsTheValues() throws {
        let messages = try Self.read(replacing: "    @Action mutating func sum(values: [Int]) throws {",
            with: "    @Fair(.each) @Action mutating func sum(values: [Int]) throws {").diagnostics.map(\.message)
        #expect(messages.contains { $0.hasPrefix("`@Fair(.each)` makes a promise for each value of `values`") }, "\(messages)")
    }

    /// Review case F4: a linked member takes each message through its own machine, which has no values for it yet.
    @Test func aLinkedMemberStillNeedsTheValues() throws {
        let source = """
            @TLAModel struct Sink {
                private(set) var last = 0
                @Action mutating func put(_ value: Int) throws { last = value }
            }
            @TLAModel struct Pusher {
                @Linked var sink = Sink()
                private(set) var sent = 0
                @Action mutating func push() throws {
                    try #when(sent < 3)
                    sent += 1
                    try $sink.send(.put(value: sent))
                }
            }
            """
        let messages = Gate.check(source: source, file: "Pusher.swift").diagnostics.map(\.message)
        #expect(messages.contains { $0.hasPrefix("`Sink` is linked, so `put` needs the values of `value`") }, "\(messages)")
    }

    /// Review case F1, gate side: a model held by one model and holding another takes what its holder sends, and has
    /// no module of its own.
    @Test func aHeldHolderTakesWhatItsHolderSends() throws {
        #expect(try Self.model("SentMid").checkedOnlyInHolder)
        #expect(try !Self.model("SentTop").checkedOnlyInHolder)
    }

    /// Writing `@In` gives the member a check of its own again, and the holder's graph does not change: inside the
    /// holder the call takes the holder's value, whatever the stand-in says.
    @Test func aStandInGivesTheMemberItsOwnCheck() throws {
        let result = try Self.read(replacing: "func sum(values: [Int])", with: "func sum(@In([[5]]) values: [Int])")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let summer = try #require(result.models.first { $0.name.swift == "HeldSummer" })
        #expect(!summer.checkedOnlyInHolder)
        let asker = try #require(result.models.first { $0.name.swift == "SumAsker" })
        #expect(try asker.exported().tla == Self.model("SumAsker").exported().tla)
    }
}

extension CheckedOutputTLCTests {
    /// Hand-derived in HolderSentFixtures.swift: 9 states and 9 moves. Each answer is the sum of what the holder sent.
    @Test func aHolderSendsItsMemberAnArrayItComputed() throws {
        let model = try HolderSentExportTests.model("SumAsker")
        let found = try graph(model, count: 9)
        #expect(found.filter { $0.contains(" -") }.count == 9, "\(found.sorted().joined(separator: "\n"))")
        #expect(found.contains { $0.contains("heard=<<1,3>>") }, "\(found.sorted().joined(separator: "\n"))")
        #expect(!found.contains { $0.contains("heard=<<1,2>>") })
        if ProcessInfo.processInfo.environment["COMPOSED_GRAPHS_RECORD"] != nil {
            let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Fixtures/ComposedGraphs/SumAsker.graph")
            try (found.sorted().joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        }
        #expect(try found == composed("SumAsker", found))
        print("Semantic probe · holder-sent-array · TLC=nine states, exact labeled edges")
    }
}
