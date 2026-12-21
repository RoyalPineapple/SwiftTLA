import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLAGateCore
import Testing
@testable import SwiftTLACompiler

@Suite("Process continuation lowering")
struct ProcessContinuationTests {
    @Test func aProcedureGetsOnlyASignatureForTheStaticCaller() throws {
        let file = Parser.parse(source: """
            @TLAModel struct Transfer {
                private(set) var value = 0

                @Process private static func run() async throws {
                    let result = try await request()
                    try await consume(result)
                }
                private func request() async throws -> Int { return try await read() }
                @Step private func read() -> Int { value }
                @Step private mutating func consume(_ result: Int) { value = result }
            }
            """)
        let declaration = try #require(file.statements.first?.item.as(StructDeclSyntax.self))
        let syntax = try #require(try StructModelSyntax.read(declaration))
        let signatures = syntax.generatedDeclarations().compactMap { $0.as(FunctionDeclSyntax.self) }
        let call = try #require(signatures.first { $0.name.text == "request" })
        #expect(call.modifiers.contains { $0.name.text == "static" })
        #expect(call.signature.returnClause?.type.trimmedDescription == "Int")
        #expect(call.body?.statements.trimmedDescription == "SwiftTLA._unavailableProcessCall()")
    }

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
        let steps = try lower(source, members: """
            @TLAName("L3") @Step private func remaining() -> Bool { flag }
            @TLAName("L5") @Step private func fetch() {}
            @TLAName("L6") @Step private func mismatch() -> Bool { flag }
            @TLAName("L7") @Step private func shouldShift() -> Bool { flag }
            @TLAName("L8") @Step private func shift() {}
            @TLAName("L9") @Step private func follow() {}
            @TLAName("LVR") @Step private func advance() {}
            """)
        #expect(steps.map(\.label.name) == ["L3", "L5", "L6", "L7", "L8", "L9", "LVR"])
        #expect(steps.map(\.statements) == [
            [.ifElse(.variable("flag"), [jump("L5")], [.stop])],
            [jump("L6")],
            [.ifElse(.variable("flag"), [jump("L7")], [jump("LVR")])],
            [.ifElse(.variable("flag"), [jump("L8")], [jump("L9")])],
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
        let steps = try lower(source, family: true, members: """
            @TLAName("Find") @Step private func find(_ id: Int) -> Progress<Int> {
                if flag { return .pending } else { return .completed(id) }
            }
            @TLAName("Choose") @Step private mutating func choose(_ id: Int, above value: Int) { sink = id + value }
            @TLAName("Select") @Step private func select(_ id: Int) -> Int? {
                if flag { return id } else { return nil }
            }
            @TLAName("Wait") @Step private mutating func wait(_ id: Int, peer value: Int) { sink = id + value }
            @TLAName("Release") @Step private func release(_ id: Int) {}
            """)
        #expect(steps.map(\.label.name) == ["Find", "Choose", "Select", "Wait", "Release"])
        let maximum = AlgorithmLValueModel.function(base: .root("process_maximum"), key: .currentProcess)
        let peer = AlgorithmLValueModel.function(base: .root("process_peer"), key: .currentProcess)
        let present = StateExpr.tupleLiteral([.currentProcess])
        #expect(steps[0].statements == [.ifElse(.variable("flag"), [jump("Find")],
            [.set(target: maximum, value: present), jump("Choose")])])
        #expect(steps[1].statements == [.set(target: .root("sink"), value: .add(.currentProcess, .tupleHead(maximum.expression))),
            jump("Select")])
        #expect(steps[2].statements == [.ifElse(.variable("flag"), [.set(target: peer, value: present), jump("Wait")],
            [.set(target: peer, value: .tupleLiteral([])), jump("Release")])])
        #expect(steps[3].statements == [.set(target: .root("sink"), value: .add(.currentProcess, .tupleHead(peer.expression))),
            jump("Select")])
        #expect(steps[4].statements == [jump("Find")])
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
        let steps = try lower(source, family: true, members: """
            @TLAName("Outside") @Step private func outside(_ id: Int) {}
            @TLAName("Select") @Step private func select(_ id: Int) -> Int? {
                if flag { return id } else { return nil }
            }
            @TLAName("Wait") @Step private func wait(_ id: Int, peer value: Int) -> Progress<Bool> {
                if flag { return .pending } else { return .completed(value == id) }
            }
            @TLAName("Enter") @Step private func enter(_ id: Int) {}
            """)
        #expect(steps.map(\.label.name) == ["Outside", "Select", "Wait", "Enter"])
        let peer = AlgorithmLValueModel.function(base: .root("process_peer"), key: .currentProcess)
        #expect(steps[0].statements == [jump("Select")])
        #expect(steps[1].statements == [.ifElse(.variable("flag"), [
            .set(target: peer, value: .tupleLiteral([.currentProcess])), jump("Wait")
        ], [.set(target: peer, value: .tupleLiteral([])), jump("Enter")])])
        #expect(steps[2].statements == [.ifElse(.variable("flag"), [jump("Wait")], [
            .ifElse(.equal(.tupleHead(peer.expression), .currentProcess), [jump("Select")], [jump("Enter")])
        ])])
        #expect(steps[3].statements == [jump("Outside")])
    }

    @Test("A saved result cannot become a fresh state read on a later arrival", arguments: [
        "await intervening(); await consume(saved)",
        "while true { await consume(saved) }"
    ])
    func keepsResultOnLaterArrivals(_ tail: String) throws {
        let middle = tail.hasPrefix("await intervening") ? "@Step private mutating func intervening() { sink = 9 }" : ""
        let steps = try lower("let saved = await produce(); " + tail, members: """
            @Step private func produce() -> Int { sink }
            \(middle)
            @Step private mutating func consume(_ n: Int) { sink = n }
            """)
        #expect(steps.last?.statements.first == .set(target: .root("sink"), value: .tupleHead(.variable("process_saved"))))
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

    @Test("A pending consumer can change the original field without changing its saved argument")
    func preservesArgumentWhilePending() throws {
        let steps = try lower("let saved = await produce(); await consume(saved)", members: """
            @Step private func produce() -> Int { sink }
            @Step private mutating func consume(_ n: Int) -> Progress<Void> {
                if flag { sink = 0; return .pending } else { sink = n; return .completed() }
            }
            """)
        #expect(steps.last?.statements == [.ifElse(.variable("flag"), [
            .set(target: .root("sink"), value: .value(.int(0))), jump("consume")
        ], [.set(target: .root("sink"), value: .tupleHead(.variable("process_saved"))), .stop])])
    }

    @Test func rejectsTwoCallsToTheSameStep() throws {
        let diagnostic = try #require(throws: SourceParseDiagnostic.self) {
            _ = try lower("await tick(); await tick()", members: "@Step private func tick() {}")
        }
        #expect(diagnostic.message.contains("awaited in one place"))
    }

    @Test("Calls bind the declared argument identity and type even when the turn ignores its argument")
    func rejectsWrongInput() throws {
        let members = """
            @Step private func produce() -> Bool { flag }
            @Step private func consume(_ n: Int) {}
            """
        let wrongType = try #require(throws: SourceParseDiagnostic.self) {
            _ = try lower("let saved = await produce(); await consume(saved)", members: members)
        }
        #expect(wrongType.message.contains("This is bool, not int."))
        let nested = try #require(throws: SourceParseDiagnostic.self) {
            _ = try lower("await consume(await produce())", members: members)
        }
        #expect(nested.message.contains("Bind the awaited result before passing it to another step."))
    }

    @Test("Process identifiers cannot be supplied by another expression or shadowed by a result")
    func rejectsAnotherIdentity() throws {
        let other = try #require(throws: SourceParseDiagnostic.self) {
            _ = try lower("await tick(other)", family: true, members: "@Step private func tick(_ id: Int) {}")
        }
        #expect(other.message.contains("`other` is not a property, parameter or `let`"))
        let shadow = try #require(throws: SourceParseDiagnostic.self) {
            _ = try lower("let id = await produce(id)", family: true, members: "@Step private func produce(_ id: Int) -> Int { id }")
        }
        #expect(shadow.message.contains("A process result cannot shadow its process identifier."))
    }

    @Test("An immediate optional decision selects existing labels and rejoins the loop body")
    func lowersImmediateOptionalBoolean() throws {
        let steps = try lower("""
            while let left = await choose() {
                if left { await takeLeft() } else { await takeRight() }
                await afterChoice()
            }
            await finish()
            """, members: """
            @TLAName("Choose") @Step private func choose() -> Bool? {
                if flag { return .some(sink == 0) } else { return nil }
            }
            @TLAName("Left") @Step private func takeLeft() {}
            @TLAName("Right") @Step private func takeRight() {}
            @TLAName("After") @Step private func afterChoice() {}
            @TLAName("Finish") @Step private func finish() {}
            """)
        #expect(steps.map(\.label.name) == ["Choose", "Left", "Right", "After", "Finish"])
        #expect(steps.map(\.statements) == [
            [.ifElse(.variable("flag"), [.ifElse(.equal(.variable("sink"), .value(.int(0))),
                [jump("Left")], [jump("Right")])], [jump("Finish")])],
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

    @Test("A shadowed Boolean binding cannot use the older binding’s saved slot")
    func rejectsShadowedBinding() throws {
        let diagnostic = try #require(throws: SourceParseDiagnostic.self) {
            _ = try lower("""
                let left = await remember()
                while let left = await choose() {
                    if left { await consume(left) }
                }
                """, members: """
                @Step private func remember() -> Int { sink }
                @Step private func choose() -> Bool? { flag }
                @Step private func consume(_ n: Int) {}
                """)
        }
        #expect(diagnostic.message.contains("`left` is kept once in a process"))
    }

    @Test("An optional turn made of one if statement can return from each arm")
    func optionalTurnWithExplicitReturns() throws {
        let source = """
        @TLAModel struct MergeDecision {
            private(set) var remaining = 1
            @TLAName("Merge") @Process private static func run() async throws {
                while let left = try await choose() {
                    if left { try await takeLeft() } else { try await takeRight() }
                }
            }
            @Step private func choose() -> Bool? {
                if remaining == 0 { return nil } else { return remaining == 1 }
            }
            @Step private mutating func takeLeft() { remaining = 0 }
            @Step private mutating func takeRight() { remaining = 1 }
        }
        """
        let module = try CompiledModel(source: source, declarationNamed: "MergeDecision").render()
        #expect(module.actions.contains { $0.sourceName == "choose" })
    }

    @Test("A merely optional lookup cannot be mistaken for a present Boolean result")
    func rejectsOpaqueOptionalReturn() {
        let source = """
        @TLAModel struct OptionalLookup {
            private(set) var flags: [Int: Bool] = [1: false]
            @TLAName("Lookup") @Process private static func run() async throws {
                while let left = try await choose() {
                    if left { try await takeLeft() } else { try await takeRight() }
                }
            }
            @Step private func choose() -> Bool? { flags[2] }
            @Step private func takeLeft() {}
            @Step private func takeRight() {}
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
            private(set) var count = 0
            @TLAName("Decide") @Process private static func run() async throws {
                while let left = try await choose() {
                    if left { try await takeLeft() } else { try await takeRight() }
                }
            }
            @Step private func choose() -> Int? { 1 }
            @Step private func takeLeft() {}
            @Step private func takeRight() {}
        }
        """
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try CompiledModel(source: source, declarationNamed: "NonBooleanDecision")
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("Test a Bool kept by this process."))
                throw diagnostic
            }
        }
    }

    @Test("An inner procedure needs a step in its caller to return to")
    func rejectsNestedTailCall() throws {
        let source = """
            @TLAModel struct TailCall {
                private(set) var value = 0
                @Process private static func run() async throws {
                    try await begin()
                    try await outer()
                }
                private func outer() async { await enter(); await inner() }
                private func inner() async { await finish() }
                @Step private func begin() {}
                @Step private func enter() {}
                @Step private func finish() {}
            }
            """
        let message = "A procedure needs a step after its call to 'inner' to return to."
        let result = Gate.check(source: source, file: "TailCall.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message == message })
        do {
            _ = try CompiledModel(source: source, declarationNamed: "TailCall")
            Issue.record("Accepted a nested call without a return step")
        } catch {
            #expect(String(describing: error).contains(message))
        }
    }

    private func lower(_ body: String, family: Bool = false, members: String) throws -> [AlgorithmStepModel] {
        let parameter = family ? "@In(1...2) id: Int" : ""
        let source = """
            @TLAModel struct Steps {
                private(set) var sink = 0
                private(set) var flag = true
                @Process private static func run(\(parameter)) async throws {
                    \(body.replacingOccurrences(of: "await ", with: "try await "))
                }
                \(members)
            }
            """
        let compiled = try CompiledModel(source: source, declarationNamed: "Steps")
        let algorithm = try #require(compiled.parsedSpecification.sourceAlgorithms.first?.model)
        return try family ? #require(algorithm.processes.first?.steps) : algorithm.sequentialSteps
    }

    private func jump(_ label: String) -> AlgorithmStatementModel { .goto(.init(name: label)) }
}
