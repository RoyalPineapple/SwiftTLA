import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// Removing or replacing a copy retires its outstanding calls and starts the next copy fresh. The gate refuses the
/// owned copy writes for which it cannot show that.
struct CopyReplacementRefusalTests {
    /// The action's body starts on line 10 of the source.
    private static func diagnostics(_ action: String, process: Bool = true) -> [Diagnostic] {
        let work = process
            ? "    @Process private static func run() async throws { try await start() }\n    @Step private mutating func start()"
            : "\n    @Action mutating func start()"
        let source = """
            @TLAModel struct Worker {
                private(set) var jobs = 0
            \(work) { jobs += 1 }
            }
            @TLAModel struct Owner {
                @Owned private(set) var workers: [MemberID<Worker>: Worker] = [:]
                private(set) var open = true
            \(action)
            }
            """
        return Gate.check(source: source, file: "Owner.swift", copies: ["workers": 1]).diagnostics
    }

    private static func hire(_ body: String) -> String {
        "    @Action mutating func hire(_ id: MemberID<Worker>) throws {\n        \(body)\n    }"
    }

    private static func free(_ key: String = "id") -> String {
        "Make a copy with a process only under a free id: a live copy would keep its process. Require it on this path "
            + "first, with nothing assigning `workers` or the key in between: `try #when(workers[\(key)] == nil)`."
    }
    private static let helper = "Make a copy with a process in the action, after requiring its id free: "
        + "`try #when(workers[id] == nil)`. A helper does not show what its callers did before."
    private static let sameStep = "Removing a copy from `workers` and making one in the same step could hand the removed copy's "
        + "process to the new one. Make the new copy in a later step."

    @Test("A new copy needs its id to be free on the same path", arguments: [
        "try #when(workers[id] == nil)\n        workers[id] = Worker()",
        "try #when(open && workers[id] == nil)\n        workers[id] = Worker()",
        "try #when((workers[id] == nil) && open)\n        workers[id] = Worker()",
        "if workers[id] == nil {\n            workers[id] = Worker()\n        }",
        "try #when(self.workers[id] == nil)\n        workers[id] = Worker()",
        "if (workers[id] == nil) && open {\n            workers[id] = Worker()\n        }"
    ])
    func freeIdAccepted(_ body: String) {
        let found = Self.diagnostics(Self.hire(body))
        #expect(found.isEmpty, "\(found)")
    }

    @Test("A copy written under an id that may be live is refused where it is written", arguments: [
        ("workers[id] = Worker()", 10),
        ("if open {\n            workers[id] = Worker()\n        }", 11),
        ("try #when(workers[id] != nil)\n        workers[id] = Worker()", 11),
        ("if workers[id] == nil {\n            open = false\n        }\n        workers[id] = Worker()", 13)
    ])
    func liveIdRefused(_ body: String, line: Int) {
        let found = Self.diagnostics(Self.hire(body))
        #expect(found.map(\.message) == [Self.free()], "\(found)")
        #expect(found.first?.line == line)
    }

    /// A key cannot change between the check and the write: a local is a `let`, a parameter is fixed, and a model
    /// field cannot hold a `MemberID`. The shapes that would change it are refused.
    @Test("A key that would change between the check and the write is refused", arguments: [
        "var slot = id\n        if workers[slot] == nil {\n            slot = other\n            workers[slot] = Worker()\n        }",
        "var slot = id\n        try #when(workers[slot] == nil)\n        slot = other\n        workers[slot] = Worker()"
    ])
    func keyReassignedRefused(_ body: String) {
        let found = Self.diagnostics(
            "    @Action mutating func hire(_ id: MemberID<Worker>, _ other: MemberID<Worker>) throws {\n        \(body)\n    }")
        #expect(!found.isEmpty)
    }

    @Test("A copy made in a helper is refused, whatever its callers did before")
    func helperRefused() {
        let found = Self.diagnostics("""
                private mutating func spawn(_ id: MemberID<Worker>) {
                    if workers[id] == nil {
                        workers[id] = Worker()
                    }
                }
                @Action mutating func restart(_ id: MemberID<Worker>) {
                    workers[id] = nil
                    spawn(id)
                }
            """)
        #expect(found.map(\.message) == [Self.helper], "\(found)")
    }

