import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct PublicActionProbeTests {
    @Test func aSelfLoopNeedsTwoPhasesButARejectedCallNeedsOnlyOne() throws {
        let model = try GateTests.model("""
            @TLAModel struct Switch {
                private(set) var on = false
                @Action mutating func send(_ ready: Bool) throws {
                    try #when(ready)
                    on = false
                }
            }
            """)
        let exported = try model.exportedForComparison()
        let field = try #require(model.fields.first)
        let state = [TLAName("on")!: Expr.bool(false, at: field.span)]
        for ready in [true, false] {
            let probe = try exported.actionProbe(in: model, index: 0, action: TLAName("send")!,
                arguments: [.bool(ready, at: field.span)], start: state, target: ready ? state : nil, overflow: nil)
            #expect(probe.module.tla.contains("send(\(ready ? "TRUE" : "FALSE"))"))
            #expect(probe.module.tla.contains("Sent' = TRUE"))
            #expect(probe.module.tla.contains("TLCGet(\"stats\").distinct = \(ready ? 2 : 1)"))
            // A ready send must step to the target: the outcome asks ENABLED of the send joined with that state.
            #expect(probe.module.tla.contains("ENABLED (send(TRUE) /\\ ") == ready)
            #expect(probe.module.configuration.contains("CHECK_DEADLOCK FALSE"))
            #expect(probe.module.configuration.contains("POSTCONDITION \(probe.postcondition)"))
        }
    }

    @Test func anOrderedFailureUsesTheActualConfigurationAndOperands() throws {
        let result = Gate.check(source: """
            @TLAModel struct Counter {
                let increment: Int
                private(set) var value = 9_223_372_036_854_775_806
                @Action mutating func add() {
                    value += 1
                    value += increment
                }
            }
            """, file: "Counter.swift", values: ["increment": "2"])
        let model = try #require(result.models.first)
        let exported = try model.exportedForComparison()
        let field = try #require(model.fields.first)
        let start = [TLAName("value")!: Expr.int(Int.max - 1, at: field.span)]
        let action = TLAName("add")!
        let probe = try exported.actionProbe(in: model, index: 0, action: action, arguments: [],
            start: start, target: nil, overflow: ("addition", [.max, 2]))
        let reversed = try exported.actionProbe(in: model, index: 0, action: action, arguments: [],
            start: start, target: nil, overflow: ("addition", [2, .max]))
        #expect(exported.tla.contains("add == IF add_safe"))
        #expect(exported.tla.contains("IF __SwiftIntCanAdd(value,"))
        #expect(exported.tla.contains("LET __write"))
        #expect(exported.tla.contains("== __SwiftIntAdd(value,"))
        #expect(exported.tla.contains("\"integerOverflow.addition\", <<__write"))
        #expect(probe.module.tla.contains("~ENABLED add"))
        #expect(probe.module.tla.contains("add_failure"))
        #expect(probe.module.tla.contains("int64-v1"))
        #expect(probe.module.tla != reversed.module.tla)
        #expect(probe.module.configuration.contains("CONSTANT increment <- __SwiftIntSetting"))
        #expect(!probe.module.configuration.contains("INVARIANT add_defined"))
    }

    @Test func overflowFromAnActionWithoutArithmeticFailsTheCheck() throws {
        let model = try GateTests.model("""
            @TLAModel struct Switch {
                private(set) var on = false
                @Action mutating func enable() { on = true }
            }
            """)
        let field = try #require(model.fields.first)
        let exported = try model.exportedForComparison()
        let check = try exported.actionProbe(in: model, index: 0, action: TLAName("enable")!, arguments: [],
            start: [TLAName("on")!: .bool(false, at: field.span)], target: nil, overflow: ("addition", [.max, 1]))
        #expect(check.module.tla.contains("THEN FALSE ELSE FALSE"))
    }
}
