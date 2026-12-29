import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLAGateCore
import Testing

/// How the gate reads a process's turns: the helpers a turn runs as statements, where `break` is accepted, the
/// continuation after a procedure that never returns, and the names of the machine's copies.
struct TurnReadingTests {
    @Test("Process steps resolve the same input as actions and must ask before writing")
    func processEnabledness() throws {
        func model(_ body: String) throws -> Gate.DeclarationResult {
            let source = """
                @TLAModel struct Waiter {
                    private(set) var ready = false
                    private(set) var count = 0
                    @Action mutating func open() throws {
                        try #when(!ready)
                        ready = true
                    }
                    @Process private static func run() async throws { try await move() }
                    @Step private mutating func move() throws { \(body) }
                }
                """
            let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
            return Gate.check(declaration: model)
        }
        let early = try model("try #when(!isEnabled(.action(.open))); count += 1")
        #expect(early.model != nil)
        #expect(early.inPlaceSteps == ["open", "move"])
        #expect(early.processes.first?.plan?.turns.first?.asksEnabledness == true)
        let late = try model("count += 1; if isEnabled(.action(.open)) { count += 1 }")
        #expect(late.diagnostics.contains { $0.message.contains("half-made state") })
        #expect(!late.inPlaceSteps.contains("move"))
    }

    @Test(arguments: [
        "opened = true; return isEnabled(.action(.open))",
        "opened = true; return available",
        "if !opened { opened = true }; return canOpen",
        "opened = true; asked = available; return asked",
        "opened = true; let value = try #oneOf(buffer); return value == 0"
    ])
    func queryOrderIncludesRepliesAndHelpers(_ late: String) throws {
        func check(_ body: String, expecting message: String?) throws {
            let source = """
                @TLAModel struct Window {
                    private(set) var opened = false
                    private(set) var asked = false
                    private(set) var buffer: [Int] = []
                    var available: Bool { isEnabled(.action(.open)) }
                    var canOpen: Bool { available }
                    @Action mutating func open() throws { try #when(!opened); opened = true }
                    @Action mutating func ask() throws -> Bool { \(body) }
                }
                """
            let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
            let declaration = Gate.check(declaration: model)
            let target = Gate.check(source: source, file: "Window.swift")
            if let message {
                #expect(declaration.diagnostics.contains { $0.message.contains(message) })
                #expect(target.diagnostics.contains { $0.message.contains(message) })
                #expect(target.models.isEmpty)
            } else {
                #expect(declaration.diagnostics.isEmpty)
                #expect(target.diagnostics.isEmpty)
                #expect(target.models.count == 1)
            }
        }
        try check("let allowed = canOpen; opened = true; return allowed", expecting: nil)
        try check("if !opened { opened = true } else { asked = available }; return asked", expecting: nil)
        try check(late, expecting: late.contains("#oneOf") ? "nothing to pick" : "half-made state")
    }

    private func check(_ members: String) -> Gate.Result {
        Gate.check(source: """
            @TLAModel struct M {
                enum Phase: String, CaseIterable { case idle, busy }
                private(set) var count = 0
                private(set) var flag = false
                private(set) var phase: Phase = .idle
            \(members)
            }
            """, file: "M.swift")
    }

    @Test("A throwing helper that asserts is a statement helper, called from a step")
    func throwingHelperFromAStep() throws {
        let result = check("""
            @Process private static func run() async throws { try await a() }
            @Step private mutating func a() throws { try bump() }
            private mutating func bump() throws {
                assert(count < 3)
                count += 1
            }
            """)
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let turn = try #require(result.models.first?.processes.first?.plan?.turns.first)
        #expect(turn.assertions.count == 1)
    }