    /// An owned copy made with its required link: taking it out retires its outstanding calls, as for a linked copy.
    /// `OwnedCallerHall` holds the export's graph to TLC's; the Swift checker is held to it once the one runtime runs
    /// owned copies.
    @Test("An owned copy with a linked service is read, and taking it out retires its calls")
    func ownedCopyWithLinkedCallsRetires() throws {
        let source = """
            @TLAModel struct Desk {
                private(set) var issued = 0
                @Action mutating func issue() -> Int { issued = 1; return 1 }
            }
            @Fair @TLAModel struct Caller {
                @Linked var desk: Desk
                private(set) var got = 0
                @Process private mutating func ask() async throws { got = try await desk.issue() }
            }
            @TLAModel struct Hall {
                @Linked var desk = Desk()
                @Owned private(set) var callers: [MemberID<Caller>: Caller] = [:]
                @Action mutating func open(_ id: MemberID<Caller>) throws {
                    try #when(callers[id] == nil)
                    callers[id] = Caller(desk: \\Self.$desk)
                }
                @Action mutating func close(_ id: MemberID<Caller>) throws {
                    try #when(callers[id] != nil)
                    callers[id] = nil
                }
            }
            """
        let result = Gate.check(source: source, file: "Hall.swift", copies: ["callers": 1])
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let hall = try #require(result.models.first { $0.name.swift == "Hall" })
        // Closing marks the caller's queued call and answer retired, so the answer goes to nobody.
        let tla = try hall.exported().tla
        let start = try #require(tla.range(of: "close(id) =="))
        let end = try #require(tla.range(of: "close_defined ==", range: start.upperBound..<tla.endIndex))
        let close = tla[start.upperBound..<end.lowerBound]
        #expect(close.contains("retired |-> TRUE"), "\(tla)")
    }

