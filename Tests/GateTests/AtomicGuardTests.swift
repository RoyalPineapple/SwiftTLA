import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// Every refusal in a step comes before the step's first write: Swift makes the changes above a refusal before it says
/// no, and nothing undoes them. A refusal is `try #when`, a `#oneOf` that can have nothing to pick from, or a call
/// that brings either in. A write is a field assignment, a mutating call on a field, an output or a member's action.
struct AtomicGuardTests {
    /// The refusals of a model with one action whose body is `body`, as "line: message start".
    static func refusals(_ body: String) -> [String] {
        let source = """
            @TLAModel struct M {
                @Outputs enum Output: Hashable, Sendable { case said(value: Int) }
                private(set) var a = 0
                private(set) var queue: [Int] = []
                private(set) var waiting: Set<Int> = [1, 2]
                @Action mutating func f() throws {
                    \(body)
                }
                @Action mutating func g() { a = 0 }
            }
            """
        return Gate.check(source: source, file: "Model.swift").diagnostics.filter { $0.severity == .error }
            .map { "\($0.line): \($0.message.prefix(20))" }
    }

    @Test("`isEnabled` after a write asks about a half-changed state", arguments: [
        "a = 1; if isEnabled(.action(.g)) { queue.append(1) }",
        "a = 1; queue.append(isEnabled(.action(.g)) ? 1 : 0)",
        "outputs.said(value: 1); let open = isEnabled(.action(.g)); a = open ? 1 : 0"
    ])
    func enabledAfterAWriteIsRefused(body: String) {
        #expect(Self.refusals(body) == ["7: `isEnabled` here com"])
    }

    @Test("`isEnabled` above the first write is the step's own question")
    func enabledBeforeAWriteIsAccepted() {
        #expect(Self.refusals("let open = isEnabled(.action(.g)); a = 1; if open { queue.append(1) }").isEmpty)
    }

    /// The refusals of a holder whose method for a linked member's outputs has the body `body`.
    static func linkedHandlerRefusals(_ body: String) -> [String] {
        let source = """
            @TLAModel struct Chime {
                @Outputs enum Output { case rang(value: Int) }
                @Action mutating func ring() { outputs.rang(value: 1) }
            }
            @TLAModel struct Door {
                @Linked var chime = Chime()
                private(set) var seen = 0
                @Action mutating func press() throws { try $chime.send(.ring) }
                @Outputs(of: \\Self.$chime)
                private mutating func heard(_ output: Chime.Output) throws {
                    switch output {
                    case .rang: \(body)
                    }
                }
            }
            """
        return Gate.check(source: source, file: "Door.swift").diagnostics.filter { $0.severity == .error }
            .map { "\($0.line): \($0.message.prefix(20))" }
    }

    @Test("A linked member's output waits in its outbox while the method says no, so the method tests first")
    func aLinkedOutputMethodKeepsTheRule() {
        #expect(Self.linkedHandlerRefusals("seen += 1; try #when(seen < 2)") == ["12: `try #when` comes be"])
        #expect(Self.linkedHandlerRefusals("try #when(seen < 2); seen += 1").isEmpty)
    }

    /// The refusals of a hub of linked lights whose `act` has the body `body`.
    static func hubRefusals(_ body: String, capacity: Int = 1) -> [String] {
        let source = """
            @TLAModel struct Light {
                private(set) var on = false
                @Action mutating func toggle() { on = !on }
            }
            @TLAModel struct Hub {
                @Linked(capacity: \(capacity)) var lights: [MemberID<Light>: Light] = [:]
                private(set) var count = 0
                @Action mutating func act(_ id: MemberID<Light>) throws {
                    \(body)
                }
            }
            """
        return Gate.check(source: source, file: "Hub.swift", copies: ["lights": 2]).diagnostics.filter { $0.severity == .error }
            .map { "\($0.line): \($0.message.prefix(20))" }
    }

