import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

struct LanguageExecutionBoundaryTests {
    @Test("A one-value model range contributes one transition")
    func singletonChoiceRange() throws {
        typealias Machine = LanguageExecutionBoundaryModel.Machine
        var singleton = try Machine.makeMachine(.init(limit: 1, key: 1, table: [1: 8], value: 0))
        #expect(try singleton.isEnabled(.pick))
        #expect(try singleton.successors(for: .pick).map(\.state.value) == [1])
        try singleton.step(.pick)
        #expect(singleton.state.value == 1)
    }

    @Test("A preceding guard suppresses a read of a missing key")
    func missingOrSkippedKey() throws {
        typealias Machine = LanguageExecutionBoundaryModel.Machine
        var missing = try Machine.makeMachine(.init(limit: 1, key: 2, table: [1: 8], value: 0))
        let entry = missing.snapshot
        #expect(try !missing.isEnabled(.guardedRead))
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try missing.step(.guardedRead) }
        #expect(missing.snapshot == entry)

        var found = try Machine.makeMachine(.init(limit: 1, key: 1, table: [1: 8], value: 0))
        try found.step(.read)
        #expect(found.state.value == 8)
    }

    @Test("A procedure cannot await an ordinary async method")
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
            #expect(diagnostic.message == "A procedure awaits only the model's synchronous steps and other procedures.")
            #expect(diagnostic.source.contains("await wait()"))
        }
    }
}
