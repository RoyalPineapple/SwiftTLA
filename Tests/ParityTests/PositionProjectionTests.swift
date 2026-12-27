import Foundation
import SwiftTLA
import SwiftTLAGateCore
import Testing
@testable import UpstreamParity

struct PositionProjectionTests {
    private func key(_ fields: [String: TLAValue]) throws -> Data {
        try CanonicalBinaryState.encode(TLAStateProjection(validating: fields.map {
            .init(token: TLAStateProjection.Token(validating: $0.key)!, value: $0.value)
        }))
    }

    @Test func aLiteralPopulationAndConfiguredBoundsRemainSeparate() throws {
        for scenario in try ConfiguredCounter.scenarios() {
            let comparison = try renderCorpusValidation(scenario)
            #expect(comparison.positionProjection != nil)
            #expect(comparison.actions.map(\.sourceInvocationName) == [#"advance("only")"#, "Terminating"])
            #expect(comparison.tlaBundle.tla.contains(#"ASSUME limit \in 1..100"#))
            #expect(comparison.tlaBundle.cfg.contains("CONSTANT limit = \(scenario.configuration.limit)"))
        }
    }

    @Test func aFamilyUsesTheNativeControlFieldAndTerminalLabelForEveryMember() throws {
        for scenario in try ConfiguredProcessMachine.scenarios() {
            let comparison = try renderCorpusValidation(scenario)
            let projection = try #require(comparison.positionProjection)
            #expect(comparison.tlaBundle.tla.contains("VARIABLES selected, visited, position"))
            #expect(comparison.actions.last?.sourceName == "Terminating")
            var machine = try #require(scenario.initialMachines().first)
            let population = scenario.configuration.nodes
            for action in try machine.enabledActions() { try machine.step(action) }
            let finished = try machine.formalProjection(of: machine.snapshot)
            let selected = Set(population.map(TLAValue.int))
            let checked = try key([
                "selected": .set(selected),
                "position": .function(Dictionary(uniqueKeysWithValues: selected.map { ($0, .string("Done")) })),
                "visited": .function(Dictionary(uniqueKeysWithValues: selected.map { ($0, .bool(true)) }))
            ])
            let mapped = try CanonicalBinaryState.mappingPosition(checked, projection)
            try CanonicalBinaryState.validate(mapped)
            #expect(mapped == (try CanonicalBinaryState.encode(finished)))
        }
    }

    @Test func functionKeysAndUnrelatedValuesAreNeverRewritten() throws {
        let scenario = try #require(try ConfiguredProcessMachine.scenarios().first)
        let projection = try #require(try renderCorpusValidation(scenario).positionProjection)
        for member in [TLAValue.int(0), .string("finished"), .constant("Done")] {
            let input = try key(["position": .function([member: .string("Done")]), "other": .string("finished")])
            let expected = try key(["pc": .function([member: .string("Done")]), "other": .string("finished")])
            #expect(try CanonicalBinaryState.mappingPosition(input, projection) == expected)
        }
        let trace = try projection.traceBindings(["position": ["finished": "Done"], "other": "finished"], at: 1)
        #expect(trace["pc"] as? [String: String] == ["finished": "Done"])
        #expect(trace["other"] as? String == "finished")
        #expect(throws: TLCTraceError.invalidState(1)) {
            try projection.traceBindings(["position": ["visit"], "pc": ["visit"]], at: 1)
        }
        #expect(throws: TLCTraceError.invalidState(2)) {
            try projection.traceBindings(["position": ["unrelated"]], at: 2)
        }
    }

    @Test(arguments: [
        ("try await stay()", ""),
        ("while true { try await stay() }", "@Invariant var waiting: Bool { position != .finished }")
    ])
    func aRequiredCounterCannotDisappearFromTheNativeStart(_ body: String, _ claim: String) throws {
        let result = Gate.check(source: """
            @TLAModel struct Counter {
                private(set) var value = 0
                @Process private static func run() async throws { \(body) }
                @Step private func stay() {}
                \(claim)
            }
            """, file: "Counter.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let plan = try #require(result.models.first?.processes.first?.plan)
        #expect(!plan.canOmitPosition)
        #expect(throws: EvidenceFormatError.invalidField(record: "Counter", field: "ambiguous process position")) {
            _ = try CheckedGraphSpecification(result: result, declaration: "Counter", nativeStart: {
                try TLAStateProjection(validating: [.init(token: .init(validating: "value")!, value: .int(0))])
            })
        }
    }

    @Test func anOmittedConstantPositionMustStillHaveTheOnlyLegalValue() throws {
        let scenario = try #require(ConstantStateClaims.scenarios().first)
        let projection = try #require(try renderCorpusValidation(scenario).positionProjection)
        #expect(!projection.storesPosition)
        let machine = try #require(try scenario.initialMachines().first)
        let graphState = try CanonicalState(machine.formalProjection(of: machine.snapshot))
        let trace = Data(#"{"vars":["position","value"],"counterexample":{"state":[[1,{"position":"stay","value":0}]],"action":[]}}"#.utf8)
        let decoded = try TLCTraceParser(position: projection).parseCounterexample(trace, states: [graphState])
        #expect(decoded.steps.map(\.state) == [graphState.key])
        let input = try key(["position": .string("stay"), "value": .int(0)])
        #expect(try CanonicalBinaryState.mappingPosition(input, projection) == key(["value": .int(0)]))
        #expect(throws: TLCTraceError.invalidState(0)) {
            try projection.traceBindings(["value": 0, "position": "finished"], at: 0)
        }
        #expect(throws: EvidenceFormatError.self) {
            try CanonicalBinaryState.mappingPosition(key(["position": .string("finished"), "value": .int(0)]), projection)
        }
    }
}

