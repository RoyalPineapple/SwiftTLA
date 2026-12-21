import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

@Suite("Process continuation lowering")
struct ProcessContinuationTests {
    @Test("Nested Boolean steps select existing labels and a false outer test stops")
    func nestedControl() throws {
        let source = """
        while await remaining() {
            await fetch()
            while await mismatch() {
                if await shouldShift() { await shift() }
                await follow()
            }
            await advance()
        }
        """
        let steps = try ProcessFlow.lower(body(source), processParameter: nil, steps: [
            "remaining": predicate("L3"), "fetch": unit("L5"), "mismatch": predicate("L6"),
            "shouldShift": predicate("L7"), "shift": unit("L8"), "follow": unit("L9"), "advance": unit("LVR")
        ])
        #expect(steps.map(\.label.name) == ["L3", "L5", "L6", "L7", "L8", "L9", "LVR"])
        #expect(steps.map(\.statements) == [
            [.ifElse(.variable("L3"), [jump("L5")], [.stop])],
            [jump("L6")],
            [.ifElse(.variable("L6"), [jump("L7")], [jump("LVR")])],
            [.ifElse(.variable("L7"), [jump("L8")], [jump("L9")])],
            [jump("L9")],
            [jump("L6")],
            [jump("L3")]
        ])
    }

    @Test("Pending retains its label, and only the completed or present result reaches its consumer")
    func forwarding() throws {
        let source = """
        while true {
            let maximum = await find(id)
            await choose(id, above: maximum)
            while let peer = await select(id) { await wait(id, peer: peer) }
            await release(id)
        }
        """
        let maximum = StateExpr.functionApply(.variable("maxima"), .currentProcess)
        let peer = StateExpr.functionApply(.variable("peers"), .currentProcess)
        let steps = try ProcessFlow.lower(body(source), processParameter: "id", steps: [
            "find": .init(label: .init(name: "Find"), parameterLabels: [nil], parameterTypes: [.int], kind: .progressValue,
                forwarded: .init(expression: maximum, type: .int)) { _, arguments, paths in
                #expect(arguments == [.currentProcess])
                return [.either(paths.pending, paths.completed)]
            },
            "choose": .init(label: .init(name: "Choose"), parameterLabels: [nil, "above"], parameterTypes: [.int, .int], kind: .unit,
                forwarded: nil) { _, arguments, paths in
                #expect(arguments == [.currentProcess, maximum])
                return paths.completed
            },
            "select": .init(label: .init(name: "Select"), parameterLabels: [nil], parameterTypes: [.int], kind: .optional,
                forwarded: .init(expression: peer, type: .int)) { _, _, paths in
                [.ifElse(.variable("foundPeer"), paths.onTrue, paths.onFalse)]
            },
            "wait": .init(label: .init(name: "Wait"), parameterLabels: [nil, "peer"], parameterTypes: [.int, .int], kind: .unit,
                forwarded: nil) { _, arguments, paths in
                #expect(arguments == [.currentProcess, peer])
                return paths.completed
            },
            "release": unit("Release", labels: [nil])
        ])
        #expect(steps.map(\.label.name) == ["Find", "Choose", "Select", "Wait", "Release"])
        #expect(steps.map(\.statements) == [
            [.either([jump("Find")], [jump("Choose")])], [jump("Select")],
            [.ifElse(.variable("foundPeer"), [jump("Wait")], [jump("Release")])],
            [jump("Select")], [jump("Find")]
        ])
    }

    @Test("A progress predicate's false result breaks only its inner loop",
        arguments: ["guard await wait(id, peer: peer) else { break }", "if await wait(id, peer: peer) {} else { break }"])
    func breaksInnerLoop(_ predicate: String) throws {
        let source = """
        while true {
            await outside(id)
            while let peer = await select(id) {
                \(predicate)
            }
            await enter(id)
        }
        """
        let peer = StateExpr.functionApply(.variable("peers"), .currentProcess)
        let steps = try ProcessFlow.lower(body(source), processParameter: "id", steps: [
            "outside": unit("Outside", labels: [nil]),
            "select": .init(label: .init(name: "Select"), parameterLabels: [nil], parameterTypes: [.int], kind: .optional,
                forwarded: .init(expression: peer, type: .int)) { _, _, paths in
                [.ifElse(.variable("hasPeer"), paths.onTrue, paths.onFalse)]
            },
            "wait": .init(label: .init(name: "Wait"), parameterLabels: [nil, "peer"], parameterTypes: [.int, .int], kind: .progressBoolean,
                forwarded: nil) { _, arguments, paths in
                #expect(arguments == [.currentProcess, peer])
                return [.either(paths.pending, [.ifElse(.variable("hasMorePeers"), paths.onTrue, paths.onFalse)])]
            },
            "enter": unit("Enter", labels: [nil])
        ])
        #expect(steps.map(\.label.name) == ["Outside", "Select", "Wait", "Enter"])
        #expect(steps.map(\.statements) == [
            [jump("Select")],
            [.ifElse(.variable("hasPeer"), [jump("Wait")], [jump("Enter")])],
            [.either([jump("Wait")], [.ifElse(.variable("hasMorePeers"), [jump("Select")], [jump("Enter")])])],
            [jump("Outside")]
        ])
    }

    @Test("A saved result cannot become a fresh state read on a later arrival", arguments: [
        "await intervening(); await consume(saved)",
        "while true { await consume(saved) }"
    ])
    func rejectsExpiredResult(_ tail: String) {
        let source = "let saved = await produce(); " + tail
        let steps: [String: ProcessFlow.Step] = [
            "produce": .init(label: .init(name: "Produce"), parameterLabels: [], parameterTypes: [], kind: .value,
                forwarded: .init(expression: .variable("storage"), type: .int)) { _, _, paths in paths.completed },
            "intervening": unit("Intervening"), "consume": unit("Consume", labels: [nil])
        ]
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try ProcessFlow.lower(body(source), processParameter: nil, steps: steps)
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("Pass the stored result 'saved' to the next awaited step."))
                throw diagnostic
            }
        }
    }

    @Test("A completing step receives the old argument even after writing the field it came from")
    func aCompletingTurnCapturesItsInput() throws {
        let source = """
        @TLAModel struct Handoff {
            private(set) var value = 2
            private(set) var observed = 0

            @Process private static func run() async throws {
                let saved = try await read()
                try await consume(saved)
            }

            @Step private func read() -> Int { value }
            @Step private mutating func consume(_ saved: Int) {
                value = 3
                observed = saved
            }
        }
        """
        let compiled = try CompiledModel(source: source, declarationNamed: "Handoff")
        let consumer = try #require(compiled.parsedSpecification.sourceAlgorithms.first?.model.sequentialSteps.last)
        let saved = StateExpr.tupleHead(.variable("process_saved"))
        #expect(consumer.statements.contains(.set(target: .root("observed"), value: saved)))
    }

    @Test("An independent action cannot overwrite the field carrying a result to the next turn")
    func preservesAHandoffDuringOtherActions() throws {
        let source = """
        @TLAModel struct Interference {
            private(set) var value = 2
            @Process private static func run() async throws {
                let saved = try await read()
                try await consume(saved)
            }
            @Step private func read() -> Int { value }
            @Step private mutating func consume(_ saved: Int) { value = saved + 1 }
            @Action mutating func clear() { value = 0 }
        }
        """
        let compiled = try CompiledModel(source: source, declarationNamed: "Interference")
        let steps = try #require(compiled.parsedSpecification.sourceAlgorithms.first?.model.sequentialSteps)
        #expect(steps.first?.statements.contains(.set(target: .root("process_saved"),
            value: .tupleLiteral([.variable("value")]))) == true)
        #expect(steps.last?.statements.contains(.set(target: .root("value"),
            value: .add(.tupleHead(.variable("process_saved")), .value(.int(1))))) == true)
    }

    @Test("Neither a pending consumer nor a later occurrence can change the meaning of its label")
    func rejectsAmbiguousContinuation() {
        let source = """
        let saved = await produce()
        await consume(saved)
        """
        let producer = ProcessFlow.Step(label: .init(name: "Produce"), parameterLabels: [], parameterTypes: [], kind: .value,
            forwarded: .init(expression: .variable("storage"), type: .int)) { _, _, paths in paths.completed }
        let mutatingConsumer = ProcessFlow.Step(label: .init(name: "Consume"), parameterLabels: [nil], parameterTypes: [.int], kind: .progressUnit,
            forwarded: nil) { _, _, paths in
            [.either([.set(target: .root("storage"), value: .value(.int(0)))] + paths.pending, paths.completed)]
        }
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try ProcessFlow.lower(body(source), processParameter: nil,
                    steps: ["produce": producer, "consume": mutatingConsumer])
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("cannot write 'storage'"))
                throw diagnostic
            }
        }
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try ProcessFlow.lower(body("await tick(); await tick()"), processParameter: nil,
                    steps: ["tick": unit("Tick")])
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("only one source site"))
                throw diagnostic
            }
        }
    }

    @Test("Calls bind the declared argument identity and type even when the turn ignores its argument")
    func rejectsWrongInput() {
        let produce = ProcessFlow.Step(label: .init(name: "Produce"), parameterLabels: [], parameterTypes: [], kind: .value,
            forwarded: .init(expression: .variable("storage"), type: .bool)) { _, _, paths in paths.completed }
        let steps = ["produce": produce, "consume": unit("Consume", labels: [nil])]
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try ProcessFlow.lower(body("let saved = await produce(); await consume(saved)"), processParameter: nil, steps: steps)
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("has type Bool. This step expects Int."))
                throw diagnostic
            }
        }
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try ProcessFlow.lower(body("await consume(await produce())"), processParameter: nil, steps: steps)
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("Bind the awaited result before passing it to another step."))
                throw diagnostic
            }
        }
    }

    @Test("Process identifiers cannot be supplied by another expression or shadowed by a result")
    func rejectsAnotherIdentity() {
        let producer = ProcessFlow.Step(label: .init(name: "Produce"), parameterLabels: [nil], parameterTypes: [.int], kind: .value,
            forwarded: .init(expression: .functionApply(.variable("storage"), .currentProcess), type: .int)) { _, _, paths in
            paths.completed
        }
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try ProcessFlow.lower(body("await run(other)"), processParameter: "id", steps: ["run": unit("Run", labels: [nil])])
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("Pass the process identifier 'id' as the first step argument."))
                throw diagnostic
            }
        }
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try ProcessFlow.lower(body("let id = await produce(id)"), processParameter: "id", steps: ["produce": producer])
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("A process result cannot shadow its process identifier."))
                throw diagnostic
            }
        }
    }

    @Test("An immediate optional decision selects existing labels and rejoins the loop body")
    func lowersImmediateOptionalBoolean() throws {
        let source = """
        while let left = await choose() {
            if left { await takeLeft() } else { await takeRight() }
            await afterChoice()
        }
        await finish()
        """
        let syntax = try body(source)
        #expect(ProcessFlow.immediateBooleanResultSteps(in: syntax) == ["choose"])
        let steps = try ProcessFlow.lower(syntax, processParameter: nil, steps: [
            "choose": .init(label: .init(name: "Choose"), parameterLabels: [], parameterTypes: [], kind: .optional,
                forwarded: nil) { _, _, paths in
                let onNil = try #require(paths.onNil)
                return [.ifElse(.variable("present"), [.ifElse(.variable("left"), paths.onTrue, paths.onFalse)], onNil)]
            },
            "takeLeft": unit("Left"), "takeRight": unit("Right"), "afterChoice": unit("After"), "finish": unit("Finish")
        ])
        #expect(steps.map(\.label.name) == ["Choose", "Left", "Right", "After", "Finish"])
        #expect(steps.map(\.statements) == [
            [.ifElse(.variable("present"), [.ifElse(.variable("left"), [jump("Left")], [jump("Right")])], [jump("Finish")])],
            [jump("After")], [jump("After")], [jump("Choose")], [.stop]
        ])
    }

    @Test("The actual optional turn selects true, false and absent without an extra snapshot field")
    func executesImmediateOptionalBoolean() throws {
        var machine = try ImmediateOptionalProcess.Machine.makeMachine()
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        let expected = [
            (ImmediateOptionalProcess.Action.choose, ImmediateOptionalProcess.Action.takeLeft, "takeLeft", 1, 0),
            (.takeLeft, .choose, "choose", 1, 1), (.choose, .takeRight, "takeRight", 2, 1),
            (.takeRight, .choose, "choose", 2, 3), (.choose, .finish, "finish", 3, 3),
            (.finish, .Terminating, "Done", 3, 3)
        ]
        for (action, next, position, choices, total) in expected {
            #expect(try machine.enabledActions() == [action])
            let successors = try machine.successors(for: action)
            try #require(successors.count == 1)
            try machine.step(action)
            #expect(machine.snapshot == successors[0].snapshot)
            #expect(try machine.enabledActions() == [next])
            #expect(machine.state.choices == choices)
            #expect(machine.state.total == total)
            let formal = try machine.formalProjection(of: machine.snapshot)
            #expect(formal.value(for: pc) == .string(position))
            #expect(formal.entries.map(\.token.description) == ["choices", "pc", "total"])
        }
        let finished = machine.snapshot
        try machine.step(.Terminating)
        #expect(machine.snapshot == finished)
    }

    @Test("The control-only binding cannot escape into an awaited argument, even when it shadows another binding")
    func rejectsUsingAnImmediateBooleanAsData() {
        let source = """
        let left = await remember()
        while let left = await choose() {
            if left { await consume(left) }
        }
        """
        let steps: [String: ProcessFlow.Step] = [
            "remember": .init(label: .init(name: "Remember"), parameterLabels: [], parameterTypes: [], kind: .value,
                forwarded: .init(expression: .variable("stored"), type: .int)) { _, _, paths in paths.completed },
            "choose": .init(label: .init(name: "Choose"), parameterLabels: [], parameterTypes: [], kind: .optional,
                forwarded: nil) { _, _, paths in paths.onTrue },
            "consume": unit("Consume", labels: [nil])
        ]
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try ProcessFlow.lower(body(source), processParameter: nil, steps: steps)
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("only in its immediate process condition"))
                throw diagnostic
            }
        }
    }

    @Test("An optional turn made of one if statement can return from each arm")
    func optionalTurnWithExplicitReturns() throws {
        let source = """
        @TLAModel struct MergeDecision {
            var remaining = 1
            @TLAName("Merge") @Process static func run() async throws {
                while let left = try await choose() {
                    if left { try await takeLeft() } else { try await takeRight() }
                }
            }
            @Step func choose() -> Bool? {
                if remaining == 0 { return nil } else { return remaining == 1 }
            }
            @Step mutating func takeLeft() { remaining = 0 }
            @Step mutating func takeRight() { remaining = 1 }
        }
        """
        let module = try CompiledModel(source: source, declarationNamed: "MergeDecision").render()
        #expect(module.actions.contains { $0.sourceName == "choose" })
    }

    @Test("A merely optional lookup cannot be mistaken for a present Boolean result")
    func rejectsOpaqueOptionalReturn() {
        let source = """
        @TLAModel struct OptionalLookup {
            var flags: [Int: Bool] = [1: false]
            @TLAName("Lookup") @Process static func run() async throws {
                while let left = try await choose() {
                    if left { try await takeLeft() } else { try await takeRight() }
                }
            }
            @Step func choose() -> Bool? { flags[2] }
            @Step func takeLeft() {}
            @Step func takeRight() {}
        }
        """
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try CompiledModel(source: source, declarationNamed: "OptionalLookup")
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("Return `nil`, a Boolean expression, or `.some(value)`"))
                throw diagnostic
            }
        }
    }

    @Test("An immediate Boolean branch cannot bind the payload of an Int? step")
    func rejectsWrongOptionalPayloadType() {
        let source = """
        @TLAModel struct NonBooleanDecision {
            var count = 0
            @TLAName("Decide") @Process static func run() async throws {
                while let left = try await choose() {
                    if left { try await takeLeft() } else { try await takeRight() }
                }
            }
            @Step func choose() -> Int? { 1 }
            @Step func takeLeft() {}
            @Step func takeRight() {}
        }
        """
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try CompiledModel(source: source, declarationNamed: "NonBooleanDecision")
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("Use a step returning `Bool?`"))
                throw diagnostic
            }
        }
    }

    private func body(_ source: String) throws -> CodeBlockItemListSyntax {
        let file = Parser.parse(source: "func run() async {\n\(source)\n}")
        return try #require(file.statements.first?.item.as(FunctionDeclSyntax.self)?.body?.statements)
    }

    private func jump(_ label: String) -> AlgorithmStatementModel { .goto(.init(name: label)) }

    private func unit(_ label: String, labels: [String?] = []) -> ProcessFlow.Step {
        .init(label: .init(name: label), parameterLabels: labels, parameterTypes: labels.map { _ in .int },
            kind: .unit, forwarded: nil) { _, _, paths in paths.completed }
    }

    private func predicate(_ label: String) -> ProcessFlow.Step {
        .init(label: .init(name: label), parameterLabels: [], parameterTypes: [], kind: .boolean, forwarded: nil) { _, _, paths in
            [.ifElse(.variable(label), paths.onTrue, paths.onFalse)]
        }
    }
}
