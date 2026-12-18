import Testing
import SwiftTLACompiler
@testable import SwiftTLAEngineModels

struct AuthoredRunToCompletionTests {
    @Test("the authored program counter drives the same steps as send")
    func runsDependencyOrdering() throws {
        let machine = try DependencyOrder.Machine.makeMachine(configuration: .init(dependencies: [[]]))
        let steps: [(DependencyOrder.Action, DependencyOrder.Location)] = [
            (.scan, .check), (.check, .place), (.place, .advance), (.advance, .advance),
            (.advance, .scan), (.scan, .finish), (.finish, .done)
        ]
        var stepped = machine
        #expect(stepped.state.pc == .scan)
        for (action, nextLocation) in steps {
            try stepped.send(action)
            #expect(stepped.state.pc == nextLocation)
        }

        var run = machine
        #expect(try run.runToCompletion(maximumSteps: steps.count) == steps.count)
        #expect(run.snapshot == stepped.snapshot)
        #expect(run.state.order == [1])
        #expect(try run.enabledActions() == [.Terminating])
        try run.send(.Terminating)
        #expect(run.snapshot == stepped.snapshot)
    }

    @Test("an authored terminal action cannot impose another guard or write state",
          arguments: ["require(value == 0)", "value = 2"])
    func rejectsNonStutteringTerminal(_ statement: String) throws {
        func model(terminalSuffix: String) throws -> CompiledModel {
            try CompiledModel(source: """
                @TLAModel
                struct ExplicitControl {
                    enum Location: String, CaseIterable, Sendable { case start, done }
                    var pc: Location = .start
                    var value: Int = 0

                    @TLAName("Finish") @Action mutating func finish() throws {
                        try require(pc == .start)
                        value = 1
                        pc = .done
                    }

                    @TLAName("Terminating") @Action mutating func terminate() throws {
                        try require(pc == .done)
                        \(terminalSuffix)
                    }
                }
                """, declarationNamed: "ExplicitControl")
        }

        let original = try model(terminalSuffix: "")
        #expect(original.executionReport.runToCompletion == .available)
        #expect(try original.nativeMembers().map(\.description).joined().contains("func runToCompletion("))

        let modified = try model(terminalSuffix: statement)
        #expect(modified.executionReport.runToCompletion == .unavailable(.actionOutsideControl("Terminating")))
        #expect(try !modified.nativeMembers().map(\.description).joined().contains("func runToCompletion("))
    }
}
