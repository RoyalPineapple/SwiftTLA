import Foundation
import SwiftParser
import SwiftTLAExport
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompilerSupport
@testable import SwiftTLACompiler

/// A helper reads an enum with payloads through Swift's case patterns: `if case` and `guard case` in a
/// `compactMap` or `contains` closure, the `if case` expression, and patterns that compare payload values with
/// values in scope. The test is a `switch` on the tag whose other cases are false; TLA+ reads it as the tag test and
/// a `LET` for each payload value it reads. The expected text below is written by hand.
@Suite("Case patterns over an enum with payloads keep their Swift meaning in the machine and the export")
struct VariantPatternContractTests {
    typealias Model = VariantPatternProbe
    static let fixture = "VariantPatternFixtures.swift"

    static func export() throws -> String {
        let source = try String(contentsOf: testSourceFile(fixture), encoding: .utf8)
        return try checkedModel(source: source, declaration: "VariantPatternProbe").exported().tla
    }

    static func definition(_ name: String, in tla: String) throws -> String {
        try String(#require(tla.split(separator: "\n").first { $0.hasPrefix(name + "(") }, "\(tla)"))
    }

    /// Fails when a test admits another case or misses its own (the graph has more or fewer states), or when a
    /// compared payload value is bound instead (`voted` ignores the manager, so no second manager votes).
    @Test("the generated machine computes what the Swift helpers compute and reaches the hand-counted 10 states")
    func machineAgreesWithTheSwiftHelpers() throws {
        var machine = try Model.Machine.makeMachine()
        try machine.send(.promise(manager: .r1))
        #expect(Model.replies(machine.state.msgs, .r1) == [Model.Reply(bal: 0, val: .prepared)])
        #expect(Model.replies(machine.state.msgs, .r2).isEmpty)
        try machine.send(.vote(manager: .r1))
        #expect(Model.voted(machine.state.msgs, .r1, 0))
        #expect(!Model.voted(machine.state.msgs, .r2, 0))
        try machine.send(.promise(manager: .r2))
        try machine.send(.vote(manager: .r2))
        try machine.send(.decide)
        #expect(machine.state.msgs.contains(.commit))

        let graph = try CheckRequest<Model.Machine>(
            "patterns", checking: Set(Model.Machine.Property.allCases)).explore(maximumStates: 1_000)
        #expect(graph.safetyViolations.isEmpty, "\(graph.safetyViolations)")
        #expect(graph.transitions.count == 10)
    }

    @Test("compactMap with a case pattern is a set map over the members that pass the tag test")
    func compactMapIsFilterThenMap() throws {
        let tla = try Self.export()
        // A passing invocation contributes a singleton, every other invocation the empty set.
        #expect(try Self.definition("replies", in: tla) == "replies(msgs2, i) == UNION {(IF m.type = \"phase1b\" /\\ "
            + "(LET ins == m.ins IN LET bal == m.bal IN LET val == m.val IN ins = i) THEN LET ins2 == m.ins IN "
            + "LET bal2 == m.bal IN LET val2 == m.val IN {[bal |-> bal2, val |-> val2]} ELSE {}) : m \\in msgs2}")
        // A compared value is tested before the additional Boolean condition.
        #expect(try Self.definition("guardedReplies", in: tla) == "guardedReplies(msgs3, i) == UNION {(IF m2.type = \"phase1b\" "
            + "/\\ m2.ins = i /\\ (LET bal3 == m2.bal IN LET val3 == m2.val IN bal3 >= 0) THEN LET bal4 == m2.bal IN "
            + "LET val4 == m2.val IN {[bal |-> bal4, val |-> val4]} ELSE {}) : m2 \\in msgs3}")
        #expect(try Self.definition("expressionReplies", in: tla) == "expressionReplies(msgs4, i) == UNION {(IF m3.type = \"phase1b\" "
            + "/\\ m3.ins = i THEN LET bal5 == m3.bal IN LET val5 == m3.val IN {[bal |-> bal5, val |-> val5]} ELSE {}) : m3 \\in msgs4}")
    }

    @Test("contains with a case pattern is an existential over the tag test and the pattern's comparisons")
    func containsIsExists() throws {
        let tla = try Self.export()
        // `.vote(let ins, b, .prepared)`: `b` and `.prepared` compare; `ins` binds.
        #expect(try Self.definition("voted", in: tla) == "voted(msgs5, i, b) == \\E m4 \\in msgs5 : IF m4.type = \"phase2b\" "
            + "/\\ m4.bal = b /\\ m4.val = \"prepared\" /\\ (LET ins3 == m4.ins IN ins3 = i) THEN LET ins4 == m4.ins IN TRUE ELSE FALSE")
        #expect(try Self.definition("anyVote", in: tla)
            == "anyVote(msgs6, i) == \\E m5 \\in msgs6 : IF m5.type = \"phase2b\" /\\ m5.ins = i THEN TRUE ELSE FALSE")
        #expect(try Self.definition("votes", in: tla)
            == "votes(msgs7, i) == {m6 \\in msgs7 : IF m6.type = \"phase2b\" /\\ m6.ins = i THEN TRUE ELSE FALSE}")
    }

    @Test("a switch case that names several cases, and a payload-free test, are tag tests")
    func multiplePatternCase() throws {
        let tla = try Self.export()
        #expect(try Self.definition("isDecision", in: tla) == "isDecision(m) == IF m.type = \"Commit\" THEN TRUE ELSE "
            + "IF m.type = \"Abort\" THEN TRUE ELSE IF m.type = \"phase1b\" THEN FALSE ELSE FALSE")
        #expect(try Self.definition("isCommit", in: tla) == "isCommit(m) == IF m.type = \"Commit\" THEN TRUE ELSE FALSE")
    }

    @Test("an unsupported pattern shape is a diagnostic", arguments: [
        ("Bool", "switch m { case .promise(i, _, _): true; default: false }", "binds or ignores each payload value"),
        ("Set<Reply>", "Set(msgs.compactMap { m -> Reply? in if i == i, case .promise = m { return nil }; return nil })",
         "one `case` pattern followed by Boolean conditions"),
        ("Set<Reply>", "Set(msgs.compactMap { m in Reply(bal: 0, val: .prepared) })", "compactMap over a set reads a case pattern"),
        ("[Reply]", "msgs.compactMap { m -> Reply? in if case let .promise(_, b, v) = m { return Reply(bal: b, val: v) }; return nil }",
         "compactMap reads a set into a set"),
        ("Bool", "msgs.contains { m in if case .promise(_, _) = m { return true }; return false }", "names 2 payload values"),
    ])
    func unsupportedShapes(result: String, body: String, rule: String) throws {
        let source = """
            @TLAModel
            struct PatternRule {
                enum Manager: CaseIterable, Sendable { case r1, r2 }
                enum Outcome: String, CaseIterable, Sendable { case prepared, aborted }
                enum Message: Hashable, Sendable {
                    case promise(ins: Manager, bal: Int, val: Outcome)
                    case commit
                }
                struct Reply: Hashable, Sendable { let bal: Int; let val: Outcome }
                var msgs: Set<Message> = []
                static func probe(_ msgs: Set<Message>, _ m: Message, _ i: Manager) -> \(result) { \(body) }
                @Action mutating func keep() throws {
                    try #when(Self.probe(msgs, Message.commit, Manager.r1) == Self.probe(msgs, Message.commit, Manager.r1))
                }
            }
            """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        do {
            _ = try ModelSourceCompiler.parseForExpansion(declaration).model
            Issue.record("\(body) compiled")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message.contains(rule), "\(diagnostic.message)")
        }
    }
}
