import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel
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
        let checked = Gate.check(declaration: declaration)
        let generated = try ModelSourceCompiler.parseForExpansion(declaration, checked: checked)
        let signatures = generated.declarations.compactMap { $0.as(FunctionDeclSyntax.self) }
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
        #expect(steps.map(\.label) == ["L3", "L5", "L6", "L7", "L8", "L9", "LVR"])
        #expect(steps.map(\.body) == [
            ["if flag", "  assign position = Position.fetch", "else", "  assign position = Position.finished"],
            ["assign position = Position.mismatch"],
            ["if flag", "  assign position = Position.shouldShift", "else", "  assign position = Position.advance"],
            ["if flag", "  assign position = Position.shift", "else", "  assign position = Position.follow"],
            ["assign position = Position.follow"],
            ["assign position = Position.mismatch"],
            ["assign position = Position.remaining"]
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
        #expect(steps.map(\.label) == ["Find", "Choose", "Select", "Wait", "Release"])
        #expect(steps.map(\.body) == [
            ["let id = id", "if flag", "  when false", "else",
             "  assign process.maximum = dictSetting(process.maximum, id, optionalSome(id))",
             "  assign position = dictSetting(position, id, Position.choose)"],
            ["let maximum = optionalUnwrap(dictValue(process.maximum, id))", "let id = id", "let value = maximum",
             "assign sink = intAdd(id, value)", "assign position = dictSetting(position, id, Position.select)"],
            selectPeer(or: "release"),
            ["let peer = optionalUnwrap(dictValue(process.peer, id))", "let id = id", "let value = peer",
             "assign sink = intAdd(id, value)", "assign position = dictSetting(position, id, Position.select)"],
            ["let id = id", "assign position = dictSetting(position, id, Position.find)"]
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
        #expect(steps.map(\.label) == ["Outside", "Select", "Wait", "Enter"])
        #expect(steps.map(\.body) == [
            ["let id = id", "assign position = dictSetting(position, id, Position.select)"],
            selectPeer(or: "enter"),
            ["let peer = optionalUnwrap(dictValue(process.peer, id))", "let id = id", "let value = peer",
             "if flag", "  when false", "else", "  if equal(value, id)", "    assign position = dictSetting(position, id, Position.select)",
             "  else", "    assign position = dictSetting(position, id, Position.enter)"],
            ["let id = id", "assign position = dictSetting(position, id, Position.outside)"]
        ])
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
        let consumer = try #require(steps.last)
        #expect(Array(consumer.body.prefix(3)) == [
            "let saved = optionalUnwrap(process.saved)", "let n = saved", "assign sink = n"
        ])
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
        let steps = try turns(in: source, declaration: "Handoff")
        let consumer = try #require(steps.last)
        try #require(consumer.body == [
            "let saved = optionalUnwrap(process.saved)", "let saved = saved", "assign value = 3",
            "assign observed = saved", "assign position = Position.finished"
        ])
        // The process and the step both spell their value “saved”. Check
        // their identities as well as the order of the two assignments.
        guard consumer.statements.count == 5, case .local(let held, _, _) = consumer.statements[0],
              case .local(let input, let binding, _) = consumer.statements[1],
              case .assign(_, let observed, _) = consumer.statements[3] else {
            Issue.record("The consumer did not bind its saved argument")
            return
        }
        #expect(held != input)
        #expect(binding.kind == .local(held))
        #expect(observed.kind == .local(input))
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
        let steps = try turns(in: source, declaration: "Interference")
        #expect(steps.first?.body == ["assign process.saved = optionalSome(value)", "assign position = Position.consume"])
        #expect(steps.last?.body == [
            "let saved = optionalUnwrap(process.saved)", "let saved = saved",
            "assign value = intAdd(saved, 1)", "assign position = Position.finished"
        ])
    }

    @Test("A pending consumer can change the original field without changing its saved argument")
    func preservesArgumentWhilePending() throws {
        let steps = try lower("let saved = await produce(); await consume(saved)", members: """
            @Step private func produce() -> Int { sink }
            @Step private mutating func consume(_ n: Int) -> Progress<Void> {
                if flag { sink = 0; return .pending } else { sink = n; return .completed() }
            }
            """)
        #expect(steps.last?.body == [
            "let saved = optionalUnwrap(process.saved)", "let n = saved", "let before = sink", "if flag", "  assign sink = 0",
            "  when notEqual(sink, before)", "else", "  assign sink = n", "  assign position = Position.finished"
        ])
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
        #expect(steps.map(\.label) == ["Choose", "Left", "Right", "After", "Finish"])
        #expect(steps.map(\.body) == [
            ["if flag", "  if equal(sink, 0)", "    assign position = Position.takeLeft", "  else",
             "    assign position = Position.takeRight", "else", "  assign position = Position.finish"],
            ["assign position = Position.afterChoice"], ["assign position = Position.afterChoice"],
            ["assign position = Position.choose"], ["assign position = Position.finished"]
        ])
    }

    @Test("The actual optional turn selects true, false and absent without an extra snapshot field")
    func executesImmediateOptionalBoolean() throws {
        var machine = try ImmediateOptionalProcess(configuredWith: .init())
        let pc = try #require(TLAStateProjection.Token(validating: "position"))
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
            #expect(machine.choices == choices)
            #expect(machine.total == total)
            let formal = try machine.formalProjection(of: machine.snapshot)
            #expect(formal.value(for: pc) == .string(position))
            #expect(formal.entries.map(\.token.description) == ["choices", "position", "total"])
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
        let turn = try CheckedTurn(source: source, declaration: "MergeDecision")
        #expect(try turn.action("choose") == "choose")
    }

    @Test("A Bool property promotes to a present decision without a written .some")
    func promotesBooleanField() throws {
        let turns = try lower("""
            while let left = await choose() {
                if left { await takeLeft() } else { await takeRight() }
            }
            """, members: """
            @Step private func choose() -> Bool? { flag }
            @Step private func takeLeft() {}
            @Step private func takeRight() {}
            """)
        #expect(turns.first?.body == [
            "if flag", "  assign position = Position.takeLeft", "else", "  assign position = Position.takeRight"
        ])
    }

    @Test("A merely optional lookup cannot be mistaken for a present Boolean result")
    func rejectsOpaqueOptionalReturn() throws {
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
        let checked = Gate.check(source: source, file: "OptionalLookup.swift")
        #expect(checked.models.isEmpty)
        let issue = checked.diagnostics.first
        #expect(issue?.message.contains("Return `nil`, a Boolean expression, or `.some(value)`") == true)
        #expect(issue.map { String(decoding: Array(source.utf8)[$0.span.utf8], as: UTF8.self) } == "flags[2]")
        let unavailable = source.replacingOccurrences(of: "while let left", with: "try await begin(); while let left")
            .replacingOccurrences(of: "@Step private func choose", with: """
                @Step private func begin() throws { try #when(Limits.allowed(1)) }
                @Step private func choose
                """)
        let file = Parser.parse(source: unavailable)
        let model = try #require(file.statements.first?.item.as(StructDeclSyntax.self))
        let declaration = Gate.check(declaration: model)
        #expect(declaration.processes.isEmpty)
        #expect(declaration.unresolved.first?.node.trimmedDescription == "flags[2]")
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

    private func lower(_ body: String, family: Bool = false, members: String) throws -> [Step] {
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
        return try turns(in: source, declaration: "Steps")
    }

    private typealias Step = (label: String, body: [String], statements: [Stmt])

    private func turns(in source: String, declaration: String) throws -> [Step] {
        // Retain the native refusal diagnostics as well as the checked action bodies.
        _ = try CompiledModel(source: source, declarationNamed: declaration)
        let model = try checkedModel(source: source, declaration: declaration)
        let process = try #require(model.processes.first)
        return try process.steps.map { index in
            let action = model.actions[index]
            let lines = model.dump(of: action)
            let current = process.family == nil ? "position" : "dictValue(position, id)"
            try #require(lines.first == "when equal(\(current), Position.\(action.name.swift))")
            return (action.name.tla ?? action.name.swift, Array(lines.dropFirst()), Array(action.body.dropFirst()))
        }
    }

    private func selectPeer(or next: String) -> [String] {
        ["let id = id", "if flag",
         "  assign process.peer = dictSetting(process.peer, id, optionalSome(id))",
         "  if not(optionalIsNil(optionalSome(id)))",
         "    assign position = dictSetting(position, id, Position.wait)",
         "  else", "    assign position = dictSetting(position, id, Position.\(next))",
         "else", "  assign process.peer = dictSetting(process.peer, id, nil)",
         "  assign position = dictSetting(position, id, Position.\(next))"]
    }
}
