import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

// The bypasses from the second soundness review of PR 600 (project files soundness/review-600b, cases B and H2). Each
// holder claim reads an owned member's `lastOutputs` in a spelling the macro does not refuse, and a holder keeps none
// of its members' outputs, so without the gate the check used to report each false claim as held. This target runs no
// gate plugin: every check below must stop with no report.

@TLAModel
struct BypassLamp {
    @Outputs enum Output: Hashable, Sendable { case lit }
    private(set) var on = false
    @Action mutating func turnOn() throws {
        try #when(!on)
        on = true
        outputs.lit()
    }
}

/// B1 to B3: `self.lamp`, backticks, a key path and parentheses. Truth: each is violated, since `press` lights the lamp.
@TLAModel
struct BypassSpellings {
    @Owned private(set) var lamp = BypassLamp()
    private(set) var pressed = false
    @Action mutating func press() throws {
        try #when(!pressed)
        pressed = true
        try lamp.turnOn()
    }
    @Outputs(of: \Self.lamp) private mutating func lampSaid(_ output: BypassLamp.Output) {}
    @Invariant var viaSelf: Bool { self.lamp.lastOutputs != [.lit] }
    @Invariant var viaBacktick: Bool { lamp.`lastOutputs` != [.lit] }
    @Invariant var viaKeyPath: Bool { lamp[keyPath: \BypassLamp.lastOutputs] != [.lit] }
    @Invariant var viaParen: Bool { (lamp).lastOutputs != [.lit] }
}

/// B4: a holder of a holder reads its member's member.
@TLAModel
struct BypassOuter {
    @Owned private(set) var inner = BypassInner()
    private(set) var go = false
    @Action mutating func start() throws {
        try #when(!go)
        go = true
        try inner.press()
    }
    @Outputs(of: \Self.inner) private mutating func innerSaid(_ output: BypassInner.Output) {}
    @Invariant var nested: Bool { inner.lamp.lastOutputs != [.lit] }
}

@TLAModel
struct BypassInner {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Owned private(set) var lamp = BypassLamp()
    private(set) var pressed = false
    @Action mutating func press() throws {
        try #when(!pressed)
        pressed = true
        try lamp.turnOn()
    }
    @Outputs(of: \Self.lamp) private mutating func lampSaid(_ output: BypassLamp.Output) { outputs.heard() }
}

/// B5: copies, each read through a closure parameter.
@TLAModel
struct BypassHub {
    @Owned private(set) var lamps: [MemberID<BypassLamp>: BypassLamp] = [:]
    @Action mutating func pair(_ id: MemberID<BypassLamp>) throws {
        try #when(lamps.isEmpty)
        lamps[id] = BypassLamp()
    }
    @Action mutating func light(_ id: MemberID<BypassLamp>) throws {
        try #when(lamps[id] != nil)
        try lamps[id]?.turnOn()
    }
    @Outputs(of: \Self.lamps) private mutating func lampSaid(_ output: BypassLamp.Output, from id: MemberID<BypassLamp>) {}
    @Invariant var noCopyLit: Bool { lamps.values.allSatisfy { $0.lastOutputs != [.lit] } }
}

/// B6: a helper declared in an extension of the member.
extension BypassLamp {
    var saidLit: Bool { lastOutputs == [.lit] }
}

@TLAModel
struct BypassHelper {
    @Owned private(set) var lamp = BypassLamp()
    private(set) var pressed = false
    @Action mutating func press() throws {
        try #when(!pressed)
        pressed = true
        try lamp.turnOn()
    }
    @Outputs(of: \Self.lamp) private mutating func lampSaid(_ output: BypassLamp.Output) {}
    @Invariant var viaHelper: Bool { !lamp.saidLit }
}

/// H2: an invariant and a reachability claim over the member's outputs. Truth: violated and reached.
@TLAModel
struct BypassReachable {
    @Owned private(set) var lamp = BypassLamp()
    private(set) var pressed = false
    @Action mutating func press() throws {
        try #when(!pressed)
        pressed = true
        try lamp.turnOn()
    }
    @Outputs(of: \Self.lamp) private mutating func lampSaid(_ output: BypassLamp.Output) {}
    @Invariant var neverLitAfterPress: Bool { !pressed || self.lamp.lastOutputs.isEmpty }
    @Reachable var litSeen: Bool { self.lamp.lastOutputs == [.lit] }
}

@Suite struct LastOutputsBypassTests {
    @Test func everyBypassEndsInAFailedCheck() async {
        await Self.expectRefused("BypassSpellings") { _ = try await #check(BypassSpellings.self) }
        await Self.expectRefused("BypassOuter") { _ = try await #check(BypassOuter.self) }
        await Self.expectRefused("BypassHub") { _ = try await #check(BypassHub.self, copies: [\.lamps: 1]) }
        await Self.expectRefused("BypassHelper") { _ = try await #check(BypassHelper.self) }
        await Self.expectRefused("BypassReachable") { _ = try await #check(BypassReachable.self) }
    }

    private static func expectRefused(_ name: String, _ check: () async throws -> Void) async {
        await withKnownIssue {
            await #expect(throws: CheckReportUnavailable.self) { try await check() }
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("#check needs the SwiftTLAGate record of the target that declares \(name),") }
        }
    }
}