    @Test("A send to a linked copy waits for room, so it comes before the step's first write", arguments: [
        "count += 1; try $lights[id]?.send(.toggle)",
        // Inserted under a live id, the copy keeps its mailbox.
        "$lights.insert(Light(), forKey: id); try $lights[id]?.send(.toggle)",
        // Two sends to a new copy that holds one.
        "try #when($lights[id] == nil); $lights.insert(Light(), forKey: id); try $lights[id]?.send(.toggle); try $lights[id]?.send(.toggle)",
        // Removed between the insert and the send.
        "try #when($lights[id] == nil); $lights.insert(Light(), forKey: id); $lights.removeValue(forKey: id); try $lights[id]?.send(.toggle)",
        // A proof inside a branch holds only on some paths.
        "if count > 5 { try #when($lights[id] == nil) }; $lights.insert(Light(), forKey: id); count += 1; try $lights[id]?.send(.toggle)",
        "if count > 5 { $lights.removeValue(forKey: id) }; $lights.insert(Light(), forKey: id); count += 1; try $lights[id]?.send(.toggle)",
        // A second insert under the same live id keeps the mailbox the first send filled.
        "try #when($lights[id] == nil); $lights.insert(Light(), forKey: id); try $lights[id]?.send(.toggle); "
            + "$lights.insert(Light(), forKey: id); try $lights[id]?.send(.toggle)",
        // Two names for what may be one copy.
        "let other = id; try #when($lights[id] == nil); try #when($lights[other] == nil); $lights.insert(Light(), forKey: id); "
            + "$lights.insert(Light(), forKey: other); try $lights[id]?.send(.toggle); try $lights[other]?.send(.toggle)"
    ])
    func aCopySendAfterAWriteIsRefused(body: String) {
        #expect(Self.hubRefusals(body) == ["9: This send waits for "])
    }

    @Test("A send before the first write, or to a copy this step made, has room", arguments: [
        ("try $lights[id]?.send(.toggle); count += 1", 1),
        ("try #when($lights[id] == nil); $lights.insert(Light(), forKey: id); try $lights[id]?.send(.toggle)", 1),
        ("$lights.removeValue(forKey: id); $lights.insert(Light(), forKey: id); try $lights[id]?.send(.toggle)", 1),
        ("try #when($lights[id] == nil); $lights.insert(Light(), forKey: id); try $lights[id]?.send(.toggle); "
            + "try $lights[id]?.send(.toggle)", 2)
    ])
    func aCopySendWithRoomIsAccepted(body: String, capacity: Int) {
        #expect(Self.hubRefusals(body, capacity: capacity).isEmpty)
    }

    /// The refusals of a model whose process asks a service and then runs `after`.
    static func serviceRefusals(_ after: String) -> [String] {
        let source = """
            @TLAModel struct Poll {
                protocol Probe: Sendable { func ready() async -> Bool }
                @Service @Fair var probe: any Probe
                private(set) var marks = 0
                @Process private mutating func run() async throws {
                    while true {
                        let ok = await probe.ready()
                        \(after)
                    }
                }
            }
            """
        return Gate.check(source: source, file: "Poll.swift").diagnostics.filter { $0.severity == .error }
            .map { "\($0.line): \($0.message.prefix(20))" }
    }

    /// The refusals of a checkout whose process catches the processor's typed error and hands it to `failed`.
    static func caughtRefusals(_ failed: String) -> [String] {
        let source = """
            @TLAModel struct Till {
                protocol Processor: Sendable { func charge() async throws(Failure) -> Bool }
                enum Failure: Error, Hashable, Sendable, CaseIterable { case busy, down }
                @Service @Fair var processor: any Processor
                private(set) var marks = 0
                @Process private mutating func run() async throws {
                    let ok: Bool
                    do {
                        ok = try await processor.charge()
                    } catch {
                        try await failed(error)
                        return
                    }
                    try await done(ok)
                }
                @Step private mutating func done(_ ok: Bool) { marks += ok ? 1 : 0 }
                @Step private mutating func failed(_ error: Failure) throws { \(failed) }
            }
            """
        return Gate.check(source: source, file: "Till.swift").diagnostics.filter { $0.severity == .error }
            .map { "\($0.line): \($0.message.prefix(20))" }
    }