    @Test("A throwing helper that asserts is a statement helper, called from an inferred region")
    func throwingHelperFromARegion() throws {
        let result = check("""
            @Process private static func run() async throws {
                try await a()
                try bump()
            }
            @Step private mutating func a() { flag = true }
            private mutating func bump() throws {
                assert(count < 3)
                count += 1
            }
            """)
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let turns = try #require(result.models.first?.processes.first?.plan?.turns)
        #expect(turns.map(\.assertions.count) == [0, 1])
    }

    @Test("A helper may name the error it throws")
    func typedThrowsHelper() {
        let found = check("""
            @Process private static func run() async throws { try await a() }
            @Step private mutating func a() throws(Refusal) { try bump() }
            private mutating func bump() throws(Refusal) { try #when(count < 3); count += 1 }
            """).diagnostics.map(\.message)
        #expect(found.isEmpty, "\(found)")
    }

    @Test("`break` with statements after it on its path is refused where it is written")
    func earlyBreak() throws {
        let source = """
            @Process private static func run() async throws { try await a() }
            @Step private mutating func a() {
                switch phase {
                case .idle:
                    if flag { break }
                    count += 1
                default:
                    break
                }
            }
            """
        let diagnostics = check(source).diagnostics
        let refusal = try #require(diagnostics.first { $0.message.contains("`break`") }, "\(diagnostics)")
        #expect(refusal.message
            == "`break` here skips the rest of its case. Write the rest under `if`/`else`; `break` ends a case only where nothing follows it.")
        #expect(refusal.span.utf8.count == "break".utf8.count)
    }

    @Test("A switch with `default: break` in a process body is an inferred region")
    func switchInAProcessBody() {
        let result = check("""
            @Process private static func run() async throws {
                try await a()
                switch phase {
                case .idle: count = 1
                default: break
                }
            }
            @Step private mutating func a() { flag = true }
            """)
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
    }

    #if os(macOS) || os(Linux)
    @Test("A procedure that never returns still has its continuation read")
    func continuationAfterAnEndlessProcedure() async {
        await #expect(processExitsWith: .success) {
            let result = Gate.check(source: """
                @TLAModel struct M {
                    private(set) var count = 0
                    @Process private static func run() async throws {
                        try await start()
                        try await work()
                        count += 1
                    }
                    @Step private mutating func start() { count = 1 }
                    private mutating func work() async {
                        while true { await tick() }
                    }
                    @Step private mutating func tick() { count = (count + 1) % 3 }
                }
                """, file: "M.swift")
            precondition(result.diagnostics.isEmpty, "\(result.diagnostics)")
        }
    }
    #endif

    @Test("A step that asserts, itself or through a helper, runs in place")
    func assertingStepsRunInPlace() throws {
        let source = """
            @TLAModel struct M {
                private(set) var log: [Int] = []
                @Process private static func run() async throws {
                    try await write()
                    try await check()
                    try await plain()
                }
                @Step private mutating func write() {
                    log.append(1)
                    assert(log.isEmpty)
                }
                @Step private mutating func check() {
                    log.append(2)
                    verify()
                }
                @Step private mutating func plain() { log.append(3) }
                private func verify() { assert(log.count < 9) }
            }
            """
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: model)
        #expect(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        #expect(checked.inPlaceSteps == ["write", "check", "plain"])
    }

    @Test("A step that asks isEnabled before its first write runs in place; asking after one is a compile error")
    func enablednessAsksBeforeWriting() throws {
        let source = """
            @TLAModel struct M {
                private(set) var opened = false
                private(set) var count = 0
                @Action mutating func open() throws {
                    try #when(!opened)
                    opened = true
                }
                @Action mutating func early() throws {
                    try #when(!isEnabled(.action(.open)) && count < 3)
                    count += 1
                }
            }
            """
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: model)
        #expect(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        #expect(checked.inPlaceSteps == ["open", "early"])
    }

    @Test("A tried call on a type another file declares may refuse, so the model's shape stays unread")
    func triedHelperCallLeavesTheShapeUnread() throws {
        let source = """
            @TLAModel struct M {
                private(set) var count = 0
                private(set) var open = false
                @Action mutating func bump() throws {
                    try #when(!Rules.full(count) && Rules.allows(count, open: open))
                    count = open ? Rules.next(count) : count + 1
                }
                @Action mutating func toggle() {
                    open = Rules.flip(open) ? !open : open
                }
                @Action mutating func risky() throws {
                    try Rules.check(count)
                    count += 1
                }
            }
            """
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: model)
        // The one-declaration read can't see `Rules`, so it has no model; the module gate checks the real one.
        #expect(checked.model == nil)
        #expect(checked.choosingInputs == nil)
    }

    @Test("Unresolved helpers cannot authorize in-place dispatch, even when the caller uses no try")
    func unknownHelpersNeedIsolation() throws {
        let source = """
            @TLAModel struct M {
                private(set) var count = 0
                private(set) var open = false
                @Action mutating func bump() throws {
                    try #when(!Rules.full(count) && Rules.allows(count, open: open))
                    count = Rules.wraps(count) ? 0 : count + 1
                }
                @Action mutating func toggle() {
                    open = Rules.flip(open) ? !open : open
                }
            }
            """
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: model)
        #expect(checked.model == nil)
        #expect(checked.choosingInputs == nil)
        #expect(checked.inPlaceSteps.isEmpty)
        #expect(checked.pickingSteps.isEmpty)
        #expect(checked.stillSteps.isEmpty)
    }

    @Test("An array helper must resolve before its caller can run in place")
    func externalArrayResultPreservesTheTurnBoundary() throws {
        let source = """
            @TLAModel struct History {
                private(set) var done = false
                private(set) var entries: [Int] = [3]
                @Action mutating func finish() throws {
                    try #when(!done)
                    done = true
                    entries = done ? Rules.save(entries) : entries
                }
            }
            """
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: model)
        #expect(checked.model == nil)
        #expect(checked.choosingInputs == nil)
        #expect(checked.inPlaceSteps.isEmpty)
        #expect(checked.writtenFields.isEmpty)
        #expect(!checked.stillSteps.contains("finish"))
        #expect(Gate.check(source: source, file: "History.swift").models.isEmpty)
        let wrong = "@TLALibrary enum Rules { static func save(_ entries: [Int]) -> Bool { true } }"
        #expect(Gate.check(source: wrong + "\n" + source, file: "History.swift").models.isEmpty)
        let library = "@TLALibrary enum Rules { static func save(_ entries: [Int]) -> [Int] { entries } }"
        let linked = Gate.check(source: library + "\n" + source, file: "History.swift")
        #expect(linked.diagnostics.isEmpty, "\(linked.diagnostics)")
        let resolved = try #require(linked.models.first)
        #expect(resolved.helpers.map(\.name.swift) == ["Rules.save"])
        let bound = Gate.$linkedShared.withValue([library]) { Gate.check(declaration: model) }
        #expect(bound.inPlaceSteps == ["finish"])
        #expect(bound.choosingInputs?.isEmpty == true)
        #expect(bound.writtenFields["finish"] == ["done", "entries"])
    }

    @Test("A late guard on an array write can refuse even when the external helper is resolved")
    func externalArrayCallsDoNotProveAcceptance() throws {
        let source = """
            @TLAModel struct History {
                private(set) var entries: [Int] = []
                @Action mutating func update() throws {
                    entries = Rules.save(entries)
                    try #when(entries.count > 0)
                }
            }
            """
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: model)
        #expect(checked.choosingInputs == nil)
        #expect(checked.inPlaceSteps.isEmpty)
        let library = "@TLALibrary enum Rules { static func save(_ entries: [Int]) -> [Int] { entries } }"
        let linked = Gate.check(source: library + "\n" + source, file: "History.swift")
        #expect(linked.diagnostics.contains { $0.message.hasPrefix("`try #when` comes before the first assignment") })
    }

    @Test("Only a fully resolved helper can prove a repeated guard")
    func externalArrayShapeRequiresPlainReads() throws {
        let source = """
            @TLAModel struct History {
                private(set) var ready = true
                private(set) var entries: [Int] = []
                @Action mutating func update() throws {
                    try #when(ready)
                    entries = Rules.save(entries)
                    try #when(ready)
                }
            }
            """
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: model)
        #expect(checked.model == nil)
        #expect(checked.choosingInputs == nil)
        #expect(checked.inPlaceSteps.isEmpty)
        let library = "@TLALibrary enum Rules { static func save(_ entries: [Int]) -> [Int] { entries } }"
        let linked = Gate.check(source: library + "\n" + source, file: "History.swift")
        #expect(linked.diagnostics.isEmpty, "\(linked.diagnostics)")
        #expect(linked.models.count == 1)

        let tried = source.replacingOccurrences(of: "Rules.save", with: "try Rules.save")
        let throwing = try #require(Parser.parse(source: tried).statements.first?.item.as(StructDeclSyntax.self))
        #expect(Gate.check(declaration: throwing).choosingInputs == nil)
        let nested = source.replacingOccurrences(of: "Rules.save(entries)", with: "Rules.save(entries.reversed())")
        let wrapped = try #require(Parser.parse(source: nested).statements.first?.item.as(StructDeclSyntax.self))
        #expect(Gate.check(declaration: wrapped).choosingInputs == nil)
    }

    @Test("Two unresolved calls cannot prove each other")
    func unresolvedGuardsProveNothing() throws {
        let source = """
            @TLAModel struct M {
                private(set) var count = 0
                private(set) var limit = 3
                @Action mutating func branch() throws {
                    count += 1
                    if Rules.a(limit) {
                        try #when(Rules.b(limit))
                    }
                }
            }
            """
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: model)
        #expect(checked.choosingInputs == nil)
        #expect(checked.inPlaceSteps.isEmpty)
    }

    @Test("A step that picks before its first write runs in place, trying the next value; one that writes first does not")
    func pickingStepsRunInPlace() throws {
        let source = """
            @TLAModel struct M {
                private(set) var value = 0
                private(set) var blocked = 2
                @Action mutating func roll() throws {
                    let next = try #oneOf(1...3)
                    try #when(next != blocked)
                    value = next
                }
                @Action mutating func branch() throws {
                    if try #oneOf([true, false]) {
                        try #when(blocked == 0)
                        value = 1
                    } else {
                        value = 2
                    }
                }
                @Action mutating func late() throws {
                    value += 1
                    let next = try #oneOf(1...3)
                    value = next
                }
                @Action mutating func plain() { value = 0 }
            }
            """
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: model)
        #expect(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        #expect(checked.pickingSteps == ["roll", "branch"])
        #expect(checked.choosingInputs == ["roll", "branch", "late"])
        #expect(checked.inPlaceSteps == ["plain"])
    }

    @Test("A holder's step that picks and calls a member another file declares picks in place, never plainly in place")
    func holderPickingStepCallsAMember() throws {
        let source = """
            @TLAModel struct Hall {
                @Owned private(set) var doors = Doors()
                @Action mutating func enter() throws {
                    if try #oneOf([true, false]) {
                        try doors.first()
                    } else {
                        try doors.second()
                    }
                }
                @Action mutating func knock() throws { try doors.first() }
            }
            """
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: model)
        #expect(!checked.inPlaceSteps.contains("enter"))
    }

    @Test func turnWritesUseTheCheckedBranchAndIgnoreTheOutputReset() throws {
        let source = """
            @TLAModel struct Bell {
                @Outputs enum Output: Hashable, Sendable { case ding }
                private(set) var rang = false
                @Process private static func run() async throws {
                    try await prepare()
                    try await finish()
                }
                @Step private mutating func prepare() { rang = true }
                @Step private mutating func finish() {
                    if rang { outputs.ding() }
                }
            }
            """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: declaration)
        try #require(checked.model != nil, "\(checked.unresolved)")
        #expect(checked.effects?.operations["prepare"]?.outputs == 0)
        #expect(checked.effects?.operations["finish"]?.outputs == 1)
        #expect(checked.stillSteps.isEmpty)
        #expect(checked.writtenFields["prepare"] == ["rang"])
        #expect(checked.writtenFields["finish"] == [])
    }

    @Test("A holder's actual send and process turn retain separate write sets")
    func holderWithAProcessRunsInPlace() throws {
        let source = """
            @TLAModel struct Desk {
                @Outputs enum Output: Hashable, Sendable { case done }
                private(set) var rung = false
                @Linked var bell = Bell()
                @Action mutating func ring() throws {
                    try $bell.send(.ring)
                    rung = true
                }
                @Process private static func run() async throws { try await finish() }
                @Step private mutating func finish() throws {
                    try #when(rung)
                    outputs.done()
                }
            }
            """
        let bell = """
            @TLAModel struct Bell {
                private(set) var rang = false
                @Action mutating func ring() { rang = true }
            }
            """
        let accepted = Gate.engineDeclarations(in: [
            ("Desk.swift", Parser.parse(source: source)),
            ("Bell.swift", Parser.parse(source: bell))
        ])
        #expect(accepted.diagnostics.isEmpty, "\(accepted.diagnostics)")
        let own = try #require(accepted.declarations["Desk.swift"])
        let model = try #require(own.model)
        let turn = try #require(own.processes.first?.steps.first)
        #expect(model.actions[turn].name.unescapedSwift == "finish")
        #expect(!own.stillSteps.contains("ring"))
        #expect(own.writtenFields["ring"] == nil)
        #expect(own.inPlaceSteps.contains("finish"))
        #expect(own.inPlaceSteps.contains("ring"))
        // `finish` writes nothing but its output: a turn of it that stayed put would compare what it said.
        #expect(own.writtenFields["finish"] == [])
    }

    @Test func aComposedQueryKeepsTheJudgedOwnerAndRole() throws {
        let leaf = """
            @TLAModel struct Receiver {
                private(set) var finished = false
                @Action mutating func clear() { finished = false }
                @Process private static func run() async throws { try await deliver() }
                @Step private mutating func deliver() { finished = true }
            }
            """
        let holder = """
            @TLAModel struct Control {
                @Owned private(set) var room = Receiver()
                private(set) var seen = false
                @Action mutating func observe() throws {
                    try #when(isEnabled(.action(.deliver)))
                    seen = true
                }
                @Process private static func run() async throws { try await clear() }
                @Step private mutating func clear() { seen = false }
                @Invariant var prior: Bool { previous.room.finished || !seen }
            }
            """
        let result = Gate.engineDeclarations(in: [
            ("Control.swift", Parser.parse(source: holder)),
            ("Receiver.swift", Parser.parse(source: leaf))
        ])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let owner = try #require(result.declarations["Control.swift"])
        let body = try #require(owner.model)
        let site = try #require(owner.queriedSites.first)
        #expect(site.handles == ["room"])
        #expect(site.site.path.count == 1)
        #expect(owner.heldQueryUsers == ["observe"])
        let inputs = try #require(owner.authoredInputs)
        #expect(inputs.map { $0.name.unescapedSwift } == ["observe"])
        #expect(inputs.first?.queriedActions == [site.site.action])
        #expect(body.actions[site.site.action].name.unescapedSwift == "room.deliver")
        #expect(owner.turnActions.map { body.actions[$0].name.unescapedSwift } == ["clear"])
        #expect(owner.header?.checks.values.contains { $0.readsPrevious } == true)
        #expect(body.claims.contains { $0.name.swift == "prior" && $0.role == .step })
    }

    @Test("Only synchronous callees and their handlers can disqualify an otherwise safe reply")
    func inputCommitScopes() throws {
        for site in ["unused", "before", "after", "handler"] {
            let member = """
                @TLAModel struct Bell {
                    @Outputs enum Output: Hashable, Sendable { case rang }
                    private(set) var struck = false
                    @Action mutating func ring() {
                        \(site == "before" ? "assert(!struck)" : "")
                        struck = true
                        outputs.rang()
                        \(site == "after" ? "assert(!struck)" : "")
                    }
                    @Action mutating func unused() { assert(!struck) }
                }
                """
            let owner = """
                @TLAModel struct Desk {
                    @Owned private(set) var bell = Bell()
                    private(set) var heard = false
                    @Action mutating func notify() { bell.ring() }
                    @Action mutating func reset() { heard = false }
                    @Outputs(of: \\Self.bell)
                    private mutating func handle(_ output: Bell.Output) {
                        switch output {
                        case .rang:
                            \(site == "handler" ? "assert(!heard)" : "")
                            heard = true
                        }
                    }
                }
                """
            let bound = Gate.engineDeclarations(in: [
                ("Desk.swift", Parser.parse(source: owner)),
                ("Bell.swift", Parser.parse(source: member))
            ])
            try #require(bound.diagnostics.isEmpty, "\(bound.diagnostics)")
            let desk = try #require(bound.declarations["Desk.swift"])
            #expect(desk.inputCommitments.map(\.name) == ["notify", "reset"])
            #expect(desk.inputCommitments.map(\.inPlace) == [site == "unused", true])
            let child = try #require(bound.declarations["Bell.swift"])
            #expect(child.inputCommitments.map(\.inPlace) == [site != "before" && site != "after", false])
        }
    }

    @Test("`Swift.assert` in a model is refused: the model's `assert` is the one the check sees")
    func qualifiedAssertRefused() throws {
        let source = """
            @TLAModel struct M {
                private(set) var count = 0
                @Process private static func run() async throws { try await step() }
                @Step private mutating func step() {
                    count = 1
                    Swift.assert(count == 1)
                }
            }
            """
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let messages = Gate.check(declaration: model).diagnostics.map(\.message)
        #expect(messages.contains { $0.contains("`Swift.assert` is left out of release builds") }, "\(messages)")
    }

    /// Reports and the generated Swift both show these names, so each must be an identifier.
    @Test("An unnamed step is named for where it is, and testing an awaited value is not a step", arguments: [
        ("while true { count += 1; try await serve() }",
         "@Step private mutating func serve() { count = 0 }", ["startRun", "serve"]),
        ("try await `my step`(); count = 2",
         "@Step private mutating func `my step`() { count = 1 }", ["my step", "afterMyStep"]),
        ("let ok = try await decide(); guard ok else { return }; try await serve()",
         "@Step private func decide() -> Bool { count == 0 }; @Step private mutating func serve() { count = 1 }",
         ["decide", "serve"]),
        ("let ok = try await decide(); guard ok else { count = 9; return }; try await charge(); try await serve()",
         """
         @Step private func decide() -> Bool { count == 0 }
         private mutating func charge() async throws { try await bill(); try await pay() }
         @Step private mutating func bill() { count = 1 }
         @Step private mutating func pay() { count = 2 }
         @Step private mutating func serve() { count = 3 }
         """, ["decide", "afterDecide", "bill", "pay", "serve"])
    ])
    func unnamedStepNames(body: String, steps: String, expected: [String]) throws {
        let checked = Gate.check(source: """
            @TLAModel struct M {
                private(set) var count = 0
                @Process private mutating func run() async throws { \(body) }
                \(steps)
            }
            """, file: "M.swift")
        #expect(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let plan = try #require(checked.models.first?.processes.first?.plan)
        #expect(Set(plan.turns.map(\.name)) == Set(expected))
    }
}
