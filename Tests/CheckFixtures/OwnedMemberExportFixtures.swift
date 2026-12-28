import SwiftTLA
import SwiftTLAMacros

// Models with owned members, checked here and read by the gate for the TLA+ export
// (Tests/GateTests/OwnedMemberExportTests.swift reads this file). Each count is worked out by hand.

/// A bell that rings up to twice.
@TLAModel
struct ExportBell {
    @Outputs enum Output: Hashable, Sendable { case ring }

    private(set) var rings = 0

    @Action mutating func press() throws {
        try #when(rings < 2)
        rings += 1
        outputs.ring()
    }
}

/// A chime that counts what it hears and says the count.
@TLAModel
struct ExportChime {
    @Outputs enum Output: Hashable, Sendable { case chimed(count: Int) }

    private(set) var heard = 0

    @Action mutating func hear() throws {
        heard += 1
        outputs.chimed(count: heard)
    }
}

/// Both members owned: a press rings the bell, and the chime hears the ring in the same step.
/// States: rings = heard = 0, 1, 2. Three.
@TLAModel
struct ExportDoorbell {
    @Outputs enum Output: Hashable, Sendable { case chimed(count: Int) }

    @Owned private(set) var bell = ExportBell()
    @Owned private(set) var chime = ExportChime()

    @Action mutating func press() throws {
        try bell.press()
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: ExportBell.Output) throws {
        switch output {
        case .ring: try chime.hear()
        }
    }

    @Outputs(of: \Self.chime)
    private mutating func chimeSaid(_ output: ExportChime.Output) {
        switch output {
        case .chimed(let count): outputs.chimed(count: count)
        }
    }

    @Invariant var heardEveryRing: Bool { chime.heard == bell.rings }
}

/// A tally that says `ticked` before it counts.
@TLAModel
struct ExportTally {
    @Outputs enum Output: Hashable, Sendable { case ticked }

    private(set) var count = 0

    @Action mutating func tick() throws {
        try #when(count < 2)
        outputs.ticked()
        count += 1
    }

    @Invariant var atMostTwo: Bool { count <= 2 }
}

/// The holder takes the tally's output when the tick has returned, so it sees the new count,
/// although the tally said `ticked` before it counted. States: count = seen = 0, 1, 2. Three.
@TLAModel
struct TallyWatcher {
    @Owned private(set) var tally = ExportTally()
    private(set) var seen = 0

    @Action mutating func tick() throws {
        try tally.tick()
    }

    @Outputs(of: \Self.tally)
    private mutating func tallySaid(_ output: ExportTally.Output) {
        switch output {
        case .ticked: seen = tally.count
        }
    }

    @Invariant var seesTheNewCount: Bool { seen == tally.count }
}

/// An asker whose question is answered by asking it to answer: a request and its answer, which end.
@TLAModel
struct ExportAsker {
    @Outputs enum Output: Hashable, Sendable { case question, answer }

    private(set) var asked = 0
    private(set) var answered = 0

    @Action mutating func ask() throws {
        try #when(asked < 2)
        asked += 1
        outputs.question()
    }

    @Action mutating func answer() {
        answered += 1
        outputs.answer()
    }
}

/// The holder answers each question by calling the asker again, and counts the answers. The same method takes both
/// outputs, but only `.question` calls back, so the step ends: not a loop. States: asked = answered = heard = 0, 1, 2.
/// Three.
@TLAModel
struct AnsweringHolder {
    @Owned private(set) var asker = ExportAsker()
    private(set) var heard = 0

    @Action mutating func ask() throws {
        try asker.ask()
    }

    @Outputs(of: \Self.asker)
    private mutating func askerSaid(_ output: ExportAsker.Output) {
        switch output {
        case .question: asker.answer()
        case .answer: heard += 1
        }
    }

    @Invariant var everyQuestionAnswered: Bool { asker.asked == asker.answered && heard == asker.answered }
}

/// A light, held in copies by `ExportHub`.
@TLAModel
struct ExportLight {
    @Outputs enum Output: Hashable, Sendable { case switched(on: Bool) }

    private(set) var on = false

    @Action mutating func toggle() {
        on = !on
        outputs.switched(on: on)
    }
}

/// Copies of a light keyed by id, for the TLA+ export. Each id is unpaired, off or on, so n ids make 3^n states.
@TLAModel
struct ExportHub {
    @Owned private(set) var lights: [MemberID<ExportLight>: ExportLight] = [:]
    private(set) var lit = 0

    @Action mutating func pair(_ id: MemberID<ExportLight>) throws {
        try #when(lights[id] == nil)
        lights[id] = ExportLight()
    }

    @Action mutating func toggle(_ id: MemberID<ExportLight>) throws {
        try #when(lights[id] != nil)
        lights[id]?.toggle()
    }

    @Action mutating func unpair(_ id: MemberID<ExportLight>) throws {
        try #when(lights[id] != nil && lights[id]!.on == false)
        lights[id] = nil
    }

    @Outputs(of: \Self.lights)
    private mutating func lightSaid(_ output: ExportLight.Output, from id: MemberID<ExportLight>) {
        switch output {
        case .switched(let on): lit += on ? 1 : -1
        }
    }

    @Invariant var litCounted: Bool { lit == lights.keys.filter { lights[$0]!.on }.count }
}
