import Foundation
import SwiftSyntax
import SwiftTLA
import SwiftTLAExport
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

/// A right fold evaluates the suffix before the head. A left fold uses the
/// reversed input with the opposite parameter order.
@Suite("Sequence folds preserve traversal and outcomes in TLA+")
struct SequenceFoldExportTests {
    static let model = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct SequenceFoldModel {
            private(set) var values: [Bool] = [true, false, true]
            private(set) var total: Bool = false

            @Action mutating func fold() {
                total = values.foldRight(false) { item, total in item == total }
            }
        }
        """

    static func occurrences(of text: String, in source: String) -> Int {
        source.components(separatedBy: text).count - 1
    }

    static func port(_ path: String) -> URL {
        packageRoot().appendingPathComponent("Examples/Sources/UpstreamPorts/\(path)")
    }

    static func configuration(_ entries: [(String, TLAValue)]) throws -> TLAStateProjection {
        try TLAStateProjection(validating: entries.map { name, value in
            .init(token: try #require(TLAStateProjection.Token(validating: name)), value: value)
        })
    }

    @Test("A fold binds the recursive result before combining it with the head")
    func sequenceFold() throws {
        let tla = try checkedModel(source: Self.model, declaration: "SequenceFoldModel").exported().tla
        #expect(tla.contains("IF Len(items) = 0 THEN seed ELSE LET item == items[0 + 1] IN "
            + "LET total2 == SwiftSequenceFold0(SubSeq(items, 2, Len(items)), seed) IN item = total2"))
        #expect(tla.contains("total' = SwiftSequenceFold0(values, FALSE)"))
        #expect(Self.occurrences(of: "RECURSIVE SwiftSequenceFold0(_, _)", in: tla) == 1)
    }

    @Test("The recursive operator and the closure do not shadow state or each other")
    func definitionAvoidsDeclaredNames() throws {
        let source = Self.model.replacingOccurrences(of: "values", with: "items")
            .replacingOccurrences(of: "item, total in item == total", with: "items, seed in items == seed")
        let tla = try checkedModel(source: source, declaration: "SequenceFoldModel").exported().tla
        #expect(tla.contains("VARIABLES items, total"))
        #expect(tla.contains("SwiftSequenceFold0(items3, seed) == IF Len(items3) = 0 THEN seed"))
        #expect(tla.contains("LET items2 == items3[0 + 1] IN LET seed2 == SwiftSequenceFold0(SubSeq(items3, 2, Len(items3)), seed) IN items2 = seed2"))
        #expect(tla.contains("total' = SwiftSequenceFold0(items, FALSE)"))
    }

    @Test("Tower of Hanoi keeps each of its three folds and their distinct seeds")
    func towerOfHanoi() throws {
        let source = try String(contentsOf: Self.port("tower_of_hanoi/TowerOfHanoi.swift"), encoding: .utf8)
        let tla = try checkedModel(source: source, declaration: "TowerOfHanoiModel").exported().tla
        #expect(tla.contains("SwiftSequenceFold0(SwiftRepeated(2, rank - 1), 1)"))
        #expect(tla.contains("IN factor * total"))
        #expect(tla.contains("mask(count) == SwiftSequenceFold1(bits(count), 0)"))
        #expect(tla.contains("IN diskBit + total2"))
        #expect(tla.contains("Inv == SwiftSequenceFold2(towers, 0) = allDisksMask"))
        #expect(tla.contains("IN tower + total3"))
    }

    @Test("Chameneos counts each meeting once in its total")
    func chameneos() throws {
        let source = try String(contentsOf: Self.port("Chameneos/Chameneos.swift"), encoding: .utf8)
        let tla = try checkedModel(source: source, declaration: "ChameneosModel").exported().tla
        #expect(tla.contains("LET total == SwiftSequenceFold0(meetings, 0)"))
        #expect(tla.contains("IN count + accumulated"))
        #expect(Self.occurrences(of: "RECURSIVE SwiftSequenceFold0(_, _)", in: tla) == 1)
    }

    static let refinement = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct TotalTarget {
            private(set) var value: Int = 0

            @Action mutating func advance() throws {
                try #when(value == 0)
                value = 3
            }
        }

        @TLAModel
        struct ListSource {
            private(set) var values: [Int] = []

            @Action mutating func advance() throws {
                try #when(values.count == 0)
                values = [1, 2]
            }

            @TLAName("Total") @Refinement var abstract: TotalTarget {
                TotalTarget(value: values.foldRight(0) { item, total in item + total })
            }
        }
        """

