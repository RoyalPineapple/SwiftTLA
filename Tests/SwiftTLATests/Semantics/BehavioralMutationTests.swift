import Foundation
import SwiftTLA
import SwiftTLACompiler
import Testing

struct BehavioralMutationTests {
    private func replacing(_ original: String, with replacement: String, in source: String, when mutated: Bool) throws -> String {
        try #require(source.components(separatedBy: original).count == 2)
        return mutated ? source.replacingOccurrences(of: original, with: replacement) : source
    }

    private func clockSource(mutated: Bool) throws -> String {
        let file = packageRoot().appendingPathComponent("Ports/Sources/UpstreamPorts/SpecifyingSystems/HourClock/HourClock.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        return try replacing("hr = hr == 12 ? 1 : hr + 1", with: "hr = hr == 12 ? 2 : hr + 1", in: source, when: mutated)
    }

    @Test("The published HourClock's generated send distinguishes wrapping from twelve to two", arguments: [false, true])
    func nativeHourClockWrapMutation(mutated: Bool) throws {
        let observation = try nativeObservation(source: clockSource(mutated: mutated), packageInternal: true, body: #"""
            var machine = try HourClockModel.Machine.makeMachine(.init(hr: 12))
            try machine.send(.tick)
            let inRange = try machine.violatedInvariants(checking: [.HCini], atLevel: 1).isEmpty
            print("\(machine.state.hr),\(inRange)")
            """#)
        #expect(observation == (mutated ? "2,true" : "1,true"))
    }

    @Test("The emitted HourClock action fails the same exact rollover condition under the mutation",
          .enabled(if: pinnedTLCIsInstalled), arguments: [false, true])
    func configuredHourClockWrapMutation(mutated: Bool) throws {
        let rendered = try CompiledModel(source: clockSource(mutated: mutated), declarationNamed: "HourClockModel").render()
        let action = try #require(rendered.actions.first { $0.sourceName == "HCnxt" }).emittedBaseName
        let bundle = rendered.tlaBundle
        let twelve = smallInt(12, in: bundle)
        let one = smallInt(1, in: bundle)
        try checkFormalMutation(bundle, id: mutated ? "hour-wrap-to-two" : "hour-wrap-to-one", mutated: mutated, body: """
            ProbeInit == Init /\\ hr = \(twelve)
            ProbeNext == (hr = \(twelve)) /\\ \(action)
            AuthoredOutcome == hr \\in {\(twelve), \(one)}
            ExpectedStates == TLCGet("stats").distinct = 2
            """)
    }

    /// Three seats reach 19 states. If a philosopher can eat while a neighbor still holds the left fork, the machine
    /// reaches 287, and neighbors eat together in 9 of them. A separate search outside SwiftTLA gave these counts.
    @Test("The Dining Philosophers machine keeps neighbors from eating together only with the left fork's holder check",
          arguments: [false, true])
    func nativeDiningForkHolderMutation(mutated: Bool) throws {
        let file = packageRoot().appendingPathComponent(
            "Ports/Sources/UpstreamPorts/DiningPhilosophers/DiningPhilosophers.swift")
        let source = try replacing("canEatAtStart = leftFork.holder == process && rightFork", with: "canEatAtStart = rightFork",
            in: String(contentsOf: file, encoding: .utf8), when: mutated)
        let observation = try nativeObservation(source: source, packageInternal: true, body: #"""
            let graph = try DiningPhilosophersModel.Machine.ValidationScenario.run("ThreeSeats",
                configuration: .init(tableSize: 3), checking: [.TypeOK, .ExclusiveAccess]).explore(maximumStates: 1_000)
            let shared = graph.safetyViolations.values.filter { $0 == [.invariant(.ExclusiveAccess)] }
            print("\(graph.transitions.count),\(graph.safetyViolations.count),\(shared.count)")
            """#)
        #expect(observation == (mutated ? "287,9,9" : "19,0,0"))
    }

    private func overflowSource(mutated: Bool) throws -> String {
        try replacing("        count = limit + 1\n", with: "", in: """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct SupersededWriteSeed {
                var count = 0
                var limit = 9_223_372_036_854_775_807

                @Action("advance") mutating func advance() throws {
                    try require(count == 0)
                    count = limit + 1
                    count = 7
                }
            }
            """, when: mutated)
    }

    @Test("Dropping a superseded RHS replaces overflow and rollback with a successful send", arguments: [false, true])
    func nativeOmittedOverflowMutation(mutated: Bool) throws {
        let observation = try nativeObservation(source: overflowSource(mutated: mutated), body: #"""
            var machine = try SupersededWriteSeed.Machine.makeMachine()
            let before = machine.snapshot
            do {
                try machine.send(.advance)
                print("success,\(machine.state.count)")
            } catch NativeMachineEvaluationError.integerOverflow(.addition, let operands) {
                precondition(operands == [Int.max, 1])
                precondition(machine.snapshot == before)
                print("overflow,\(machine.state.count)")
            }
            """#)
        #expect(observation == (mutated ? "success,7" : "overflow,0"))
    }

    @Test("The emitted mutant incorrectly enables the action whose first write overflows",
          .enabled(if: pinnedTLCIsInstalled), arguments: [false, true])
    func configuredOmittedOverflowMutation(mutated: Bool) throws {
        let rendered = try CompiledModel(source: overflowSource(mutated: mutated), declarationNamed: "SupersededWriteSeed").render()
        let action = try #require(rendered.actions.first { $0.sourceName == "advance" }).emittedBaseName
        let bundle = rendered.tlaBundle
        let zero = smallInt(0, in: bundle)
        try checkFormalMutation(bundle, id: mutated ? "dropped-overflow" : "retained-overflow", mutated: mutated, body: """
            ProbeInit == Init
            ProbeNext == \(action)
            AuthoredOutcome == count = \(zero) /\\ ~ENABLED (\(action))
            ExpectedStates == TLCGet("stats").distinct = 1
            """)
    }

    private func continuationSource(mutated: Bool) throws -> String {
        try replacing("        await finish()\n        await cleanup()", with: "        await cleanup()\n        await finish()", in: """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct ContinuationSeed {
                var marker = 0

                @Process static func run() async throws {
                    try await launch()
                    try await finish()
                    try await cleanup()
                }

                mutating func launch() { marker = 1 }
                mutating func finish() { marker = 2 }
                mutating func cleanup() { marker = 3 }
            }
            """, when: mutated)
    }

    @Test("A valid continuation substitution changes the actual destination despite identical public state",
          arguments: [false, true])
    func nativeWrongContinuationMutation(mutated: Bool) throws {
        let observation = try nativeObservation(source: continuationSource(mutated: mutated), body: #"""
            var machine = try ContinuationSeed.Machine.makeMachine()
            try machine.send(.launch)
            let key = TLAStateProjection.Token(validating: "pc")!
            guard case .string(let position)? = try machine.formalProjection(of: machine.snapshot).value(for: key) else {
                preconditionFailure("Missing process position")
            }
            print("\(machine.state.marker),\(position)")
            """#)
        #expect(observation == (mutated ? "1,cleanup" : "1,finish"))
    }

    @Test("The emitted continuation mutant leaves the public field correct and violates the expected position",
          .enabled(if: pinnedTLCIsInstalled), arguments: [false, true])
    func configuredWrongContinuationMutation(mutated: Bool) throws {
        let rendered = try CompiledModel(source: continuationSource(mutated: mutated), declarationNamed: "ContinuationSeed").render()
        let action = try #require(rendered.actions.first { $0.sourceName == "launch" }).emittedBaseName
        let bundle = rendered.tlaBundle
        let zero = smallInt(0, in: bundle)
        let one = smallInt(1, in: bundle)
        try checkFormalMutation(bundle, id: mutated ? "wrong-continuation" : "authored-continuation", mutated: mutated, body: #"""
            ProbeInit == Init
            ProbeNext == \#(action)
            AuthoredOutcome == (pc = "launch" /\ marker = \#(zero)) \/ (pc = "finish" /\ marker = \#(one))
            ExpectedStates == TLCGet("stats").distinct = 2
            """#)
    }

    private func nativeObservation(source: String, packageInternal: Bool = false, body: String) throws -> String {
        let client = """
            import SwiftTLA

            @main struct ReadOutcome {
                static func main() throws {
                    \(body)
                }
            }
            """
        let result = try runExternalGeneratedConsumer(files: [("Model.swift", source), ("ReadOutcome.swift", client)],
            packageInternal: packageInternal)
        try #require(result.status == 0, "\(result.output)")
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// These small, nonnegative test integers occupy only the low limb of the public TLC wire format.
    private func smallInt(_ value: Int, in bundle: TLAModuleBundle) -> String {
        bundle.usesConfiguredInt64 ? #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, \#(value)>>"# : String(value)
    }

    private func checkFormalMutation(_ bundle: TLAModuleBundle, id: String, mutated: Bool, body: String) throws {
        guard case let .compiled(_, _, imports) = bundle.provenance else {
            Issue.record("Expected the compiler's declared import edges")
            return
        }
        let probe = "MutationProbe"
        let source = """
            ---- MODULE \(probe) ----
            EXTENDS \(bundle.root.name), TLC
            \(body)
            ====
            """
        let cfg = """
            INIT ProbeInit
            NEXT ProbeNext
            CHECK_DEADLOCK FALSE
            INVARIANT AuthoredOutcome
            POSTCONDITION ExpectedStates
            """
        let result = try pinnedTLCRun(modules: bundle.files.map { ($0.name, $0.tla) } + [(probe, source)],
            root: probe, cfg: cfg, id: id, dependencies: imports + [
                .init(importingModule: probe, importedModule: bundle.root.name, structuralPath: [])
            ])
        #expect(result.outcome == (mutated ? .safetyViolation : .completed), "\(result.output)")
        if mutated {
            #expect(result.output.contains("Invariant AuthoredOutcome is violated"), "\(result.output)")
        }
        print("Semantic probe · \(id) · TLC=\(result.outcome)")
    }
}
