import Testing
import SwiftTLACompiler
@testable import SwiftTLAEngineModels

struct AuthoredRunToCompletionTests {
    @Test("the process position drives the same steps as stepping each named step")
    func runsDependencyOrdering() throws {
        let machine = try DependencyOrder(configuredWith: .init(dependencies: [[]]))
        // Each named step, and the one step the process awaits after it; `.Terminating` once it has finished.
        let steps: [(DependencyOrder.Action, DependencyOrder.Action)] = [
            (.placeFirstReady, .placeFirstReady), (.placeFirstReady, .startCycle), (.startCycle, .Terminating)
        ]
        var stepped = machine
        #expect(try stepped.enabledActions() == [.placeFirstReady])
        for (action, next) in steps {
            try stepped.step(action)
            #expect(try stepped.enabledActions() == [next])
        }

        var run = machine
        #expect(try run.runToCompletion(maximumSteps: steps.count) == steps.count)
        #expect(run.snapshot == stepped.snapshot)
        #expect(run.order == [1])
        #expect(try run.enabledActions() == [.Terminating])
        try run.step(.Terminating)
        #expect(run.snapshot == stepped.snapshot)
    }

    @Test("an authored terminal action cannot impose another guard or write state",
          arguments: ["try #when(value == 0)", "value = 2"])
    func rejectsNonStutteringTerminal(_ statement: String) throws {
        func model(terminalSuffix: String) throws -> CompiledModel {
            try CompiledModel(source: """
                @TLAModel
                struct ExplicitControl {
                    enum Location: String, CaseIterable, Sendable { case start, done }
                    private(set) var pc: Location = .start
                    private(set) var value: Int = 0

                    @TLAName("Finish") @Action mutating func finish() throws {
                        try #when(pc == .start)
                        value = 1
                        pc = .done
                    }

                    @TLAName("Terminating") @Action mutating func terminate() throws {
                        try #when(pc == .done)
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