extension PositionProjectionTests {
    @Test func aProcedureFrameIsRecoveredFromEachCheckedPosition() throws {
        let scenario = OrderedCallChecks.complete
        let run = try renderCorpusValidation(scenario)
        let projection = try #require(run.positionProjection)
        #expect(run.actions.contains { $0.sourceName == "procedure.copy.enter" && $0.emittedBaseName == "enter" })
        var machine = try #require(try scenario.initialMachines().first)
        for (index, label) in ["start", "enter", "finished", "Done"].enumerated() {
            let input = index == 0 ? 0 : 7
            let output = index < 2 ? 0 : 7
            let fields: [String: TLAValue] = ["input": .int(input), "output": .int(output), "position": .string(label)]
            let native = try machine.formalProjection(of: machine.snapshot)
            let mapped = try CanonicalBinaryState.mappingPosition(key(fields), projection)
            try CanonicalBinaryState.validate(mapped)
            #expect(mapped == (try CanonicalBinaryState.encode(native)))
            var inverse = Dictionary(uniqueKeysWithValues: native.entries.map { ($0.token.description, $0.value) })
            if index == 1 {
                var invalid = inverse
                invalid["parameter0"] = .int(8)
                #expect(throws: EvidenceFormatError.self) { try projection.restore(in: &invalid) }
            }
            try projection.restore(in: &inverse)
            #expect(inverse == fields)
            let trace = try projection.traceBindings(["position": label, "input": input, "output": output], at: index)
            #expect(trace["parameter0"] as? Int == (index == 1 ? 7 : 0))
            #expect((trace["stack"] as? [Any])?.count == (index == 1 ? 1 : 0))
            if index < 3 {
                let step = try #require(try machine.enabledActions().first)
                try machine.step(step)
            }
        }
        #expect(throws: TLCTraceError.invalidState(0)) {
            try projection.traceBindings(["position": "start", "stack": []], at: 0)
        }
    }
}

extension PositionProjectionTests {
    @Test func nestedCallsKeepTheInnermostReturnSiteAtTheHead() throws {
        let result = Gate.check(source: """
            @TLAModel struct Nested {
                @Process private static func run() async throws {
                    try await start()
                    try await outer()
                    try await finish()
                }
                @Step private func start() {}
                private mutating func outer() async {
                    await outerEnter()
                    await inner()
                    await resume()
                }
                @Step private func outerEnter() {}
                @Step private func resume() {}
                private mutating func inner() async { await innerEnter() }
                @Step private func innerEnter() {}
                @Step private func finish() {}
            }
            """, file: "Nested.swift")
        let graph = try CheckedGraphSpecification(result: result, declaration: "Nested", nativeStart: {
            try TLAStateProjection(validating: [
                .init(token: .init(validating: "pc")!, value: .string("start")),
                .init(token: .init(validating: "stack")!, value: .tuple([]))
            ])
        })
        let projection = try #require(graph.positionProjection)
        let inner = TLAValue.record(["procedure": .string("inner"), "pc": .string("resume")])
        let outer = TLAValue.record(["procedure": .string("outer"), "pc": .string("finish")])
        let rows: [(String, [TLAValue])] = [
            ("outerEnter", [outer]), ("innerEnter", [inner, outer]), ("resume", [outer]), ("finish", [])
        ]
        for (label, stack) in rows {
            let checked = try key(["position": .string(label)])
            let native = try key(["pc": .string(label), "stack": .tuple(stack)])
            #expect(try CanonicalBinaryState.mappingPosition(checked, projection) == native)
        }
    }
}