    /// A copy's routes come from the constructor calls the reader sees, so a copy built elsewhere could name another
    /// service than the one checked.
    @Test("A copy with links put into its dictionary other than by a constructor call is refused", arguments: [
        ("let made = Caller(desk: \\Self.$back)\n        callers[id] = made", 21),
        ("callers[id] = (Caller(desk: \\Self.$back))", -1),
        ("callers[id] = callers[id] ?? Caller(desk: \\Self.$back)", 20),
        ("callers.updateValue(Caller(desk: \\Self.$back), forKey: id)", 20),
        ("callers = [id: Caller(desk: \\Self.$back)]", 20)
    ])
    func indirectCopyWithLinksRefused(_ body: String, line: Int) {
        let source = """
            @TLAModel struct Desk {
                private(set) var issued = 0
                @Action mutating func issue() { issued = 1 }
            }
            @TLAModel struct Caller {
                @Linked var desk: Desk
                private(set) var got = 0
                @Action mutating func ask() throws { try $desk.send(.issue) }
            }
            @TLAModel struct Hall {
                @Linked var desk = Desk()
                @Linked var back = Desk()
                @Owned private(set) var callers: [MemberID<Caller>: Caller] = [:]
                @Action mutating func open(_ id: MemberID<Caller>) throws {
                    try #when(callers[id] == nil)
                    callers[id] = Caller(desk: \\Self.$desk)
                }
                @Action mutating func reopen(_ id: MemberID<Caller>) throws {
                    try #when(callers[id] == nil)
                    \(body)
                }
            }
            """
        let found = Gate.check(source: source, file: "Hall.swift", copies: ["callers": 1]).diagnostics
        if line < 0 {
            // In parentheses the call is still read, and its other service is refused.
            #expect(found.map(\.message).contains("Every copy of `callers` uses the same service bindings."), "\(found)")
        } else {
            #expect(found.map(\.message).contains { $0.hasPrefix("Put a copy into `callers` only by calling `Caller(...)` in place") },
                "\(found)")
            #expect(found.contains { $0.line == line }, "\(found)")
        }
    }

    /// A copy whose linked member has a queue, made again under an id it was just taken from: the room check would read
    /// the old copy's queue as the new one's (review of PR 625, B2), so the gate refuses the step.
    @Test("A copy with queues is not made again in the step that took it out")
    func copyWithQueuesNotRemade() {
        let source = """
            @TLAModel struct Bell {
                @Outputs enum Output: Hashable, Sendable { case rang }
                private(set) var rang = false
                @Action mutating func ring() { rang = true; outputs.rang() }
            }
            @TLAModel struct Ringer {
                @Outputs enum Output: Hashable, Sendable { case done }
                @Linked var inner = Bell()
                @Action mutating func ring() throws { try $inner.send(.ring) }
                @Outputs(of: \\Self.$inner)
                private mutating func innerSaid(_ output: Bell.Output) {
                    switch output { case .rang: outputs.done() }
                }
            }
            @TLAModel struct Top {
                @Owned private(set) var ms: [MemberID<Ringer>: Ringer] = [:]
                @Action mutating func add(_ id: MemberID<Ringer>) throws {
                    try #when(ms[id] == nil)
                    ms[id] = Ringer()
                    try ms[id]?.ring()
                }
                @Action mutating func renew(_ id: MemberID<Ringer>) throws {
                    try #when(ms[id] != nil)
                    ms[id] = nil
                    ms[id] = Ringer()
                    try ms[id]?.ring()
                }
                @Outputs(of: \\Self.ms)
                private mutating func memberSaid(_ output: Ringer.Output, from id: MemberID<Ringer>) {
                    switch output { case .done: break }
                }
            }
            """
        let found = Gate.check(source: source, file: "Top.swift", copies: ["ms": 2]).diagnostics.filter { $0.severity == .error }
        #expect(found.map(\.message) == ["Removing a copy from `ms` and making one in the same step could hand the removed copy's "
            + "queued messages to the new one. Make the new copy in a later step."], "\(found)")
        #expect(found.map(\.line) == [25], "\(found)")
    }

    /// Copies that hold copies with a queue (review of PR 625, B3): one refusal, at the holder's copies role, and no
    /// defect from the room check walking into the inner dictionary.
    @Test("Copies whose copies have queues are refused once, at the role")
    func nestedCopiesRefusedAtRole() {
        let source = """
            @TLAModel struct Bell {
                @Outputs enum Output: Hashable, Sendable { case rang }
                private(set) var rang = false
                @Action mutating func ring() { rang = true; outputs.rang() }
            }
            @TLAModel struct Leaf {
                @Outputs enum Output: Hashable, Sendable { case done }
                @Linked var inner = Bell()
                @Action mutating func ring() throws { try $inner.send(.ring) }
                @Outputs(of: \\Self.$inner)
                private mutating func innerSaid(_ output: Bell.Output) {
                    switch output { case .rang: outputs.done() }
                }
            }
            @TLAModel struct Mid {
                @Outputs enum Output: Hashable, Sendable { case done }
                @Owned private(set) var ns: [MemberID<Leaf>: Leaf] = [:]
                @Action mutating func add(_ id: MemberID<Leaf>) throws {
                    try #when(ns[id] == nil)
                    ns[id] = Leaf()
                    try ns[id]?.ring()
                }
                @Outputs(of: \\Self.ns)
                private mutating func leafSaid(_ output: Leaf.Output, from id: MemberID<Leaf>) {
                    switch output { case .done: outputs.done() }
                }
            }
            @TLAModel struct Top {
                @Owned private(set) var ms: [MemberID<Mid>: Mid] = [:]
                @Action mutating func make(_ id: MemberID<Mid>) throws {
                    try #when(ms[id] == nil)
                    ms[id] = Mid()
                }
                @Action mutating func add(_ id: MemberID<Mid>, _ leaf: MemberID<Leaf>) throws {
                    try #when(ms[id] != nil)
                    try ms[id]?.add(leaf)
                }
                @Outputs(of: \\Self.ms)
                private mutating func midSaid(_ output: Mid.Output, from id: MemberID<Mid>) {
                    switch output { case .done: break }
                }
            }
            """
        let found = Gate.check(source: source, file: "Top.swift", copies: ["ms": 2, "ns": 2]).diagnostics
            .filter { $0.severity == .error }
        #expect(found.map(\.message) == ["Copies whose own members are copies are not exported to TLA+ yet."], "\(found)")
        #expect(found.map(\.line) == [29], "\(found)")
    }

    @Test("A copy with no process or linked calls has nothing to carry over")
    func plainCopyAccepted() {
        let found = Self.diagnostics(Self.hire("workers[id] = Worker()"), process: false)
        #expect(found.isEmpty, "\(found)")
    }

    @Test("Removing a copy and making it again on one path is refused")
    func sameStepReplacementRefused() {
        let found = Self.diagnostics(Self.hire("try #when(workers[id] != nil)\n        workers[id] = nil\n        workers[id] = Worker()"))
        #expect(found.map(\.message) == [Self.sameStep], "\(found)")
        #expect(found.first?.line == 12)
    }

    @Test("Every way of removing a copy first is refused, even when the new copy's id is then checked free", arguments: [
        "workers[other] = nil",
        "clear(other)",
        "self.clear(other)",
        "if open {\n            clearLater(other)\n        }"
    ])
    func earlierRemovalRefused(_ removal: String) {
        let found = Self.diagnostics("""
                private mutating func clear(_ id: MemberID<Worker>) { workers[id] = nil }
                private mutating func clearLater(_ id: MemberID<Worker>) { clear(id) }
                @Action mutating func swap(_ id: MemberID<Worker>, _ other: MemberID<Worker>) {
                    \(removal)
                    if workers[id] == nil {
                        workers[id] = Worker()
                    }
                }
            """)
        #expect(found.contains { $0.message == Self.sameStep }, "\(found)")
    }

    @Test("A helper that removes no copy may run before a new copy is made")
    func otherHelperAccepted() {
        let found = Self.diagnostics("""
                private mutating func close() { open = false }
                @Action mutating func hire(_ id: MemberID<Worker>) {
                    close()
                    if workers[id] == nil {
                        workers[id] = Worker()
                    }
                }
            """)
        #expect(found.isEmpty, "\(found)")
    }
}

