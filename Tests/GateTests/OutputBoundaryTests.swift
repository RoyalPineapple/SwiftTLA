import SwiftTLAGateCore
import Testing

/// A holder can observe settled fields and handle outputs. It cannot
/// recover a consumed child output by changing how the claim spells it.
struct OutputBoundaryTests {
    private static let lamp = #"""
        @TLAModel struct Lamp {
            @Outputs enum Output: Hashable, Sendable { case lit }
            private(set) var on = false
            @Action mutating func turnOn() throws {
                try #when(!on)
                on = true
                outputs.lit()
            }
        }
        """#

    private static let panel = #"""
        @Owned private(set) var lamp = Lamp()
        @Action mutating func press() throws { try lamp.turnOn() }
        @Outputs(of: \Self.lamp) private mutating func heard(_ event: Lamp.Output) {}
        """#

    private func check(_ members: String, allowed: String, rejected: String, reason: String = "lastOutputs",
                       declarations: String = "") {
        func read(_ claim: String) -> Gate.Result {
            Gate.check(sources: [("Lamp.swift", Self.lamp), ("Holder.swift", """
                \(declarations)
                @TLAModel struct Holder {
                    \(members)
                    \(claim)
                }
                """)])
        }
        let good = read(allowed)
        #expect(good.diagnostics.isEmpty && good.memberRecords.contains { $0.name == "Holder" }, "\(good.diagnostics)")
        let bad = read(rejected)
        #expect(bad.diagnostics.contains { $0.span.file == "Holder.swift" && $0.message.contains(reason) }, "\(bad.diagnostics)")
        #expect(!bad.memberRecords.contains { $0.name == "Holder" })
    }

    @Test(arguments: [
        "self.lamp.lastOutputs", "lamp.`lastOutputs`", "(lamp).lastOutputs", #"lamp[keyPath: \Lamp.lastOutputs]"#
    ])
    func spellings(_ expression: String) {
        check(Self.panel, allowed: "@Invariant var on: Bool { lamp.on }",
              rejected: "@Invariant var on: Bool { \(expression) != [.lit] }",
              reason: expression.contains("keyPath") ? "subscript" : "lastOutputs")
    }

    @Test func nested() {
        check("""
            @Owned private(set) var inner = Panel()
            @Action mutating func start() throws { try inner.press() }
            """, allowed: "@Invariant var lit: Bool { inner.lamp.on }",
              rejected: "@Invariant var lit: Bool { inner.lamp.lastOutputs != [.lit] }",
              declarations: "@TLAModel struct Panel { \(Self.panel) }")
    }

    @Test func copies() {
        check(#"""
            @Owned private(set) var lamps: [MemberID<Lamp>: Lamp] = [:]
            @Action mutating func pair(_ id: MemberID<Lamp>) throws {
                try #when(lamps.isEmpty)
                lamps[id] = Lamp()
            }
            @Action mutating func light(_ id: MemberID<Lamp>) throws {
                try #when(lamps[id] != nil)
                try lamps[id]?.turnOn()
            }
            @Outputs(of: \Self.lamps) private mutating func heard(_ event: Lamp.Output, from id: MemberID<Lamp>) {}
            """#, allowed: "@Invariant var lit: Bool { lamps.values.allSatisfy { $0.on } }",
              rejected: "@Invariant var lit: Bool { lamps.values.allSatisfy { $0.lastOutputs != [.lit] } }")
    }

    @Test func helper() {
        check(Self.panel, allowed: "@Invariant var lit: Bool { lamp.on }",
              rejected: "@Invariant var lit: Bool { !lamp.saidLit }", reason: "saidLit",
              declarations: "extension Lamp { var saidLit: Bool { lastOutputs == [.lit] } }")
    }

    @Test func arrivalAndGoal() {
        check(Self.panel, allowed: "@Invariant var dark: Bool { !lamp.on }",
              rejected: "@Invariant var dark: Bool { self.lamp.lastOutputs.isEmpty }")
        check(Self.panel, allowed: "@Reachable var lit: Bool { lamp.on }",
              rejected: "@Reachable var lit: Bool { self.lamp.lastOutputs == [.lit] }")
    }
}
