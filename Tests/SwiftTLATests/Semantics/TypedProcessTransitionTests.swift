import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLA
import SwiftTLAModelExpansion
import Testing
@testable import SwiftTLACompiler

struct TypedProcessTransitionTests {
    private let fixture = "TypedProcessTransitionFixtures.swift"
    private let modelName = "TypedCustomerTurn"

    @Test("The customer process exposes the same complete turn to public send and native checking")
    func customerTurnClient() throws {
        let source = try String(contentsOf: testSourceFile(fixture), encoding: .utf8)
        let result = try runClient(source)
        try #require(result.status == 0, "\(result.output)")
        #expect(result.output.split(whereSeparator: \.isNewline).map(String.init) == [
            "customer oracle: two starts, collect and finish once, terminal self-loop, ordered overflow without successor"
        ])
    }

    @Test("Pinned TLC sees the customer turns, their control locations, and the same earlier write on overflow",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredCustomerTurns() throws {
        let model = try compiledFixture(TypedCustomerTurn.self, in: fixture)
        let rendered = try model.render()
        let bundle = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        try #require(bundle.usesConfiguredInt64)
        guard case let .compiled(_, _, imports) = bundle.provenance else {
            Issue.record("Expected compilation provenance for the customer's actual TLC inputs")
            return
        }
        let collect = try #require(rendered.actions.first { $0.sourceName == "collect" && $0.arguments.isEmpty })
        let finish = try #require(rendered.actions.first { $0.sourceName == "finish" && $0.arguments.isEmpty })
        let terminating = try #require(rendered.actions.first { $0.sourceName == "Terminating" && $0.arguments.isEmpty })
        let module = try model.program.renderModule()
        let sites = try #require(module.orderedActionFailures[collect.emittedBaseName])
        try #require(sites.count == 1)
        let failure = try #require(sites.first)
        let operands = try #require(failure.operands)
        try #require(failure.operation == "addition")
        let prefix = failure.predicate.replacingOccurrences(of: "OverflowFailure", with: "OverflowBefore")
        try #require(prefix != failure.predicate)
        let n = ConfiguredInt64.literal
        let wrapper = "TypedCustomerTurnContract"
        let probe = #"""
            ---- MODULE \#(wrapper) ----
            EXTENDS \#(bundle.root.name), TLC
            ReachesOverflow == pc = "collect" /\ ticket = \#(n(Int.max))
            ExpectedSnapshot ==
                /\ ticket \in {\#(n(7)), \#(n(Int.max))}
                /\ (CASE pc = "collect" -> receipt = \#(n(0)) /\ trail = \#(n(0))
                      [] pc = "finish" -> ticket = \#(n(7)) /\ receipt = \#(n(8)) /\ trail = \#(n(19))
                      [] pc = "Done" -> ticket = \#(n(7)) /\ receipt = \#(n(8)) /\ trail = \#(n(8))
                      [] OTHER -> FALSE)
                /\ (ENABLED \#(collect.emittedInvocationName)) = (pc = "collect" /\ ticket = \#(n(7)))
                /\ (ENABLED \#(finish.emittedInvocationName)) = (pc = "finish")
                /\ (ENABLED \#(terminating.emittedInvocationName)) = (pc = "Done")
            ExpectedFailure ==
                /\ \#(failure.predicate) = ReachesOverflow
                /\ (ReachesOverflow => /\ \#(operands) = <<\#(n(Int.max)), \#(n(1))>>
                                       /\ \#(prefix) = <<\#(n(19))>>)
            ExpectedEdge ==
                \/ (\#(collect.emittedInvocationName) /\ pc = "collect" /\ pc' = "finish")
                \/ (\#(finish.emittedInvocationName) /\ pc = "finish" /\ pc' = "Done")
                \/ (\#(terminating.emittedInvocationName) /\ pc = "Done" /\ UNCHANGED vars)
            ExpectedTrace == [][ExpectedEdge]_vars
            ExpectedTotal == TLCGet("stats").distinct = 4
            ====
            """#
        let cfg = """
            INIT Init
            NEXT Next
            CHECK_DEADLOCK FALSE
            INVARIANT ExpectedSnapshot
            INVARIANT ExpectedFailure
            PROPERTY ExpectedTrace
            POSTCONDITION ExpectedTotal
            """
        let result = try pinnedTLCRun(modules: bundle.files.map { ($0.name, $0.tla) } + [(wrapper, probe)],
            root: wrapper, cfg: cfg, id: "typed-customer-turn", dependencies: imports + [
                .init(importingModule: wrapper, importedModule: bundle.root.name, structuralPath: [])
            ])
        try #require(result.outcome == .completed, "\(result.output)")
        print("Semantic probe · typed-customer-turn · TLC=two starts, two advancing turns, terminal self-loop and ordered overflow")
    }

    @Test("Actual prepared turns cannot skip a call, use a raw initializer or be consumed twice")
    func preparedTurnMutations() throws {
        let authored = try String(contentsOf: testSourceFile(fixture), encoding: .utf8)
        let compilation = try ModelSourceCompiler.parseAndVerify(modelDeclaration(authored))
        let source = try expandedModel(authored)
        let original = try modelDeclaration(source)
        try ProcessTransitionValidation.validate(in: original, for: compilation)
        let machine = try machineDeclaration(in: original)
        let collect = try #require(compilation.program.behavior.actions.first { $0.declaration.name == "collect" }).id.ordinal
        let entry = try #require(compilation.program.layout.controlLocations.first { $0.sourceName == "collect" }).id.ordinal
        let finish = try #require(compilation.program.layout.controlLocations.first { $0.sourceName == "finish" }).id.ordinal
        let done = try #require(compilation.program.layout.controlLocations.first { $0.sourceName == "Done" }).id.ordinal
        let prepare = try #require(machine.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "_prepareTurn\(collect)" })
        let calls = TurnCalls(viewMode: .sourceAccurate)
        calls.walk(prepare)
        let factories = calls.calls["complete\(collect)", default: []]
        try #require(factories.count == 1)
        let factory = try #require(factories[0].calledExpression.as(MemberAccessExprSyntax.self))
        try #require(factory.base == nil && factories[0].arguments.map { $0.label?.text } == ["state", "entry", "freshness"])
        let baseline = try runClient(source, run: false)
        try #require(baseline.status == 0, "\(baseline.output)")
        let wrongEdge = "PreparedTransition<_Process0, _TurnLocation\(entry), _TurnLocation\(done)>.complete\(collect)"
        let skipped = try runClient(replacing(factory, with: wrongEdge, in: source), run: false)
        #expect(skipped.status != 0, "\(skipped.output)")
        #expect(skipped.output.contains("error:") && skipped.output.contains("complete\(collect)")
                && skipped.output.contains("_TurnLocation\(finish)") && skipped.output.contains("_TurnLocation\(done)"),
                "\(skipped.output)")
        let rawInitializer = "PreparedTransition<_Process0, _TurnLocation\(entry), _TurnLocation\(finish)>.init"
        let forged = try runClient(replacing(factory, with: rawInitializer, in: source), run: false)
        #expect(forged.status != 0, "\(forged.output)")
        #expect(forged.output.contains("initializer is inaccessible") && forged.output.contains("private"), "\(forged.output)")

        let visitor = try #require(machine.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "_visitSuccessors\(collect)" })
        let consumes = TurnCalls(viewMode: .sourceAccurate)
        consumes.walk(visitor)
        let callsToCommit = consumes.calls["successor", default: []]
        try #require(callsToCommit.count == 1)
        let consuming = callsToCommit[0]
        try #require(consuming.calledExpression.trimmedDescription == "turn.successor")
        var ancestor = Syntax(consuming).parent
        while let node = ancestor, !node.is(CodeBlockItemSyntax.self) {
            ancestor = node.parent
        }
        let statement = try #require(ancestor?.as(CodeBlockItemSyntax.self))
        try #require(statement.item.is(VariableDeclSyntax.self))
        let twiceSource = replacing(statement, with: "_ = try \(consuming.trimmedDescription)\n\(statement.trimmedDescription)", in: source)
        let twice = try runClient(twiceSource, run: false)
        #expect(twice.status != 0, "\(twice.output)")
        #expect(twice.output.contains("turn") && (twice.output.contains("consumed more than once")
                || twice.output.contains("used after consume")), "\(twice.output)")
    }

    @Test("The process marker rejects another process at the same locations, and the locations reject it elsewhere")
    func processMarker() throws {
        let authored = try String(contentsOf: testSourceFile(fixture), encoding: .utf8)
        let compilation = try ModelSourceCompiler.parseAndVerify(modelDeclaration(authored))
        let source = try expandedModel(authored)
        try ProcessTransitionValidation.validate(in: modelDeclaration(source), for: compilation)
        let collect = try #require(compilation.program.behavior.actions.first { $0.declaration.name == "collect" }).id.ordinal
        func location(_ name: String) throws -> String {
            let control = try #require(compilation.program.layout.controlLocations.first { $0.sourceName == name })
            return "_TurnLocation\(control.id.ordinal)"
        }

        /// Prepares `collect` for `_Process1` at the given locations.
        func prepared(from entry: String, to exit: String, declaring process: String) throws -> String {
            let machine = try machineDeclaration(in: modelDeclaration(source))
            let prepare = try #require(machine.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
                .first { $0.name.text == "_prepareTurn\(collect)" })
            let calls = TurnCalls(viewMode: .sourceAccurate)
            calls.walk(prepare)
            let factories = calls.calls["complete\(collect)", default: []]
            try #require(factories.count == 1)
            let changed = replacing(factories[0].calledExpression,
                with: "PreparedTransition<_Process1, \(try location(entry)), \(try location(exit))>.complete\(collect)", in: source)
            let owner = try #require(machineDeclaration(in: modelDeclaration(changed)).memberBlock.members
                .compactMap { $0.decl.as(EnumDeclSyntax.self) }.first { $0.name.text == "_Process0" })
            return replacing(owner, with: "\(owner.trimmedDescription)\n\(process)", in: changed)
        }

        let distinct = "private enum _Process1 {}"
        // The alias removes the only difference between the two process types.
        let indistinct = "private typealias _Process1 = _Process0"
        let baseline = try runClient(source, run: false)
        try #require(baseline.status == 0, "\(baseline.output)")
        let foreign = try prepared(from: "collect", to: "finish", declaring: distinct)
        let rejected = try runClient(foreign, run: false)
        #expect(rejected.status != 0, "\(rejected.output)")
        #expect(rejected.output.contains("error:") && rejected.output.contains("_Process1"), "\(rejected.output)")
        #expect(throws: SourceParseDiagnostic.self) {
            try ProcessTransitionValidation.validate(in: modelDeclaration(foreign), for: compilation)
        }
        let accepted = try runClient(prepared(from: "collect", to: "finish", declaring: indistinct), run: false)
        #expect(accepted.status == 0, "\(accepted.output)")

        // Each process owns its control locations, so a turn of another process also has other location types.
        let elsewhere = try runClient(prepared(from: "finish", to: "Done", declaring: indistinct), run: false)
        #expect(elsewhere.status != 0, "\(elsewhere.output)")
        #expect(try elsewhere.output.contains("error:") && elsewhere.output.contains(location("Done")), "\(elsewhere.output)")
    }

    @Test("A forged location marker and a wrong shared Snapshot commit both fail the independent control check")
    func markerAndCommitMutations() throws {
        let authored = try String(contentsOf: testSourceFile(fixture), encoding: .utf8)
        let compilation = try ModelSourceCompiler.parseAndVerify(modelDeclaration(authored))
        let source = try expandedModel(authored)
        let expanded = try modelDeclaration(source)
        try ProcessTransitionValidation.validate(in: expanded, for: compilation)
        let machine = try machineDeclaration(in: expanded)
        let finish = try #require(compilation.program.layout.controlLocations.first { $0.sourceName == "finish" }).id.ordinal
        let done = try #require(compilation.program.layout.controlLocations.first { $0.sourceName == "Done" }).id.ordinal
        let marker = try markerValue(in: machine, control: finish)
        let other = try markerValue(in: machine, control: done)
        try #require(marker.trimmedDescription == "_ControlLocation.location\(finish)")
        try #require(other.trimmedDescription == "_ControlLocation.location\(done)")

        let token = try #require(machine.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .first { $0.name.text == "PreparedTransition" })
        let successor = try #require(token.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "successor" })
        let calls = TurnCalls(viewMode: .sourceAccurate)
        calls.walk(successor)
        let stores = calls.calls["Snapshot", default: []]
        try #require(stores.count == 1)
        let physicalLocation = try #require(stores[0].arguments.first { $0.expression.trimmedDescription == "To.location" })
        let baseline = try runClient(source)
        try #require(baseline.status == 0 && baseline.output.contains("customer oracle: two starts"), "\(baseline.output)")
        for (site, replacement, expectedDiagnostic) in [
            (marker, other.trimmedDescription, "location marker '_TurnLocation\(finish)' must name its resolved control case"),
            (physicalLocation.expression, "From.location", "the consuming commit must store the prepared state at its typed destination")
        ] {
            let changed = replacing(site, with: replacement, in: source)
            // This client consumes already expanded Swift, so it can observe a defect that ordinary build validation rejects.
            let observed = try runClient(changed)
            try #require(observed.status == 0, "\(observed.output)")
            #expect(observed.output.contains("customer oracle rejected control after collect: expected finish"), "\(observed.output)")
            let mutant = try modelDeclaration(changed)
            do {
                try ProcessTransitionValidation.validate(in: mutant, for: compilation)
                Issue.record("Accepted a wrong destination: \(replacement)")
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("Invalid generated process transition: \(expectedDiagnostic)"), "\(diagnostic)")
            }
        }
    }

    @Test("The generated commit must check its prepared entry, live epoch and authored source")
    func sharedEntryValidationMutations() throws {
        let authored = try String(contentsOf: testSourceFile(fixture), encoding: .utf8)
        let compilation = try ModelSourceCompiler.parseAndVerify(modelDeclaration(authored))
        let source = try expandedModel(authored)
        let original = try modelDeclaration(source)
        try ProcessTransitionValidation.validate(in: original, for: compilation)

        let machine = try machineDeclaration(in: original)
        let prepared = try #require(machine.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .first { $0.name.text == "PreparedTransition" })
        let successor = try #require(prepared.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "successor" })
        let validation = try #require(successor.body?.statements.first)
        let calls = TurnCalls(viewMode: .sourceAccurate)
        calls.walk(validation)
        let checks = calls.calls["_nativeValidateProcessEntry", default: []]
        try #require(checks.count == 1)
        let check = checks[0]
        let arguments = Array(check.arguments)
        try #require(arguments.map { $0.label?.text } == ["entry", "live", "freshness", "liveFreshness", "location", "source"])
        try #require(arguments[0].expression.trimmedDescription == "entry")
        try #require(arguments[2].expression.trimmedDescription == "freshness")
        try #require(arguments[5].expression.trimmedDescription == "From.self")

        let wrongSource = replacing(arguments[5].expression, with: "To.self", in: source)
        // The destination marker has the same location type, so object compilation alone accepts this swap.
        let swiftAlone = try runClient(wrongSource, run: false)
        try #require(swiftAlone.status == 0, "\(swiftAlone.output)")

        for (description, mutant) in [
            ("omitted the check", replacing(validation, with: "", in: source)),
            ("swallowed the validation error", replacing(validation, with: "_ = try? \(check.trimmedDescription)", in: source)),
            ("validated the destination marker", wrongSource),
            ("substituted the live snapshot for the prepared entry", replacing(arguments[0].expression, with: "live", in: source)),
            ("substituted the live epoch for the prepared epoch", replacing(arguments[2].expression, with: "liveFreshness", in: source))
        ] {
            do {
                try ProcessTransitionValidation.validate(in: modelDeclaration(mutant), for: compilation)
                Issue.record("Accepted a commit that \(description)")
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("the consuming commit must check live freshness, snapshot and source location"),
                    "\(description): \(diagnostic)")
            }
        }
    }

    private enum EntryMarker: _NativeProcessLocation {
        static let location = 7
    }

    @Test("The shared entry helper rejects each mismatch independently")
    func sharedEntryValidation() throws {
        let entry = [3, 5]
        let epoch = _NativeProcessFreshness()
        let foreignEpoch = _NativeProcessFreshness()
        let source = EntryMarker.location
        try _nativeValidateProcessEntry(entry: entry, live: entry, freshness: epoch, liveFreshness: epoch,
            location: source, source: EntryMarker.self)

        #expect(throws: GeneratedMachineError.noMatchingSuccessor) {
            try _nativeValidateProcessEntry(entry: entry, live: entry, freshness: epoch, liveFreshness: foreignEpoch,
                location: source, source: EntryMarker.self)
        }
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) {
            try _nativeValidateProcessEntry(entry: entry, live: [3, 6], freshness: epoch, liveFreshness: epoch,
                location: source, source: EntryMarker.self)
        }
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) {
            try _nativeValidateProcessEntry(entry: entry, live: entry, freshness: epoch, liveFreshness: epoch,
                location: source + 1, source: EntryMarker.self)
        }
    }

    @Test("The real consuming commit rejects an independently initialized machine with the same snapshot")
    func preparedTurnFreshness() throws {
        let authored = try String(contentsOf: testSourceFile(fixture), encoding: .utf8)
        let compilation = try ModelSourceCompiler.parseAndVerify(modelDeclaration(authored))
        let ordinal = try #require(compilation.program.behavior.actions.first { $0.declaration.name == "collect" }).id.ordinal
        let source = try expandedModel(authored)
        let machine = try machineDeclaration(in: modelDeclaration(source))
        let augmented = replacing(machine.memberBlock.rightBrace, with: """
            func candidateFromPreparedTurn(on other: Self) throws -> Snapshot {
                var context: CheckingContext<CheckingRegisters>?
                var arm: Int?
                let prepared = try Self._prepareTurn\(ordinal)(
                    from: _execution, freshness: _processFreshness, checking: &context, entering: &arm)
                switch consume prepared {
                case .disabled: throw GeneratedMachineError.noMatchingSuccessor
                case .completed(let turn):
                    return try turn.successor(from: other._execution, freshness: other._processFreshness)
                }
            }
            }
            """, in: source)
        let client = #"""
            import SwiftTLA

            @main struct Client {
                static func main() throws {
                    let first = try TypedCustomerTurn.Machine.makeMachine(.init(ticket: 7))
                    let other = try TypedCustomerTurn.Machine.makeMachine(.init(ticket: 7))
                    let entry = first.snapshot
                    precondition(other.snapshot == entry)
                    let wanted = try first.successors(for: .collect).map(\.snapshot)
                    let ownCandidate = try first.candidateFromPreparedTurn(on: first)
                    precondition(wanted == [ownCandidate])
                    do {
                        _ = try first.candidateFromPreparedTurn(on: other)
                        preconditionFailure("Accepted a prepared turn from an independent machine")
                    } catch GeneratedMachineError.noMatchingSuccessor {}
                    precondition(first.snapshot == entry && other.snapshot == entry)
                    print("matching snapshot from an independent machine rejected before any commit")
                }
            }
            """#
        let result = try runExternalGeneratedConsumer(files: [("Customer.swift", augmented), ("Client.swift", client)])
        try #require(result.status == 0, "\(result.output)")
        #expect(result.output.contains("matching snapshot from an independent machine rejected before any commit"))
    }

    private func markerValue(in machine: StructDeclSyntax, control: Int) throws -> ExprSyntax {
        let marker = try #require(machine.memberBlock.members.compactMap { $0.decl.as(EnumDeclSyntax.self) }
            .first { $0.name.text == "_TurnLocation\(control)" })
        let fields = marker.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }.flatMap { $0.bindings }
        return try #require(fields.first { $0.pattern.trimmedDescription == "location" }?.initializer?.value)
    }

    private func machineDeclaration(in model: StructDeclSyntax) throws -> StructDeclSyntax {
        try #require(model.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .first { $0.name.text == "Machine" })
    }

    private func modelDeclaration(_ source: String) throws -> StructDeclSyntax {
        try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == modelName })
    }

    private func expandedModel(_ authored: String) throws -> String {
        let file = Parser.parse(source: authored)
        let context = BasicMacroExpansionContext(expansionDiscriminator: "__macro_local_", sourceFiles: [
            file: .init(moduleName: "GeneratedConsumer", fullFilePath: "Customer.swift")
        ])
        let source = try MacroExpansionHost.expandEngineModel(file, in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        return source
    }

    private func replacing(_ node: some SyntaxProtocol, with replacement: String, in source: String) -> String {
        var bytes = Array(source.utf8)
        let range = node.positionAfterSkippingLeadingTrivia.utf8Offset..<node.endPositionBeforeTrailingTrivia.utf8Offset
        bytes.replaceSubrange(range, with: replacement.utf8)
        return String(decoding: bytes, as: UTF8.self)
    }

    private func runClient(_ source: String, run: Bool = true) throws -> (status: Int32, output: String) {
        try runExternalGeneratedConsumer(files: [("Customer.swift", source), ("Client.swift", Self.client)], run: run)
    }

    private static let client = #"""
        import SwiftTLA

        @main struct Client {
            typealias Customer = TypedCustomerTurn
            typealias Machine = Customer.Machine
            typealias State = Customer.State
            typealias Action = Customer.Action

            struct Mismatch: Error { let observation: String }

            static func main() throws {
                do {
                    try checkCustomer()
                    print("customer oracle: two starts, collect and finish once, terminal self-loop, ordered overflow without successor")
                } catch let mismatch as Mismatch {
                    print("customer oracle rejected \(mismatch.observation)")
                }
            }

            static func verify(_ condition: Bool, _ observation: String) throws {
                if !condition { throw Mismatch(observation: observation) }
            }

            static func location(_ machine: Machine) throws -> TLAValue? {
                let position = TLAStateProjection.Token(validating: "pc")!
                return try machine.formalProjection(of: machine.snapshot).value(for: position)
            }

            static func checkCustomer() throws {
                let starts = try Machine.initialMachines()
                try verify(starts.map(\.state.ticket).sorted() == [7, Int.max], "initial ticket domain")
                var machine = try Machine.makeMachine(.init(ticket: 7))
                try verify(machine.state == .init(ticket: 7, trail: 0, receipt: 0), "initial state")
                try verify(try location(machine) == .string("collect"), "initial control")
                let refused = machine.snapshot
                do {
                    try machine.send(.finish)
                    throw Mismatch(observation: "finish was admitted before collect")
                } catch GeneratedMachineError.noMatchingSuccessor {}
                try verify(machine.snapshot == refused, "refusal changed the first snapshot")

                try send(.collect, on: &machine, state: .init(ticket: 7, trail: 19, receipt: 8), next: "finish")
                try send(.finish, on: &machine, state: .init(ticket: 7, trail: 8, receipt: 8), next: "Done")
                let done = machine.snapshot
                try send(.Terminating, on: &machine, state: .init(ticket: 7, trail: 8, receipt: 8), next: "Done")
                try verify(machine.snapshot == done, "terminal action changed the complete snapshot")

                var overflowing = try Machine.makeMachine(.init(ticket: Int.max))
                let before = overflowing.snapshot
                try verify(overflowing.state == .init(ticket: Int.max, trail: 0, receipt: 0), "overflow initial state")
                try verify(try location(overflowing) == .string("collect"), "overflow initial control")
                let expected = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])
                var context = CheckingContext(registers: try overflowing.initialCheckingRegisters())
                context.startRecordingOrderedIntAssignmentFailures()
                var yielded = 0
                var failures: [Action: [NativeMachineEvaluationError]] = [:]
                let found = try overflowing.visitValidationOutcomes(checking: &context) { _, _ in
                    yielded += 1
                    return true
                } onEvaluationFailure: { label, reason in
                    failures[label, default: []].append(reason)
                    return true
                }
                try verify(!found && yielded == 0 && failures == [.collect: [expected]], "overflow visitor outcome")
                let events = context.orderedIntAssignmentFailures ?? []
                try verify(events.count == 1, "overflow occurrence count")
                try verify(events[0].assignmentOrdinal == 2 && events[0].preceding == [19] && events[0].reason == expected,
                           "overflow operands and preceding write")
                try verify(overflowing.snapshot == before, "visitor changed the overflow start")
                do {
                    try overflowing.send(.collect)
                    throw Mismatch(observation: "overflowing send committed")
                } catch let failure as NativeMachineEvaluationError {
                    try verify(failure == expected, "overflow send error")
                }
                try verify(overflowing.snapshot == before, "overflowing send changed the complete snapshot")
            }

            static func send(_ action: Action, on machine: inout Machine, state: State, next: String) throws {
                let before = machine.snapshot
                try verify(try machine.enabledActions() == [action], "enabled actions before \(action)")
                var context = CheckingContext(registers: try machine.initialCheckingRegisters())
                var arrivals: [Action: [Machine.Snapshot]] = [:]
                let found = try machine.visitValidationOutcomes(checking: &context) { label, result in
                    arrivals[label, default: []].append(result.snapshot)
                    return true
                } onEvaluationFailure: { _, reason in throw reason }
                try verify(found && Set(arrivals.keys) == [action], "visitor action before \(action)")
                try verify(machine.snapshot == before, "visitor changed the live \(action) entry")
                try machine.send(action)
                try verify(machine.state == state, "state after \(action)")
                try verify(try location(machine) == .string(next), "control after \(action): expected \(next)")
                try verify(arrivals[action] == [machine.snapshot], "full visitor snapshot after \(action)")
            }
        }
        """#
}

private final class TurnCalls: SyntaxVisitor {
    var calls: [String: [FunctionCallExprSyntax]] = [:]

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let name = node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text
            ?? node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text
        if let name { calls[name, default: []].append(node) }
        return .visitChildren
    }
}