/// The paths that take a copy out through code outside the action's own body.
struct CopyRemovalElsewhereTests {
    private static let worker = """
        @TLAModel struct Worker {
            @Outputs enum WorkerOut: Hashable, Sendable { case done }
            private(set) var jobs = 0
            @Action mutating func stop() { outputs.done() }
            @Process private static func run() async throws { try await start() }
            @Step private mutating func start() { jobs += 1 }
        }
        """
    private static let sameStep = "Removing a copy from `workers` and making one in the same step could hand the removed copy's "
        + "process to the new one. Make the new copy in a later step."

    /// The owner's source starts on line 8.
    private static func diagnostics(_ owner: String) -> [Diagnostic] {
        Gate.check(source: worker + "\n" + owner, file: "Owner.swift", copies: ["workers": 1]).diagnostics
    }

    /// The gate reads a model's helpers from its own body only, so a helper in an extension is not callable.
    @Test("A call to a helper declared in an extension is refused")
    func extensionHelperRefused() {
        let found = Self.diagnostics("""
            @TLAModel struct Owner {
                @Owned private(set) var workers: [MemberID<Worker>: Worker] = [:]
                @Action mutating func swap(_ id: MemberID<Worker>, _ other: MemberID<Worker>) {
                    clear(other)
                    if workers[id] == nil {
                        workers[id] = Worker()
                    }
                }
            }
            extension Owner {
                private mutating func clear(_ id: MemberID<Worker>) { workers[id] = nil }
            }
            """)
        #expect(found.map(\.message) == ["This kind of statement is not in the subset."], "\(found)")
        #expect(found.first?.line == 11)
    }

    private static func owner(_ body: String, handler: String) -> String {
        """
        @TLAModel struct Owner {
            @Owned private(set) var workers: [MemberID<Worker>: Worker] = [:]
            private(set) var heard = 0
            @Action mutating func cycle(_ id: MemberID<Worker>, _ other: MemberID<Worker>) throws {
                \(body)
            }
            @Outputs(of: \\Self.workers)
            private mutating func said(_ output: Worker.WorkerOut, from id: MemberID<Worker>) {
                switch output {
                case .done:
                    \(handler)
                }
            }
            private mutating func clear(_ id: MemberID<Worker>) { workers[id] = nil }
        }
        """
    }

    /// A copy's output reaches the owner's handler in the step of the call that said it.
    @Test("A call on a copy whose handler removes copies counts as a removal", arguments: [
        ("workers[id]?.stop()\n        if workers[id] == nil {\n            workers[id] = Worker()\n        }", "workers[id] = nil"),
        ("try #when(workers[id] == nil)\n        workers[other]?.stop()\n        workers[id] = Worker()", "workers[id] = nil"),
        ("workers[other]?.stop()\n        if workers[id] == nil {\n            workers[id] = Worker()\n        }", "clear(id)")
    ])
    func handlerRemovalRefused(_ body: String, handler: String) {
        let found = Self.diagnostics(Self.owner(body, handler: handler))
        #expect(found.map(\.message) == [Self.sameStep], "\(found)")
    }

    @Test("A call on a copy whose handler removes none may come before a new copy")
    func quietHandlerAccepted() {
        let body = "try #when(workers[id] == nil)\n        workers[other]?.stop()\n        workers[id] = Worker()"
        let found = Self.diagnostics(Self.owner(body, handler: "heard = 1"))
        #expect(found.isEmpty, "\(found)")
    }
}
