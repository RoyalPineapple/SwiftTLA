import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct OperationEffectsTests {
    /// The output tag is static in ring(): it says `quiet`, whose handler arm sends nothing, so a call to it reserves
    /// nothing. `warn` says `loud`, whose arm says `ready` `rings` times, and that reaches the outer owner. A call is
    /// charged for the outputs it really says, case by case, never for the handler's dearest case.
    private func panel(rings: Int) throws -> OperationEffects {
        let signal = String(repeating: "outputs.ready()\n", count: rings)
        let input = #"""
            @TLAModel struct Bell {
                @Outputs enum Output: Hashable, Sendable { case quiet, loud }
                @Action mutating func ring() { outputs.quiet() }
                @Action mutating func warn() { outputs.loud() }
            }
            @TLAModel struct Door {
                @Owned private(set) var bell = Bell()
                @Outputs enum Output: Hashable, Sendable { case ready }
                @Action mutating func once() { bell.ring() }
                @Action mutating func twice() { bell.ring(); bell.ring() }
                @Action mutating func either(@In([false, true]) ok: Bool) {
                    if ok { bell.ring() } else { bell.warn() }
                }
                @Action mutating func silent() {}
                @Action mutating func alternate(@In([false, true]) ok: Bool) {
                    if ok {
                        if ok { bell.ring() } else { bell.ring() }
                        outputs.ready()
                    } else { bell.warn() }
                }
                @Outputs(of: \Self.bell)
                private mutating func receive(_ notice: Bell.Output) {
                    switch notice {
                    case .quiet: break
                    case .loud: \#(signal)
                    }
                }
            }
            @TLAModel struct Panel {
                @Owned private(set) var door = Door()
                @Outputs enum Output: Hashable, Sendable { case ready }
                @Action mutating func one() { door.once() }
                @Action mutating func both() { door.twice() }
                @Action mutating func choose(@In([false, true]) ok: Bool) { door.either(ok: ok) }
                @Action mutating func none() { door.silent() }
                @Action mutating func split(@In([false, true]) ok: Bool) { door.alternate(ok: ok) }
                @Outputs(of: \Self.door)
                private mutating func heard(_ event: Door.Output) { outputs.ready(); outputs.ready() }
            }
            """#
        let result = Gate.check(source: input, file: "Panel.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let record = try #require(result.memberRecords.first { $0.name == "Panel" })
        let effects = try #require(result.effects[record.key])
        let source = result.demandDeclarations(module: "Projection")
        let name = record.demandName(module: "Projection", operation: "choose", link: nil)
        #expect(source.contains("nonisolated var \(name): Swift.Int { \(2 * rings) }"))
        return effects
    }

    @Test func eachEventReservesTheReceiverOnceEvenThroughAnOwnedCall() throws {
        for rate in [1, 3] {
            let facts = try panel(rings: rate)
            // `ring` says only `quiet`, so `one` and `both` reserve nothing.
            #expect(facts.operations["one"]?.outputs ?? 0 == 0)
            #expect(facts.operations["both"]?.outputs ?? 0 == 0)
            #expect(facts.operations["choose"]?.outputs == 2 * rate)
            #expect(facts.operations["none"]?.outputs ?? 0 == 0)
            // `ok`: a quiet ring and one `ready` (2); otherwise `warn` (2 × rate). The arms are alternatives.
            #expect(facts.operations["split"]?.outputs == max(2, 2 * rate))
        }
    }

    @Test func theCompilerUnknownIsAbsorbedByASilentActionAndSaturatesOtherwise() {
        let unknown = Int(Int32.max)
        #expect(Stmt.reserving(0, rate: unknown, copies: 0) == 0)
        #expect(Stmt.reserving(0, rate: 0, copies: unknown) == 0)
        #expect(Stmt.reserving(1, rate: unknown) == unknown)
        #expect(Stmt.reserving(1, rate: 2, copies: unknown) == unknown)
    }

    @Test(arguments: [1, 2])
    func aDeliveryWaitsForRoomForWhatItsCaseSends(_ sends: Int) throws {
        let first = String(repeating: "try $first.send(.accept)\n", count: sends)
        let input = #"""
            @TLAModel struct Sink {
                private(set) var received = 0
                @Action mutating func accept() { received += 1 }
            }
            @TLAModel struct Bell {
                @Outputs enum Output: Hashable, Sendable { case quiet, loud }
                @Action mutating func ring() { outputs.quiet() }
                @Action mutating func warn() { outputs.loud() }
            }
            @TLAModel struct Door {
                @Owned private(set) var bell = Bell()
                @Linked(capacity: 3) var first = Sink()
                @Linked(capacity: 3) var second = Sink()
                @Action mutating func ring() { bell.ring() }
                @Action mutating func warn() { bell.warn() }
                @Outputs(of: \Self.bell)
                private mutating func hear(_ notice: Bell.Output) throws {
                    switch notice {
                    case .quiet: break
                    case .loud:
                        \#(first)
                        try $second.send(.accept)
                    }
                }
            }
            """#
        let result = Gate.check(source: input, file: "Door.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let record = try #require(result.memberRecords.first { $0.name == "Door" })
        let effects = try #require(result.effects[record.key])
        let door = try #require(result.models.first { $0.name.swift == "Door" })
        let tla = try door.exported().tla
        let swift = result.demandDeclarations(module: "Projection")
        // `warn` says `loud`, whose arm sends; `ring` says `quiet`, whose arm sends nothing and needs no room.
        for (port, cost) in [("first", sends), ("second", 1)] {
            let field = record.demandName(module: "Projection", operation: "warn", link: port)
            #expect(swift.contains("nonisolated var \(field): Swift.Int { \(cost) }"), "\(swift)")
            let rule = "Len(\(port)_inbox) <= \(3 - cost)"
            #expect(tla.components(separatedBy: rule).count == 2, "\(tla)")
        }
        #expect(effects.operations["warn"]?.links == ["first": sends, "second": 1])
        #expect((effects.operations["ring"]?.links ?? [:]).values.allSatisfy { $0 == 0 })
        for (name, waits) in [("ring", 0), ("warn", 2)] {
            let action = try #require(door.actions.first { $0.name.swift == name })
            #expect(action.body.prefix { if case .when = $0 { true } else { false } }.count == waits)
        }
    }

    /// The middle says `b`, `c`, `b` for each inner output, and the holder sends only for `b`: a call costs two, not three.
    @Test(arguments: [1, 2])
    func anOutputSaidAgainTwoLevelsDownIsChargedForItsCase(_ also: Int) throws {
        let third = also == 2 ? "outputs.b()" : "outputs.c()"
        let input = #"""
            @TLAModel struct Sink {
                private(set) var received = 0
                @Action mutating func accept() { received += 1 }
            }
            @TLAModel struct Inner {
                @Outputs enum Output: Hashable, Sendable { case x }
                private(set) var runs = 0
                @Action mutating func run() { outputs.x(); runs += 1 }
            }
            @TLAModel struct Middle {
                @Outputs enum Output: Hashable, Sendable { case b, c }
                @Owned private(set) var inner = Inner()
                @Action mutating func run() { inner.run() }
                @Outputs(of: \Self.inner)
                private mutating func heard(_ output: Inner.Output) {
                    switch output {
                    case .x: outputs.b(); outputs.c(); \#(third)
                    }
                }
            }
            @TLAModel struct Holder {
                @Linked(capacity: 3) var svc = Sink()
                @Owned private(set) var m = Middle()
                @Action mutating func go() { m.run() }
                @Outputs(of: \Self.m)
                private mutating func heard(_ output: Middle.Output) throws {
                    switch output {
                    case .b: try $svc.send(.accept)
                    case .c: break
                    }
                }
            }
            """#
        let result = Gate.check(source: input, file: "Holder.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let record = try #require(result.memberRecords.first { $0.name == "Holder" })
        let effects = try #require(result.effects[record.key])
        #expect(effects.operations["go"]?.links == ["svc": also])
        let holder = try #require(result.models.first { $0.name.swift == "Holder" })
        let tla = try holder.exported().tla
        #expect(tla.contains("Len(svc_inbox) <= \(3 - also)"), "\(tla)")
    }

    /// The middle says one of three outputs for each inner output. Both the outputs it passes up and the holder's
    /// sends take the larger branch, never the sum of the branches.
    @Test func outputsSaidAgainOnDifferentBranchesCountOnce() throws {
        let input = #"""
            @TLAModel struct Sink {
                private(set) var received = 0
                @Action mutating func accept() { received += 1 }
            }
            @TLAModel struct Inner {
                @Outputs enum Output: Hashable, Sendable { case x(flag: Bool) }
                private(set) var runs = 0
                @Action mutating func run(@In([false, true]) flag: Bool) { outputs.x(flag: flag); runs += 1 }
            }
            @TLAModel struct Middle {
                @Outputs enum Output: Hashable, Sendable { case a, b, c }
                @Owned private(set) var inner = Inner()
                private(set) var other = false
                @Action mutating func run(@In([false, true]) flag: Bool) { inner.run(flag: flag) }
                @Outputs(of: \Self.inner)
                private mutating func heard(_ output: Inner.Output) {
                    switch output {
                    case .x(let flag):
                        if flag { outputs.a() } else if other { outputs.b() } else { outputs.c() }
                    }
                }
            }
            @TLAModel struct Holder {
                @Linked(capacity: 3) var svc = Sink()
                @Owned private(set) var m = Middle()
                @Action mutating func go(@In([false, true]) flag: Bool) { m.run(flag: flag) }
                @Outputs(of: \Self.m)
                private mutating func heard(_ output: Middle.Output) throws {
                    switch output {
                    case .a, .b, .c: try $svc.send(.accept)
                    }
                }
            }
            """#
        let result = Gate.check(source: input, file: "Holder.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let middle = try #require(result.memberRecords.first { $0.name == "Middle" })
        #expect(result.effects[middle.key]?.operations["run"]?.outputs == 1)
        let holder = try #require(result.memberRecords.first { $0.name == "Holder" })
        #expect(result.effects[holder.key]?.operations["go"]?.links == ["svc": 1])
    }

    /// Each branch of the middle's handler is priced at the holder's own handler for each output it says, and the
    /// dearest branch counts: `d` (two sends) against `c, c, c` (none) needs 2, and the nested branches of the second
    /// model need 3. Charging every output at the dearest case asked for 6 and 4.
    @Test(arguments: [
        ("if n == 0 { outputs.d() } else { outputs.c(); outputs.c(); outputs.c() }", 2),
        ("if n < 3 { if n == 0 { outputs.b(); outputs.b() } else if n == 1 { outputs.c() } else { outputs.d() } } "
            + "else { outputs.b(); outputs.d() }", 3),
    ])
    func eachBranchIsPricedAtItsOwnHandlers(_ handler: String, _ most: Int) throws {
        let input = #"""
            @TLAModel struct Sink {
                private(set) var received = 0
                @Action mutating func accept() { received += 1 }
            }
            @TLAModel struct Inner {
                @Outputs enum Output: Hashable, Sendable { case x }
                private(set) var runs = 0
                @Action mutating func run() { outputs.x(); runs += 1 }
            }
            @TLAModel struct Middle {
                @Outputs enum Output: Hashable, Sendable { case b, c, d }
                @Owned private(set) var inner = Inner()
                private(set) var n = 0
                @Action mutating func run(@In(0...3) k: Int) { n = k; inner.run() }
                @Outputs(of: \Self.inner)
                private mutating func heard(_ output: Inner.Output) {
                    switch output {
                    case .x: \#(handler)
                    }
                }
            }
            @TLAModel struct Holder {
                @Linked(capacity: 4) var svc = Sink()
                @Owned private(set) var m = Middle()
                @Action mutating func go(@In(0...3) k: Int) { m.run(k: k) }
                @Outputs(of: \Self.m)
                private mutating func heard(_ output: Middle.Output) throws {
                    switch output {
                    case .b: try $svc.send(.accept)
                    case .c: break
                    case .d: try $svc.send(.accept); try $svc.send(.accept)
                    }
                }
            }
            """#
        let result = Gate.check(source: input, file: "Holder.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let holder = try #require(result.memberRecords.first { $0.name == "Holder" })
        #expect(result.effects[holder.key]?.operations["go"]?.links == ["svc": most])
    }

    @Test func aBoundReceiverMergesRequirementsBeforeTakingAnAlternative() throws {
        let input = #"""
            @TLAModel struct Sink {
                private(set) var received = 0
                @Action mutating func accept() { received += 1 }
            }
            @TLAModel struct Bell {
                @Outputs enum Output: Hashable, Sendable { case quiet, loud }
                @Action mutating func ring() { outputs.quiet() }
            }
            @TLAModel struct Switchboard {
                @Linked var left: Sink
                @Linked var right: Sink
                @Owned private(set) var bell = Bell()
                @Action mutating func ring() { bell.ring() }
                @Outputs(of: \Self.bell)
                private mutating func hear(_ notice: Bell.Output) throws {
                    switch notice {
                    case .quiet: try $left.send(.accept)
                    case .loud: try $right.send(.accept)
                    }
                    try $left.send(.accept)
                }
            }
            @TLAModel struct Hall {
                @Linked(capacity: 3) var sink = Sink()
                @Owned private(set) var board = Switchboard(left: \Self.$sink, right: \Self.$sink)
                @Action mutating func ring() { board.ring() }
            }
            """#
        let result = Gate.check(source: input, file: "Hall.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let record = try #require(result.memberRecords.first { $0.name == "Hall" })
        let effects = try #require(result.effects[record.key])
        #expect(effects.operations["ring"]?.links == ["sink": 2])
        let hall = try #require(result.models.first { $0.name.swift == "Hall" })
        let tla = try hall.exported().tla
        #expect(tla.contains("Len(sink_inbox) <= 1"))
    }
}