    @Test("A fold used only by the mapping is declared in the root module")
    func foldInRefinementMapping() throws {
        let tla = try checkedModel(source: Self.refinement, declaration: "ListSource").exported().tla
        #expect(tla.contains("Total_target == INSTANCE TotalTarget WITH value <- SwiftSequenceFold0(values, 0)"))
        #expect(tla.contains("Total_defined == SwiftSequenceFold0_defined(values, 0)"))
        #expect(Self.occurrences(of: "RECURSIVE SwiftSequenceFold0(_, _)", in: tla) == 1)
    }
}

extension SequenceFoldExportTests {
    private func foldTurn<Fixture: CheckableModel>(_ fixture: Fixture.Type) throws -> CheckedTurn {
        let name = String(describing: fixture)
        let file = "ArrayValueFixtures.swift"
        let declaration = try fixtureDeclaration(of: name, in: file)
        return try CheckedTurn(source: declaration.description, declaration: name, file: file,
            identity: CompilationIdentity(value: Fixture.Machine._compilationIdentity))
    }

    @Test("Both sum actions guard the first overflowing combination in their own traversal order")
    func checkedSumDirections() throws {
        let turn = try foldTurn(SequenceDirectionMachine.self)
        let module = turn.bundle.tla
        #expect(turn.bundle.usesConfiguredInt64)
        for (index, action, input) in [(2, "sumLeft", "SwiftReversed(values)"), (3, "sumRight", "values")] {
            let safe = try turn.safety(action)
            #expect(module.contains("\(action) == IF \(safe) THEN"))
            #expect(module.contains("\(safe) == SwiftSequenceFold\(index)_defined(\(input), "))
            let line = try #require(module.split(separator: "\n").first { $0.hasPrefix("SwiftSequenceFold\(index)_defined(items, seed) ==") })
            #expect(line.contains("__SwiftIntCanAdd"))
            #expect(line.contains("SwiftSequenceFold\(index)_defined(SubSeq(items, 2, Len(items)), seed)"))
        }
    }

    @Test("Pinned TLC checks the two orders at the Int64 boundary", .enabled(if: pinnedTLCIsInstalled))
    func reversedSequenceExchangesForwardAndBackwardFailure() throws {
        let bundle = try foldTurn(SequenceDirectionMachine.self).bundle
        try #require(bundle.usesConfiguredInt64)
        func number(_ value: Int) -> String { ConfiguredInt64.literal(value) }
        let definitions = """
            ProbeInput == <<\(number(1)), \(number(2)), \(number(3))>>
            ProbeForward == <<\(number(Int.max)), \(number(1)), \(number(-1))>>
            ProbeBackward == <<\(number(-1)), \(number(1)), \(number(Int.max))>>
            ProbeNext == IF values = ProbeInput THEN prepareOverflow \\/ prepareReversedOverflow
                         ELSE IF result = \(number(0)) THEN sumLeft \\/ sumRight ELSE FALSE
            Expected == IF values = ProbeForward THEN ~ENABLED sumLeft /\\ ENABLED sumRight /\\ result \\in {\(number(0)), \(number(Int.max))}
                        ELSE IF values = ProbeBackward THEN ENABLED sumLeft /\\ ~ENABLED sumRight /\\ result \\in {\(number(0)), \(number(Int.max))}
                        ELSE values = ProbeInput /\\ result = \(number(0))
            """
        let outcome = try runDirectionProbe(bundle, probe: "ReversedCheckedFoldProbe", definitions: definitions)
        #expect(outcome.outcome == .completed, "\(outcome.output)")
    }

