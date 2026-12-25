import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLAGateCore
import Testing

/// How the gate reads a process's turns: the helpers a turn runs as statements, where `break` is accepted, the
/// continuation after a procedure that never returns, and the names of the machine's copies.
struct TurnReadingTests {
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
        // A placeholder of the expected type stands for each untried call; a tried one may refuse, so it stays unread.
        #expect(checked.shapeModel == nil)
    }

    @Test("A step that calls a type another file declares runs in place when every such call is untried")
    func untriedHelperCallsKeepTheShape() throws {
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
        #expect(checked.shapeModel != nil)
        #expect(checked.inPlaceSteps == ["bump", "toggle"])
    }

    @Test("Two calls on other files' types read as one placeholder, so neither proves the other: a late test is not in place")
    func placeholdersProveNothing() throws {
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
        #expect(checked.shapeModel != nil)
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

    @Test("The own part of a holder with its own process reads which of its steps run in place from its view")
    func ownPartWithAProcessRunsInPlace() throws {
        let source = """
            @TLAModel struct Desk {
                @Outputs enum Output: Hashable, Sendable { case done }
                private(set) var rung = false
                @Linked var bell: Bell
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
        // The own part's view, as `WiredSystemSyntax` writes it: no member, and an action that reaches one is empty.
        let view = """
            @TLAModel struct Desk {
                @Outputs enum Output: Hashable, Sendable { case done }
                private(set) var rung = false
                @Action mutating func ring() throws {}
                @Process private static func run() async throws { try await finish() }
                @Step private mutating func finish() throws {
                    try #when(rung)
                    outputs.done()
                }
            }
            """
        func parsed(_ text: String) throws -> StructDeclSyntax {
            try #require(Parser.parse(source: text).statements.first?.item.as(StructDeclSyntax.self))
        }
        let own = try #require(try Gate.check(declaration: parsed(source)).forOwnPart(parsed(view)))
        #expect(own.inPlaceSteps.contains("finish"))
        #expect(own.inPlaceSteps.contains("ring"))
        // `finish` writes nothing but its output: a turn of it that stayed put would compare what it said.
        #expect(own.writtenFields["finish"] == [])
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

    @Test("`isEnabled` after a write is refused: Swift would ask about a half-made state")
    func enabledAfterAWriteRefused() throws {
        let source = """
            import SwiftTLA
            @TLAModel struct AsksLate {
                private(set) var opened = false
                private(set) var count = 0
                @Action mutating func open() throws {
                    try #when(!opened)
                    opened = true
                }
                @Action mutating func late() throws {
                    try #when(count < 3)
                    count += 1
                    if isEnabled(.action(.open)) { count += 10 }
                }
            }
            """
        let messages = Gate.check(source: source, file: "AsksLate.swift").diagnostics.map(\.message)
        #expect(messages.contains { $0.contains("comes after the step has changed the model") }, "\(messages)")
    }

    /// Refused today, a gap to fix later: a model's own enum named `Int` or `String`. The test model that ran these
    /// (DescribedIntegerState) compiled only in a target without the gate, on the old machine.
    @Test("A model's own enum named Int is refused today")
    func ownIntEnumRefusedToday() throws {
        let source = """
            import SwiftTLA
            @TLAModel struct DescribedIntegerState {
                enum Int: Swift.Int, CaseIterable { case low = 1, high = 2 }
                private(set) var rank: Int = Int.low
                @Action mutating func advance() { rank = Int.high }
            }
            """
        let messages = Gate.check(source: source, file: "Described.swift").diagnostics.map(\.message)
        #expect(messages.contains { $0.contains("An enum is plain, `Int` or `String` here") }, "\(messages)")
    }

    /// A `OneOf` alternative is a record or a plain enum case; a String or an Int is refused.
    @Test("A OneOf with a String alternative is refused")
    func oneOfWithStringRefused() throws {
        let source = """
            import SwiftTLA
            @TLAModel struct UnionOfString {
                enum Token: CaseIterable { case reference }
                typealias Tag = OneOf<Token, String>
                private(set) var tags: Set<Tag> = []
                @Action mutating func add() { tags.insert(Tag.first(Token.reference)) }
            }
            """
        let messages = Gate.check(source: source, file: "Union.swift").diagnostics.map(\.message)
        #expect(messages.contains { $0.contains("Use records and plain enum cases as the alternatives of `OneOf`") },
                "\(messages)")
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