extension PositionProjectionTests {
    @Test func aSavedValueBelongsToTheMemberThatFinishedTheStep() throws {
        let result = Gate.check(source: """
            @TLAModel struct Reader {
                private(set) var value = 0
                @Process private static func run(@In(1...2) id: Int) async throws {
                    let copy = try await sample(id)
                    try await write(id, copy)
                }
                @Step private func sample(_ id: Int) -> Int { value + id }
                @Step private mutating func write(_ id: Int, _ copy: Int) { value = copy }
            }
            """, file: "Reader.swift")
        let graph = try CheckedGraphSpecification(result: result, declaration: "Reader", nativeStart: {
            try TLAStateProjection(validating: [
                .init(token: .init(validating: "value")!, value: .int(0)),
                .init(token: .init(validating: "pc")!, value: .function([.int(1): .string("sample"), .int(2): .string("sample")])),
                .init(token: .init(validating: "process_copy")!, value: .function([.int(1): .tuple([]), .int(2): .tuple([])]))
            ])
        })
        let projection = try #require(graph.positionProjection)
        let labels = TLAValue.function([.int(1): .string("write"), .int(2): .string("sample")])
        let checked: [String: TLAValue] = [
            "value": .int(0), "position": labels, "copy": .function([.int(1): .int(1), .int(2): .constant("None")])
        ]
        let native: [String: TLAValue] = [
            "value": .int(0), "pc": labels, "process_copy": .function([.int(1): .tuple([.int(1)]), .int(2): .tuple([])])
        ]
        #expect(try CanonicalBinaryState.mappingPosition(key(checked), projection) == key(native))
        var inverse = native
        try projection.restore(in: &inverse)
        #expect(inverse == checked)
        // A holder sees the same checked value through its reader's embedded record.
        let fields = try TLAStateProjection(validating: native.map {
            .init(token: .init(validating: $0.key)!, value: $0.value)
        })
        let declaration = try #require(projection.processes.first)
        let locals = Dictionary(uniqueKeysWithValues: declaration.slots.values.map { ($0.native, $0.missing != nil) })
        let embedded = _LinkedFormal.record(fields, position: declaration.exported, locals: locals)
        #expect(embedded == .record(TLARecord(checked.map { .init($0.key, $0.value) })))
        let trace = try projection.traceBindings(["position": ["write", "sample"], "copy": [1, "None"] as [Any]], at: 1)
        #expect(trace["process_copy"] as? [[Int]] == [[1], []])

        var invalid = native
        invalid["process_copy"] = .function([.int(1): .tuple([.int(1), .int(2)]), .int(2): .tuple([])])
        #expect(throws: EvidenceFormatError.self) { try projection.restore(in: &invalid) }
        #expect(throws: CanonicalBinaryState.CodingError.self) {
            try CanonicalBinaryState.mappingPosition(key(["position": labels, "value": .int(0)]), projection)
        }
    }
}

extension PositionProjectionTests {
    @Test func aProcedureTraceUsesTheExportedStepAndReplaysTheNativeCall() throws {
        let scenario = OrderedCallChecks.complete
        let graph = try renderCorpusValidation(scenario)
        let parser = TLCTraceParser(position: graph.positionProjection)
        let states: [[Any]] = [
            [1, ["input": 0, "output": 0, "position": "start"]],
            [2, ["input": 7, "output": 0, "position": "enter"]],
            [3, ["input": 7, "output": 7, "position": "finished"]]
        ]
        func replay(_ label: String) throws -> GraphTrace {
            let actions: [[Any]] = [
                [states[0], ["name": "start"], states[1]],
                [states[1], ["name": label], states[2]]
            ]
            let document: [String: Any] = [
                "vars": ["input", "output", "position"],
                "counterexample": ["state": states, "action": actions]
            ]
            let data = try JSONSerialization.data(withJSONObject: document)
            return try parser.replayCounterexample(data, initialMachines: scenario.initialMachines(),
                renderedActions: graph.actions, maximumStates: 4, checkingDeadlock: false).trace
        }
        let trace = try replay("enter")
        #expect(trace.steps.map(\.action) == [nil, "start", "enter"])
        #expect(throws: TLCTraceError.invalidAction(1)) { try replay("procedure.copy.enter") }
    }
}

