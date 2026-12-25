import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A `@Process` and its `@Step` methods become a position field and one action for each step.
@Suite struct ProcessGateTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

    @Test(arguments: ["Commit", "Countdown", "Mutex", "Relay", "Handshake", "Selection", "Workers", "Rounds", "Dispatcher", "Decisions", "Alternatives"])
    func aProcessBecomesTheCommittedModule(file: String) throws {
        let source = try String(contentsOf: Self.folder.appendingPathComponent("Models/\(file).swift"), encoding: .utf8)
        let result = Gate.check(source: source, file: "\(file).swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(!result.models.isEmpty)
        for model in result.models {
            let committed = Self.folder.appendingPathComponent("Exported/\(model.name.swift).tla")
            #expect(try model.exported().tla == String(contentsOf: committed, encoding: .utf8))
        }
    }

    @Test func aFamilyKeepsAPositionForEachMember() throws {
        let source = try String(contentsOf: Self.folder.appendingPathComponent("Models/Mutex.swift"), encoding: .utf8)
        let model = try #require(Gate.check(source: source, file: "Mutex.swift").models.first)
        #expect(model.dump.contains("process worker(id: int) at position: rest, acquire, release"), "\(model.dump)")
        let exported = try model.exported()
        // Each worker is promised a turn at either fair step. `rest` is exempt.
        #expect(exported.tla.contains("(\\A id \\in workers : WF_vars(acquire(id) \\/ release(id)))"))
        #expect(!exported.tla.contains("WF_vars(rest"))
        #expect(exported.configuration.contains("CHECK_DEADLOCK TRUE"))
    }

    @Test func aKeptValueIsReadOnlyWhereTheProcessHasIt() throws {
        let source = try String(contentsOf: Self.folder.appendingPathComponent("Models/Relay.swift"), encoding: .utf8)
        let model = try #require(Gate.check(source: source, file: "Relay.swift").models.first)
        let exported = try model.exported()
        // The kept value starts as `nil`; reading it is defined because only the step after the
        // one that sets it reads it.
        #expect(exported.tla.contains("/\\ message = None"))
        #expect(exported.tla.contains("deliver_defined == position = \"deliver\" => message /= None"))
    }

    @Test func onlyTheDecisionConsumedWithinTheTurnNeedsNoField() throws {
        let immediate = try String(contentsOf: Self.folder.appendingPathComponent("Models/Decisions.swift"), encoding: .utf8)
        let model = try #require(Gate.check(source: immediate, file: "Decisions.swift").models.first)
        #expect(model.fields.map(\.name.swift) == ["marks", "index", "position"])
        #expect(model.processes.first?.plan?.turns.first?.absent != nil)
        let later = immediate.replacingOccurrences(of: "await select()", with: "await select(selected)")
            .replacingOccurrences(of: "func select()", with: "func select(_ selected: Bool)")
        let saved = try #require(Gate.check(source: later, file: "Decisions.swift").models.first)
        #expect(saved.fields.last?.name.swift == "process.selected")
        #expect(saved.processes.first?.plan?.turns.first?.absent == nil)
    }

    @Test func bothProcedureReturnsPrecedeTheCallersNextStep() throws {
        let path = Self.folder.appendingPathComponent("Models/Alternatives.swift")
        let source = try String(contentsOf: path, encoding: .utf8)
        let model = try #require(Gate.check(source: source, file: path.lastPathComponent).models.first)
        #expect(model.actions.map(\.name.swift) == ["first", "small", "large", "record"])
    }

    @Test func aProcedureFrameUsesItsDeclaredFormalName() throws {
        let source = """
            @TLAModel struct Qualified {
                private(set) var value = 0
                @Process private static func run() async throws {
                    try await begin()
                    try await addOne()
                    try await finish()
                }
                @Step private func begin() {}
                @SwiftTLAMacros.TLAName("Record")
                private mutating func addOne() async { await increment() }
                @TLAName("Bump") @Step private mutating func increment() { value += 1 }
                @Step private func finish() {}
            }
            """
        let model = try #require(Gate.check(source: source, file: "Qualified.swift").models.first)
        let plan = try #require(model.processes.first?.plan)
        let call = try #require(plan.turns.first { $0.name == "increment" })
        #expect(call.action == "procedure.Record.Bump")
        #expect(call.frame?.procedure == "Record")
        #expect(call.frame?.resume == 2)
    }

    @Test func aProcedureAtEntryHasNoSuspendedCaller() throws {
        let path = Self.folder.appendingPathComponent("Models/Handshake.swift")
        let source = try String(contentsOf: path, encoding: .utf8)
        let model = try #require(Gate.check(source: source, file: path.lastPathComponent).models.first)
        let plan = try #require(model.processes.first?.plan)
        #expect(!plan.storesFrames)
        #expect(plan.turns.map(\.sourceLabel) == ["wave", "waitForOther", "finish"])
    }

    @Test func aProcedureHandsItsLastStepToTheCaller() throws {
        let source = try String(contentsOf: Self.folder.appendingPathComponent("Models/Selection.swift"), encoding: .utf8)
        let model = try #require(Gate.check(source: source, file: "Selection.swift").models.first)
        #expect(model.actions.map(\.name.swift) == ["begin", "read", "confirm", "record", "skip"])
        #expect(model.fields.map(\.name.swift) == ["seen", "position", "process.first", "process.second"])
        let tla = try model.exported().tla
        #expect(tla.contains("first[id] /= None"))
        #expect(tla.contains("second[id] /= None"))
    }

    @Test func heldFamiliesKeepSeparatePositionsAndFairness() throws {
        let source = try String(contentsOf: Self.folder.appendingPathComponent("Models/Workers.swift"), encoding: .utf8)
        let model = try #require(Gate.check(source: source, file: "Workers.swift").models.last)
        #expect(model.processes.map(\.path) == [[0, 1], [0, 1], []])
        #expect(model.processes.map(\.steps) == [[0, 1], [2, 3], [4]])
        let tla = try model.exported().tla
        for member in ["left", "right"] {
            #expect(tla.contains("\(member).workers.position["))
            #expect(tla.contains("SF_vars(\(member)_workers_issue(id) \\/ \(member)_workers_finish(id))"))
        }
        #expect(tla.contains("WF_vars(start)"))
    }

    @Test func aLinkedProcessDoesNotBecomeAQueueTake() throws {
        let source = try String(contentsOf: Self.folder.appendingPathComponent("Models/Dispatcher.swift"), encoding: .utf8)
        let model = try #require(Gate.check(source: source, file: "Dispatcher.swift").models.last)
        #expect(model.takes.count == 1)
        #expect(model.processes.map(\.steps) == [[1], [2]])
        #expect(model.actions.map { $0.name.tla ?? $0.name.swift } == ["worker_receive", "worker_work", "start"])
        #expect(try model.exported().configuration.contains("CHECK_DEADLOCK TRUE"))
    }

    @Test func aStepNamedFinishedInTLAStillHasToReturn() throws {
        let path = Self.folder.appendingPathComponent("../../Sources/UpstreamParity/ValidationModels/OrderedCallModel.swift")
        let source = try String(contentsOf: path, encoding: .utf8)
        let model = try #require(Gate.check(source: source, file: path.lastPathComponent).models.first)
        let positions = try #require(model.processes.first?.positions.cases)
        #expect(positions.map(\.name) == ["start", "write", "finish", "finished"])
        #expect(positions.map(\.text) == ["start", "enter", "finished", "Done"])
        let tla = try model.exported().tla
        #expect(tla.contains(#"position' = "Done""#))
        #expect(tla.contains("Terminating ==\n    /\\ position = \"Done\""))
    }

    @Test func aReservedStepKeepsItsSwiftIdentityAcrossTheJump() throws {
        let source = """
            @TLAModel struct Reserved {
                private(set) var count = 0
                @Process private static func run() async throws {
                    try await begin()
                    try await IF()
                    try await end()
                }
                @Step private func begin() {}
                @Step private mutating func IF() { count += 1 }
                @Step private func end() {}
            }
            """
        let result = Gate.check(source: source, file: "Reserved.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let process = try #require(model.processes.first)
        let plan = try #require(process.plan)
        #expect(plan.turns.map(\.sourceLabel) == ["begin", "IF", "end"])
        let label = "__pcal_location_1"
        #expect(process.positions.cases.map(\.text) == ["begin", label, "end", "Done"])
        let exported = try model.exported()
        #expect(exported.identifiers.actions[TLAName(label)!] == "IF")
        #expect(exported.tla.contains("\(label) =="))
        #expect(exported.tla.contains("position' = \"\(label)\""))
        #expect(Gate.formalLocations(["IF", "__pcal_location_0"]) == ["__pcal_location_0_", "__pcal_location_0"])
    }

    @Test func equalLabelsInNestedProceduresKeepDistinctPositionsAndReturnSites() throws {
        let path = Self.folder.appendingPathComponent("../SwiftTLATests/Semantics/ScopedControlProjectionFixtures.swift")
        let source = try String(contentsOf: path, encoding: .utf8)
        let result = Gate.check(source: source, file: path.lastPathComponent)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let process = try #require(model.processes.first)
        let plan = try #require(process.plan)
        #expect(plan.turns.map(\.sourceLabel) == ["start", "enter", "enter", "resume", "finish"])
        let labels = ["start", "__pcal_location_2", "__pcal_location_4", "resume", "finish"]
        #expect(process.positions.cases.map(\.text) == labels + ["Done"])
        #expect(model.actions.map { $0.name.tla ?? $0.name.swift } == labels)
        let stack = try #require(plan.frames(at: 2))
        #expect(stack.map(\.procedure) == ["inner", "outer"])
        #expect(stack.map(\.resume) == [3, 4])
        let exported = try model.exported()
        #expect(Set(exported.identifiers.actions.keys.map(\.text)) == Set(labels))
    }

    @Test func anEmptyRangeStartsFinished() throws {
        let source = """
            @TLAModel struct Empty {
                private(set) var value = 0
                @Process private static func run() async throws {
                    for i in 1..<1 { try await put(i) }
                }
                @Step private mutating func put(_ i: Int) { value = i }
            }
            """
        let model = try #require(Gate.check(source: source, file: "Empty.swift").models.first)
        let position = try #require(model.fields.first { $0.name.swift == "position" })
        guard case .value(let start) = position.start, case .enumCase(let index, _) = start.kind else {
            Issue.record("Expected an initial process position")
            return
        }
        #expect(index == 1)
    }

    @Test func aModelWithoutAProcessStillDoesNotCheckForDeadlock() throws {
        let source = "@TLAModel struct M {\n    private(set) var a = 0\n    @Action mutating func f() throws { try #when(a == 0); a = 1 }\n}\n"
        let model = try #require(Gate.check(source: source, file: "M.swift").models.first)
        #expect(try model.exported().configuration.contains("CHECK_DEADLOCK FALSE"))
    }

    /// Each refusal names the authored place.
    @Test(arguments: [
        ("@Process private static func run() async throws { try await a(); try await left(); try await b(); try await right() }\n"
            + "@TLAName(\"Record\") private func left() async { await first() }\n"
            + "@TLAName(\"Record\") private func right() async { await second() }\n"
            + "@Step private func a() {}\n@Step private func b() {}\n@Step private func first() {}\n@Step private func second() {}",
            "Each stored procedure needs a distinct formal name.", "right"),
        ("@Process private static func run(_ id: Int) async throws { try await a(id) }\n@Step private func a(_ id: Int) {}",
            "Say which values `id` can take with `@In(...)`; only Bool, a `CaseIterable` enum and a type parameter need none.", "_ id: Int"),
        ("@Process private static func run() async throws { try await a(1) }\n@Step private func a(_ n: Int = 0) {}",
            "Name each input and pass its value at the await, without a default or a domain.", "_ n: Int = 0"),
        ("@Process private static func run() async throws { try await a() }\n@Step private func a() rethrows {}",
            "Write `throws` or `throws(SomeError)` on a step or procedure that can throw.", "rethrows"),
        ("@Process private static func run() async throws { try await finished() }\n@Step private func finished() {}",
            "`finished` is the position after the last step; name the step something else.", "finished"),
        ("@Process private static func run() async throws { try await a() }\n@TLAName(\"Done\") @Step private func a() {}",
            "`Done` is the position of a finished process. Give this step another formal name with `@TLAName(\"…\")`.", "a"),
        ("@Process private static func run() async throws { try await a() }\n@Step private func a() {}\n"
            + "@TLAName(\"Done\") @Action mutating func stop() { x = 1 }",
            "`Done` is the position of a finished process. Give this action another formal name with `@TLAName(\"…\")`.", "stop"),
        ("@Process private static func run() async throws { try await a() }\n@Step private func a() {}\n"
            + "@Action mutating func Done() { x = 1 }",
            "`Done` is the position of a finished process. Give this action another formal name with `@TLAName(\"…\")`.", "Done"),
        ("@Process private static func run() async throws { if let v = try await a() {} }\n@Step private mutating func a() -> Int { 1 }",
            "The process binds `a` in a condition, so it returns an optional.", "a()"),
        ("@Process private static func run() async throws { guard let v = try await a() else { return } }\n@Step private mutating func a() {}",
            "The process binds `a` in a condition, so it returns an optional.", "a()"),
        ("@Process private static func run() async throws { let v = try await p() }\n"
            + "private func p() async throws -> Bool { return try await a() }\n@Step private mutating func a() -> Int { 1 }",
            "This procedure must give bool.", "a()"),
        ("@Process private static func run() async throws { let v = try await p() }\nprivate func p() async throws -> Int { return 1 }",
            "End a procedure that gives a value with `return try await step()`.", "{ return 1 }"),
        ("@Process private static func run() async throws { for i in 2..<1 { try await a() } }\n@Step private mutating func a() {}",
            "A range starts at or below its upper bound.", "2..<1"),
        ("@Process private static func run() async throws { for i in 1...2 {} }",
            "Each iteration of a process loop must await a step.", "for"),
        ("@Process(fairness: .strong) private static func run() async throws { try await a() }\n@Step private func a() {}",
            "Use `@Fair(.strong) @Process` without a fairness argument.", "fairness: .strong"),
        ("@Process(\"Counter\") private static func run() async throws { try await a() }\n@Step private func a() {}",
            "@Process takes no arguments. The process is named by its function; "
                + "write `@TLAName(\"Name\") @Process` to give it another TLA+ name.", "\"Counter\""),
        ("@Fair(.each) @Process private static func run() async throws { try await a() }\n@Step private func a() {}",
            "A process is fair to each member. Use `@Fair(.strong)` for strong fairness. "
                + "`.each` and `on:` belong to actions.", "@Fair(.each)"),
        ("@Fair @Process private static func run() async throws { try await a() }\n@Step private mutating func a() { x = 1 }",
            "A process is fair already. Remove `@Fair` or use `@Fair(.strong)`.", "@Fair"),
        ("@Process private static func run() async throws { try await a(); try await a() }\n@Step private mutating func a() { x = 1 }",
            "`a` is awaited in one place in the process.", "a()"),
        ("@Process private static func run() async throws { try await b() }",
            "`b` is not a `@Step` of this model; a process awaits only its steps.", "b"),
        ("@Process private static func run() async throws { let v = try await a(); try await b(v) }\n"
            + "@Step private mutating func a() { x = 1 }\n@Step private mutating func b(_ v: Int) { x = v }",
            "The process keeps what `a` returns, so it returns a value that is not optional.", "a()"),
        ("@Process private static func run() async throws { while let v = try await a() { try await b(v) } }\n"
            + "@Step private mutating func a() -> Int { 1 }\n@Step private mutating func b(_ v: Int) { x = v }",
            "The process binds `a` in a condition, so it returns an optional.", "a()"),
        ("@Process private static func run() async throws { let x = try await a(); try await b(x) }\n"
            + "@Step private mutating func a() -> Int { 1 }\n@Step private mutating func b(_ v: Int) { x = v }",
            "`x` is a property already; give the kept value another name.", "x"),
        ("@Process private static func run() async throws { while true { } }",
            "A loop in a process awaits a `@Step`; otherwise it never gives way.", "while"),
        ("@Process private static func run() async throws { try await a() }\n@Step mutating func a() { x = 1 }",
            "The @Step `a` is not private, so code outside the model can run it out of turn. Mark it `private`.", "a"),
        ("@Process private static func run() async throws { try await a() }\n@Step private mutating func a() -> Bool { true }",
            "`a` returns a value: keep it with `let`, or test a Bool with `if`, `while` or `guard`.", "a()"),
        ("@Process private static func run() async throws { while try await a() { } }\n@Step private mutating func a() { x = 1 }",
            "The process tests what `a` returns, so it returns `Bool` or `Progress<Bool>`.", "a()"),
        ("@Step private mutating func a() { x = 1 }",
            "`a` is marked @Step, but this model has no @Process to await it. Remove @Step, or add a @Process.", "@Step"),
        ("private(set) var position = 0\n@Process private static func run() async throws { try await a() }\n@Step private mutating func a() { x = 1 }",
            "`position` is where the process waits; name the property something else.", "run"),
        ("@Process private static func run() async throws { try await a() }\n@Step private mutating func a() { x = 1 }\n"
            + "@Step private mutating func b() { x = 2 }",
            "No process awaits the step `b`. Await it in the @Process function or a procedure, or remove @Step.", "@Step"),
        ("@Process private static func run() async throws { try await begin(); try await p(1); try await q(2) }\n"
            + "private func p(_ n: Int) async throws { try await a(n) }\n"
            + "private func q(_ n: Int) async throws { try await b(n) }\n"
            + "@Step private func begin() {}\n@Step private func a(_ n: Int) {}\n@Step private func b(_ n: Int) {}",
            "Two procedures name the parameter slot 'parameter0'.", "q"),
        ("@Process private static func run() async throws { let saved = try await begin(); try await p(saved) }\n"
            + "private func p(_ n: Int) async throws { try await a(n) }\n"
            + "@Step private func begin() -> Int { x }\n@Step private func a(_ n: Int) {}",
            "Pass procedure 'p' a literal, the process identifier or a parameter.", "saved"),
        ("@Process private static func run() async throws { try await begin(); try await p([1, 2]) }\n"
            + "private func p(_ n: [Int]) async throws { try await a(n) }\n"
            + "@Step private func begin() {}\n@Step private func a(_ n: [Int]) {}",
            "Use an Int, Bool or String procedure parameter without a domain.", "_ n: [Int]"),
        ("@Process private static func run() async throws { try await p() }\n"
            + "private func p() async throws { try await a() }\n"
            + "private func p(_ n: Int) async throws { try await a() }\n@Step private func a() {}",
            "A procedure is an async instance method with one definition.", "() async throws"),
        ("@Process private static func run() async throws { try await p(1, 2) }\n"
            + "private func p(_ n: Int, _ n: Int) async throws { try await a(n) }\n@Step private func a(_ x: Int) {}",
            "Give each procedure parameter a distinct name.", "n"),
        ("@Process private static func run() async throws { try await p() }\n"
            + "private func p() async throws { try await wait() }\nprivate func wait() async throws {}",
            "A procedure awaits only the model's synchronous steps and other procedures.", "{ try await wait() }"),
        ("@Process private static func run() async throws { try await p(); try await p() }\n"
            + "private func p() async throws { try await a() }\n@Step private mutating func a() { x = 1 }",
            "`p` is awaited in one place in the process.", "p()"),
        ("@Process private static func run() async throws { let v = try await p(); try await b(v) }\n"
            + "private func p() async throws { try await a() }\n@Step private mutating func a() { x = 1 }\n"
            + "@Step private mutating func b(_ v: Int) { x = v }",
            "The procedure `p` returns nothing. Await it on its own line.", "p()"),
        ("@Process private static func run() async throws { try await a() }\n@Step private mutating func a() { x = 1 }\n"
            + "static func p() async throws {}",
            "A procedure is a `private func name() async throws` and may return a value.", "p")
    ] as [(String, String, String)])
    func aProcessOutsideTheSubsetIsRefused(members: String, message: String, place: String) throws {
        let source = "@TLAModel struct M {\n    private(set) var x = 0\n\(members)\n}\n"
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.models.isEmpty)
        let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
        #expect(diagnostic.message == message)
        let bytes = Array(source.utf8)[diagnostic.span.utf8]
        #expect(String(decoding: bytes, as: UTF8.self) == place)
    }
}

extension ProcessGateTests {
    @Test func aHelperCanReadPositionsButCannotUseStateToChangeTheFamily() throws {
        let source = """
            @TLAModel struct Team {
                private(set) var count = 0
                var team: Set<Int> { [1, 2] }
                var finished: Bool { positionDomain == team && team.allSatisfy { id in position[id] == .finished } }
                @Process private static func run(@In(\\Self.team) id: Int) async throws {
                    try await advance()
                }
                @Step private mutating func advance() { count += 1 }
                @Invariant var complete: Bool { !finished || count == 2 }
            }
            """
        let result = Gate.check(source: source, file: "Team.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.tla.contains("DOMAIN position = team"))
        let changing = source.replacingOccurrences(of: "[1, 2]", with: "[1, count]")
        let invalid = Gate.check(source: changing, file: "Team.swift")
        #expect(invalid.diagnostics.contains { $0.message.contains("constants and settings, not state") })
    }
}
