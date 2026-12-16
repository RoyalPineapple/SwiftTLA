import Foundation
import SwiftParser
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
        try compiledFixture(Model.self, in: fixture).render().tlaBundle.root.tla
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

        let graph = try Model.Machine.ValidationScenario.run(
            "patterns", checking: Set(Model.Machine.Property.allCases)).explore(maximumStates: 1_000)
        #expect(graph.safetyViolations.isEmpty, "\(graph.safetyViolations)")
        #expect(graph.transitions.count == 10)
    }

    @Test("compactMap with a case pattern is a set map over the members that pass the tag test")
    func compactMapIsFilterThenMap() throws {
        let tla = try Self.export()
        let projection = "(CASE (m).type = \"phase1b\" -> (LET bal == (m).bal val == (m).val IN [bal |-> bal, val |-> val]))"
        #expect(try Self.definition("replies", in: tla) == "replies(msgs_1, i) == {\(projection) : m \\in {m \\in msgs_1 : "
            + "(((m).type = \"phase1b\" /\\ (LET ins == (m).ins IN (ins = i))))}}")
        // `guard case .promise(i, let bal, let val) = m, bal >= 0`: the compared value has a name of its own.
        #expect(try Self.definition("guardedReplies", in: tla) == "guardedReplies(msgs_1, i) == {\(projection) : "
            + "m \\in {m \\in msgs_1 : (((m).type = \"phase1b\" /\\ (LET ins == (m).ins bal == (m).bal IN "
            + "(IF (ins = i) THEN (bal >= 0) ELSE FALSE))))}}")
        // The `if case` expression in the closure means the same.
        #expect(try Self.definition("expressionReplies", in: tla)
            == (try Self.definition("replies", in: tla)).replacingOccurrences(of: "replies", with: "expressionReplies"))
    }

    @Test("contains with a case pattern is an existential over the tag test and the pattern's comparisons")
    func containsIsExists() throws {
        let tla = try Self.export()
        // `.vote(let ins, b, .prepared)`: `b` and `.prepared` compare; `ins` binds.
        #expect(try Self.definition("voted", in: tla) == "voted(msgs_1, i, b) == (\\E m \\in msgs_1 : (((m).type = \"phase2b\" "
            + "/\\ (LET ins == (m).ins bal == (m).bal val == (m).val IN "
            + "(IF (IF (bal = b) THEN (val = \"prepared\") ELSE FALSE) THEN (ins = i) ELSE FALSE)))))")
        #expect(try Self.definition("anyVote", in: tla)
            == "anyVote(msgs_1, i) == (\\E m \\in msgs_1 : (((m).type = \"phase2b\" /\\ (LET ins == (m).ins IN (ins = i)))))")
        #expect(try Self.definition("votes", in: tla)
            == "votes(msgs_1, i) == {m \\in msgs_1 : (((m).type = \"phase2b\" /\\ (LET ins == (m).ins IN (ins = i))))}")
    }

    @Test("a switch case that names several cases, and a payload-free test, are tag tests")
    func multiplePatternCase() throws {
        let tla = try Self.export()
        #expect(try Self.definition("isDecision", in: tla) == "isDecision(m) == ((m).type = \"Commit\" \\/ (m).type = \"Abort\")")
        #expect(try Self.definition("isCommit", in: tla) == "isCommit(m) == ((m).type = \"Commit\")")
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
            enum PatternRule {
                enum Manager: CaseIterable, Sendable { case r1, r2 }
                enum Outcome: String, CaseIterable, Sendable { case prepared, aborted }
                enum Message: Hashable, Sendable {
                    case promise(ins: Manager, bal: Int, val: Outcome)
                    case commit
                }
                struct Reply: Hashable, Sendable { let bal: Int; let val: Outcome }
                struct State { var msgs: Set<Message> = Set<Message>() }
                enum Action: String, CaseIterable, Sendable { case keep }
                static func probe(_ msgs: Set<Message>, _ m: Message, _ i: Manager) -> \(result) { \(body) }
                static var spec: TLASpec {
                    #spec(State.self, actions: Action.self) { state in
                        Do(Action.keep) { Guard(probe(state.msgs, Message.commit, Manager.r1) == probe(state.msgs, Message.commit, Manager.r1)) }
                    }
                }
            }
            """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(EnumDeclSyntax.self))
        do {
            _ = try ModelSourceCompiler.parseAndVerify(declaration)
            Issue.record("\(body) compiled")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message.contains(rule), "\(diagnostic.message)")
        }
    }
}
