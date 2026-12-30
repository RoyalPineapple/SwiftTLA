import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct OperationEffectsTests {
    /// The output tag is static in ring(). The holder still needs room for its entire
    /// receiving operation. Changing the other arm must affect the outer owner as well.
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
        let name = record.demandName(module: "Projection", operation: "both", link: nil)
        #expect(source.contains("nonisolated var \(name): Swift.Int { \(4 * rings) }"))
        return effects
    }

    @Test func eachEventReservesTheReceiverOnceEvenThroughAnOwnedCall() throws {
        for rate in [1, 3] {
            let facts = try panel(rings: rate)
            #expect(facts.operations["one"]?.outputs == 2 * rate)
            #expect(facts.operations["both"]?.outputs == 4 * rate)
            #expect(facts.operations["choose"]?.outputs == 2 * rate)
            #expect(facts.operations["none"]?.outputs == 0)
            #expect(facts.operations["split"]?.outputs == 2 * (rate + 1))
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
    func aSilentDeliveryStillWaitsForRoomForTheWholeHandler(_ sends: Int) throws {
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
        for (port, cost) in [("first", sends), ("second", 1)] {
            for operation in ["ring", "warn"] {
                let field = record.demandName(module: "Projection", operation: operation, link: port)
                #expect(swift.contains("nonisolated var \(field): Swift.Int { \(cost) }"))
            }
            let rule = "Len(\(port)_inbox) <= \(3 - cost)"
            #expect(tla.components(separatedBy: rule).count == 3)
        }
        for name in ["ring", "warn"] {
            #expect(effects.operations[name]?.links == ["first": sends, "second": 1])
            let action = try #require(door.actions.first { $0.name.swift == name })
            #expect(action.body.prefix { if case .when = $0 { true } else { false } }.count == 2)
        }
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
