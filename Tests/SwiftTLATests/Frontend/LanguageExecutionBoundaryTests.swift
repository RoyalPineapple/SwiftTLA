import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

struct LanguageExecutionBoundaryTests {
    @Test("A reversed model range is empty and contributes no transition")
    func reversedChoiceRange() throws {
        typealias Machine = LanguageExecutionBoundaryModel.Machine
        var empty = try Machine.makeMachine(.init(limit: 0, key: 1, table: [1: 8], value: 0))
        let entry = empty.snapshot
        #expect(try !empty.isEnabled(.pick))
        #expect(try empty.successors(for: .pick).isEmpty)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try empty.send(.pick) }
        #expect(empty.snapshot == entry)

        var singleton = try Machine.makeMachine(.init(limit: 1, key: 1, table: [1: 8], value: 0))
        #expect(try singleton.isEnabled(.pick))
        #expect(try singleton.successors(for: .pick).map(\.state.value) == [1])
        try singleton.send(.pick)
        #expect(singleton.state.value == 1)
    }

    @Test("A reached missing key fails and a preceding guard suppresses the read")
    func missingOrSkippedKey() throws {
        typealias Machine = LanguageExecutionBoundaryModel.Machine
        var missing = try Machine.makeMachine(.init(limit: 1, key: 2, table: [1: 8], value: 0))
        let entry = missing.snapshot
        #expect(throws: NativeMachineEvaluationError.functionArgumentOutsideDomain) { try missing.send(.read) }
        #expect(missing.snapshot == entry)
        #expect(try !missing.isEnabled(.guardedRead))
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try missing.send(.guardedRead) }
        #expect(missing.snapshot == entry)

        var found = try Machine.makeMachine(.init(limit: 1, key: 1, table: [1: 8], value: 0))
        try found.send(.read)
        #expect(found.state.value == 8)
    }

    @Test("An ordinary async call cannot suspend an atomic process turn")
    func rejectsSuspension() throws {
        let source = """
            @TLAModel struct SuspendedTurn {
                var value: Int = 0
                @Process static func run() async throws { try await update() }
                mutating func update() async { await wait() }
                func wait() async {}
            }
            """
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        do {
            _ = try ModelSourceCompiler.parseAndVerify(model)
            Issue.record("Compiled an arbitrary async call inside a turn")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message == "Only a call to a declared @Procedure may be awaited inside a turn.")
            #expect(diagnostic.source.contains("await wait()"))
        }
    }
}