    @Test("The two folds guard different traversals before committing their result")
    func remainderGuards() throws {
        let turn = try foldTurn(SequenceModuloDirectionMachine.self)
        let left = try turn.safety("foldLeft")
        let right = try turn.safety("foldRight")
        #expect(left != "TRUE" && right != "TRUE" && left != right)
        #expect(turn.bundle.tla.contains("foldLeft == IF \(left) THEN"))
        #expect(turn.bundle.tla.contains("foldRight == IF \(right) THEN"))
        #expect(turn.bundle.tla.contains("SwiftReversed(values)"))
    }

    @Test("Stock TLC and Swift agree on which remainder fold reaches a zero accumulator",
          .enabled(if: pinnedTLCIsInstalled))
    func reversingRemainderFoldExchangesCommitAndRefusal() throws {
        typealias Model = SequenceModuloDirectionMachine
        let cases: [(Model.Action, Model.Action, Model.Action)] = [
            (.prepareForward, .foldLeft, .foldRight), (.prepareBackward, .foldRight, .foldLeft)
        ]
        // The other fold reaches `x % 0`, which traps in the author's method; SequenceFoldExportTrapTests covers it.
        for (prepare, succeeds, _) in cases {
            var machine = try Model.Machine.makeMachine()
            try machine.send(prepare)
            try machine.send(succeeds)
            #expect(machine.state.result == 0)
        }
        let turn = try foldTurn(SequenceModuloDirectionMachine.self)
        let leftSafe = try turn.safety("foldLeft")
        let rightSafe = try turn.safety("foldRight")
        let definitions = """
            ProbeInput == <<1, 2, 3>>
            ProbeForward == <<2, 3, 4>>
            ProbeBackward == <<4, 3, 2>>
            ProbeNext == IF values = ProbeInput THEN prepareForward \\/ prepareBackward
                         ELSE IF result = -1 THEN foldLeft \\/ foldRight ELSE FALSE
            Expected == IF values = ProbeForward THEN
                              ENABLED foldLeft /\\ ~ENABLED foldRight /\\ \(leftSafe) /\\ ~\(rightSafe) /\\ result \\in {-1, 0}
                        ELSE IF values = ProbeBackward THEN
                              ~ENABLED foldLeft /\\ ENABLED foldRight /\\ ~\(leftSafe) /\\ \(rightSafe) /\\ result \\in {-1, 0}
                        ELSE values = ProbeInput /\\ result = -1
            """
        let outcome = try runDirectionProbe(turn.bundle, probe: "ReversedModuloFoldProbe", definitions: definitions)
        #expect(outcome.outcome == .completed, "\(outcome.output)")
    }

    private func runDirectionProbe(_ bundle: TLAModuleBundle, probe: String, definitions: String)
        throws -> (outcome: TLCExecutionOutcome, output: String) {
        let source = """
            ---- MODULE \(probe) ----
            EXTENDS \(bundle.root.name), TLC
            \(definitions)
            ExpectedStates == TLCGet("stats").distinct = 5
            ====
            """
        let cfg = """
            INIT Init
            NEXT ProbeNext
            CHECK_DEADLOCK FALSE
            INVARIANT Expected
            POSTCONDITION ExpectedStates
            """
        var dependencies: [TLAModuleBundle.ModuleDependency] = [
            .init(importingModule: probe, importedModule: bundle.root.name, structuralPath: [])
        ]
        if case .compiled(_, _, let imports) = bundle.provenance { dependencies += imports }
        return try pinnedTLCRun(modules: bundle.files.map { ($0.name, $0.tla) } + [(probe, source)],
            root: probe, cfg: cfg, id: probe, dependencies: dependencies)
    }
}