    @Test("An error a service threw is its answer too: a turn that reads it cannot say no")
    func aRefusalAfterACaughtServiceErrorIsRefused() {
        #expect(Self.caughtRefusals("try #when(error == .busy); marks += 1") == ["17: This turn reads a se"])
        #expect(Self.caughtRefusals("if error == .busy { marks += 1 }").isEmpty)
    }

    @Test("A turn that reads a service's answer cannot say no: the app would keep the answer and say no forever")
    func aRefusalAfterAServiceAnswerIsRefused() {
        #expect(Self.serviceRefusals("try #when(ok); marks += 1") == ["8: This turn reads a se"])
        #expect(Self.serviceRefusals("if ok { marks += 1 }").isEmpty)
    }

    @Test(arguments: [
        "a += 1; try #when(a < 3)",
        "if a > 0 { a = 0 }; try #when(a < 3)",
        "a = 1; if a > 0 { try #when(a < 3) }",
        "outputs.said(value: 1); try #when(a < 3)",
        "queue.append(1); try #when(a < 3)"
    ])
    func aGuardAfterAWriteIsRefused(body: String) {
        #expect(Self.refusals(body) == ["7: `try #when` comes be"])
    }

    @Test(arguments: [
        // The pick happens before the assignment it feeds, so it is the first write.
        "a = try #oneOf(waiting)",
        "queue.append(try #oneOf(waiting))",
        "outputs.said(value: try #oneOf(waiting))",
        // A choice that always has a value cannot say no, so it may come after a write.
        "a = 1; let b = try #oneOf([1, 2]); a = b",
        "a = 1; let b = try #oneOf(1...2); a = b",
        "a = 1; let b = try #oneOf(Set.all(subsetsOf: waiting)); a = b.count",
        "a = 1; if try #oneOf([true, false]) { a = 2 }",
        // Picks into `let`s first, then the writes.
        "let b = try #oneOf(waiting); let c = try #oneOf(waiting); a = b; queue.append(c)",
        // A guard that reads a pick, before any write.
        "let b = try #oneOf(waiting); try #when(b > 1); a = b"
    ])
    func aRefusalBeforeTheFirstWriteIsAccepted(body: String) {
        #expect(Self.refusals(body).isEmpty)
    }

    @Test(arguments: [
        "a = try #oneOf(waiting); queue.append(try #oneOf(waiting))",
        "a = 1; let b = try #oneOf(waiting); a = b",
        "a = 1; let b = try #oneOf(1..<a); a = b",
        "a = 1; if try #oneOf(Set(waiting.map { $0 > 1 })) { a = 2 }",
        "outputs.said(value: 1); let b = try #oneOf(waiting); a = b"
    ])
    func aChoiceThatCanBeEmptyAfterAWriteIsRefused(body: String) {
        #expect(Self.refusals(body) == ["7: This `#oneOf` can ha"])
    }

    /// A `#oneOf` on a path that may not run is not picked ahead of its statement: it stays outside the subset.
    @Test(arguments: [
        "a = a > 0 ? try #oneOf(waiting) : 0",
        "a = if a > 0 { try #oneOf(waiting) } else { 0 }",
        "queue.append(a > 0 && (try #oneOf([true, false])) ? 1 : 0)"
    ])
    func aChoiceOnAConditionalPathIsNotLifted(body: String) {
        #expect(!Self.refusals(body).isEmpty)
    }

    @Test func aGuardRepeatedFromTheTopOfTheStepIsAccepted() {
        #expect(Self.refusals("try #when(a < 3); queue.append(1); try #when(a < 3)").isEmpty)
        // The same test of a field the step has written since is a new test.
        #expect(Self.refusals("try #when(a < 3); a += 1; try #when(a < 3)") == ["7: `try #when` comes be"])
    }

    @Test func aProcessTurnKeepsTheRule() {
        let source = """
            @TLAModel struct P {
                private(set) var x = 0
                private(set) var open = false
                @Process private static func run() async throws { try await tick() }
                @Step private mutating func tick() throws {
                    x += 1
                    try #when(open)
                }
            }
            """
        let refusals = Gate.check(source: source, file: "P.swift").diagnostics.map { "\($0.line): \($0.message.prefix(20))" }
        #expect(refusals == ["7: `try #when` comes be"])
    }
}
