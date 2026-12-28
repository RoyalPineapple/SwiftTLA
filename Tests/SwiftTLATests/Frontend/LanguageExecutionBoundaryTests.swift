import SwiftParser
import SwiftSyntax
import SwiftTLA
import ModelRunSupport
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

    #if os(macOS) || os(Linux)
    /// `1...limit` with `limit` 0 is a reversed range, which stops the process as plain Swift does: the check catches the
    /// stop in a child process.
    @Test("A reversed model range stops the process")
    func reversedChoiceRange() async {
        expectTrap(.range, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let empty = try LanguageExecutionBoundaryModel.Machine.makeMachine(.init(limit: 0, key: 1, table: [1: 8], value: 0))
            guard empty.state.limit == 0 else { return }
            try atTrap { try empty.successors(for: .pick) }
        })
    }

    /// `table[key]!` with a key the table does not hold unwraps nil, which stops the process.
    @Test("A reached read of a missing key stops the process")
    func missingKeyStops() async {
        expectTrap(.unwrap, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let missing = try LanguageExecutionBoundaryModel.Machine.makeMachine(.init(limit: 1, key: 2, table: [1: 8], value: 0))
            guard missing.state.table[missing.state.key] == nil else { return }
            try atTrap { try missing.successors(for: .read) }
        })
    }
    #endif

    @Test("A preceding guard suppresses a read of a missing key")
    func missingOrSkippedKey() throws {
        typealias Machine = LanguageExecutionBoundaryModel.Machine
        var missing = try Machine.makeMachine(.init(limit: 1, key: 2, table: [1: 8], value: 0))
        let entry = missing.snapshot
        #expect(try !missing.isEnabled(.guardedRead))
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "key == 1 does not hold")) { try missing.step(.guardedRead) }
        #expect(missing.snapshot == entry)

        var found = try Machine.makeMachine(.init(limit: 1, key: 1, table: [1: 8], value: 0))
        try found.step(.read)
        #expect(found.state.value == 8)
    }

    @Test("A procedure cannot await an ordinary async method")
    func rejectsSuspension() throws {
        let source = """
            @TLAModel struct SuspendedTurn {
                private(set) var value: Int = 0
                @Process private static func run() async throws { try await update() }
                private mutating func update() async { await wait() }
                private func wait() async {}
            }
            """
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        do {
            _ = try ModelSourceCompiler.parseForExpansion(model).model
            Issue.record("Compiled an arbitrary async call inside a turn")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message == "A procedure awaits only the model's synchronous steps and other procedures.")
            #expect(diagnostic.source.contains("await wait()"))
        }
    }
}