extension SequenceFoldExportTests {
    @Test("The two traversals of [true, false] differ in both the generated machine and TLC",
          .enabled(if: pinnedTLCIsInstalled))
    func flagFoldDirections() throws {
        var machine = try FlagFoldMachine.Machine.makeMachine()
        try machine.send(.scan)
        #expect(machine.state.finished)
        #expect(!machine.state.forward)
        #expect(machine.state.backward)

        let turn = try CheckedTurn(machine: FlagFoldMachine.Machine.self, in: "ArrayValueFixtures.swift")
        let name = try #require(TLAName("Directions"))
        let bundle = try turn.exported.comparisonBundle(checking: [name], checkDeadlock: false)
        let (count, output) = try pinnedTLCDistinctStates(bundle, id: "sequence-fold-directions")
        #expect(count == 2, "\(output)")
    }
}

extension SequenceFoldExportTests {
    private func checkedFold(input: [Int]) throws -> RenderedSpecification {
        let configuration = try Self.configuration([("input", .tuple(input.map(TLAValue.int)))])
        return try compiledFixture(CheckedSequenceFoldMachine.self, in: "ArrayValueFixtures.swift")
            .render(configuration: configuration)
    }

    @Test("Lowering rejects a fold with no accumulator parameter")
    func requiresTwoFoldParameters() throws {
        let fold = StateExpr.foldFunction(.init(parameters: ["item"], body: .variable("item")),
            initial: .int(3), sequence: .tupleLiteral([.int(8)]))
        let spec = canonicalTestSpec(variables: [("result", .value(.int(0)))],
            actions: [("assignFold", .assign(.named("result"), fold), [])])
        do {
            _ = try spec.compile()
            Issue.record("A one-parameter fold reached the IR")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.stage == .lowering)
            #expect(diagnostic.path == "nativeMachine.fold")
            #expect(diagnostic.actual == "expected two lambda parameters")
        }
    }

    @Test("Fallible fold assignments and lexical bindings use one returned cell")
    func checkedFoldUsesOneCell() throws {
        let lambda = FormalLambda(parameters: ["item", "accumulated"],
            body: .swiftRemainder(.variable("item"), .variable("accumulated")))
        let fold = StateExpr.foldFunction(lambda, initial: .int(3), sequence: .variable("values"))
        let rawAssignment = try canonicalTestSpec(
            variables: [("values", .value(.tuple([.int(11), .int(8)]))), ("result", .value(.int(0)))],
            actions: [("assignFold", .assign(.named("result"), fold), [])]
        ).compile().productExport().tlaBundle.tla
        let scheduled = try checkedFold(input: [11, 8]).tlaBundle.tla
        for (action, module) in [("assignFold", rawAssignment), ("direct", scheduled), ("captured", scheduled)] {
            let definition = try #require(module.split(whereSeparator: \.isNewline).first { $0.hasPrefix("\(action) == ") })
            #expect(Self.occurrences(of: "[site |-> 0, operands", in: String(definition)) == 2)
            #expect(!definition.contains("FoldRight("))
            #expect(definition.contains(".site = 0"))
            #expect(definition.contains(".value"))
        }
    }

    @Test("A fold evaluates its checked starting value even when the combination ignores it")
    func foldChecksUnusedStartingValue() throws {
        let combination = FormalLambda(parameters: ["item", "accumulated"], body: .variable("item"))
        let initial = StateExpr.add(.variable("base"), .int(1))
        let fold = StateExpr.foldFunction(combination, initial: initial, sequence: .variable("values"))
        let rendered = try canonicalTestSpec(
            variables: [("base", .value(.int(Int.max))), ("values", .value(.tuple([.int(7)]))),
                        ("result", .value(.int(0)))],
            actions: [("assignFold", .assign(.named("result"), fold), [])]
        ).compile().productExport()
        let lines = rendered.tlaBundle.tla.split(whereSeparator: \.isNewline)
        let assignment = try #require(lines.first { $0.hasPrefix("assignFold == ") })
        #expect(assignment.contains("IF "))
        #expect(assignment.contains("FoldRight(LAMBDA"))
        #expect(lines.contains { $0.hasPrefix("__SwiftTLAOverflowFailure0 == ") })
        #expect(lines.contains("__SwiftTLAOverflowOperands0 == <<base, 1>>"))
    }

    @Test("The intrinsic fold commits its right-to-left result or reports its reached remainder error",
          .enabled(if: pinnedTLCIsInstalled))
    func checkedFoldSuccessAndFailure() throws {
        for action in [CheckedSequenceFoldMachine.Action.direct, .captured] {
            var success = try CheckedSequenceFoldMachine.Machine.makeMachine(configuration: .init(input: [11, 8]))
            try success.send(action)
            #expect(success.state.result == 1) // 11 % (8 % 3)
        }
        // Input [11, 9] reaches `11 % 0`, which traps in the author's method; SequenceFoldExportTrapTests covers it.
        let (count, output) = try pinnedTLCDistinctStates(checkedFold(input: [11, 8]), id: "checked-fold-success")
        #expect(count == 2, "\(output)")

        let failure = try checkedFold(input: [11, 9]).tlaBundle
        let lines = failure.tla.split(whereSeparator: \.isNewline)
        let predicates = lines.filter { $0.hasPrefix("__SwiftTLADivisionByZeroFailure") }
        let divisors = lines.filter { $0.hasPrefix("__SwiftTLADivisionByZeroDivisor") }
        try #require(predicates.count == 2 && divisors.count == 2)
        let diagnostics = try (predicates + divisors).enumerated().map { index, definition in
            let name = try #require(definition.split(separator: " ").first)
            return index < predicates.count ? String(name) : "\(name) = 0"
        }
        // Check the emitted action and diagnostic definitions in their own module.
        let terminator = try #require(failure.tla.range(of: "\n====\n", options: .backwards))
        let probe = """
        \(failure.tla[..<terminator.lowerBound])
        FoldFailure == IF \(diagnostics.joined(separator: " /\\ "))
                      THEN ~ENABLED (direct) /\\ ~ENABLED (captured) ELSE FALSE
        ====
        """
        let config = failure.cfg.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("CONSTANT ") }
            .map(String.init).joined(separator: "\n")
        let dependencies: [TLAModuleBundle.ModuleDependency]
        switch failure.provenance {
        case .compiled(_, _, let edges), .external(let edges): dependencies = edges
        }
        let (outcome, diagnostic) = try pinnedTLCRun(
            modules: failure.imports.map { ($0.name, $0.tla) } + [(failure.root.name, probe)],
            root: failure.root.name, cfg: config + "\nINIT Init\nNEXT Next\nINVARIANT FoldFailure\nCHECK_DEADLOCK FALSE\n",
            id: "checked-fold-failure", dependencies: dependencies)
        #expect(outcome == .completed, "\(diagnostic)")
        #expect(diagnostic.contains("1 distinct states found"), "\(diagnostic)")
    }
}

// A remainder by zero in the author's method stops the program, as it does in the app.
// Each check runs in a child process. A thrown error returns normally, so only a stop of the process fails the child.
#if os(macOS) || os(Linux)
struct SequenceFoldExportTrapTests {
    @Test("a remainder fold that reaches a zero accumulator stops the process")
    func remainderFoldStops() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? SequenceModuloDirectionMachine.Machine.makeMachine()
            _ = try? machine?.send(.prepareForward)
            _ = try? machine?.send(.foldRight)
        }
        await #expect(processExitsWith: .failure) {
            var machine = try? SequenceModuloDirectionMachine.Machine.makeMachine()
            _ = try? machine?.send(.prepareBackward)
            _ = try? machine?.send(.foldLeft)
        }
        await #expect(processExitsWith: .failure) {
            var machine = try? CheckedSequenceFoldMachine.Machine.makeMachine(configuration: .init(input: [11, 9]))
            _ = try? machine?.send(.direct)
        }
        await #expect(processExitsWith: .failure) {
            var machine = try? CheckedSequenceFoldMachine.Machine.makeMachine(configuration: .init(input: [11, 9]))
            _ = try? machine?.send(.captured)
        }
    }
}
#endif