extension PositionProjectionTests {
    @Test func aSavedStringCanHaveTheSameJSONAsTheNilMarker() throws {
        let result = Gate.check(source: """
            @TLAModel struct ReadText {
                private(set) var value = ""
                @Process private static func run() async throws {
                    let copy = try await sample()
                    try await write(copy)
                }
                @Step private func sample() -> String { "None" }
                @Step private mutating func write(_ copy: String) { value = copy }
            }
            """, file: "ReadText.swift")
        let graph = try CheckedGraphSpecification(result: result, declaration: "ReadText", nativeStart: {
            try TLAStateProjection(validating: [
                .init(token: .init(validating: "value")!, value: .string("")),
                .init(token: .init(validating: "pc")!, value: .string("sample")),
                .init(token: .init(validating: "process_copy")!, value: .tuple([]))
            ])
        })
        let trace = Data("""
            {"vars":["value","position","copy"],"counterexample":{
                "state":[[1,{"value":"","position":"write","copy":"None"}]],"action":[]}}
            """.utf8)
        let parser = TLCTraceParser(position: graph.positionProjection)
        func state(_ values: [CanonicalValue]) -> CanonicalState {
            CanonicalState(bindings: ["value": .string(""), "pc": .string("write"), "process_copy": .orderedTuple(values)])
        }
        let present = state([.string("None")])
        let parsed = try parser.parseCounterexample(trace, states: [present])
        #expect(parsed.steps.first?.state == present.key)
        #expect(throws: TLCTraceError.ambiguousState(0)) {
            try parser.parseCounterexample(trace, states: [present, state([])])
        }
    }
}

extension PositionProjectionTests {
    @Test func eachMemberKeepsItsOwnProcedureStackAndParameter() throws {
        let result = Gate.check(source: """
            @TLAModel struct Family {
                @Process private static func run(@In(1...2) node: Int) async throws {
                    try await enter(node)
                    try await choose(1)
                    try await finish(node)
                }
                @Step private func enter(_ node: Int) {}
                private mutating func choose(_ divisor: Int) async throws {
                    try await body(divisor)
                }
                @Step private func body(_ divisor: Int) throws { try #when(divisor == 1) }
                @Step private func finish(_ node: Int) {}
            }
            """, file: "Family.swift")
        let graph = try CheckedGraphSpecification(result: result, declaration: "Family", nativeStart: {
            try TLAStateProjection(validating: [
                .init(token: .init(validating: "pc")!, value: .function([.int(1): .string("enter"), .int(2): .string("enter")])),
                .init(token: .init(validating: "stack")!, value: .function([.int(1): .tuple([]), .int(2): .tuple([])])),
                .init(token: .init(validating: "parameter0")!, value: .function([.int(1): .int(0), .int(2): .int(0)]))
            ])
        })
        let projection = try #require(graph.positionProjection)
        let frame = TLAValue.record(["procedure": .string("choose"), "pc": .string("finish"), "parameter0": .int(0)])
        for (one, two) in [(TLAValue.int(1), TLAValue.int(2)), (.string("first"), .string("second")), (.int(3), .int(7))] {
            let positions = TLAValue.function([one: .string("body"), two: .string("enter")])
            let native: [String: TLAValue] = [
                "pc": positions, "stack": .function([one: .tuple([frame]), two: .tuple([])]),
                "parameter0": .function([one: .int(1), two: .int(0)])
            ]
            let checked = ["position": positions]
            let mapped = try CanonicalBinaryState.mappingPosition(key(checked), projection)
            try CanonicalBinaryState.validate(mapped)
            #expect(try mapped == key(native))
            var inverse = native
            try projection.restore(in: &inverse)
            #expect(inverse == checked)
            var invalid = native
            invalid["stack"] = .function([one: .tuple([]), two: .tuple([frame])])
            #expect(throws: EvidenceFormatError.self) { try projection.restore(in: &invalid) }
        }
        let trace = try projection.traceBindings(["position": ["body", "enter"]], at: 1)
        #expect(trace["parameter0"] as? [Int] == [1, 0])
        #expect((trace["stack"] as? [[Any]])?.map(\.count) == [1, 0])
        let keyed = try projection.traceBindings(["position": ["enter": "body", "body": "enter"]], at: 2)
        #expect(keyed["parameter0"] as? [String: Int] == ["enter": 1, "body": 0])
        #expect(throws: TLCTraceError.invalidState(3)) {
            try projection.traceBindings(["position": ["enter", "body"], "stack": []], at: 3)
        }
    }
}
