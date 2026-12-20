import SwiftTLA
import SwiftTLAMacros

// Models with owned members, checked here and read by the gate for the TLA+ export
// (Tests/GateTests/OwnedMemberExportTests.swift reads this file). Each count is worked out by hand.

/// A bell that rings up to twice.
@TLAModel(effects: ExportBellOut.self)
struct ExportBell {
    private(set) var rings = 0

    @Action mutating func press() throws {
        try #when(rings < 2)
        rings += 1
        effects.ring()
    }
}

@Effects enum ExportBellOut: Hashable, Sendable { case ring }

/// A chime that counts what it hears and says the count.
@TLAModel(effects: ExportChimeOut.self)
struct ExportChime {
    private(set) var heard = 0

    @Action mutating func hear() throws {
        heard += 1
        effects.chimed(count: heard)
    }
}

@Effects enum ExportChimeOut: Hashable, Sendable { case chimed(count: Int) }

@Effects enum ExportDoorbellOut: Hashable, Sendable { case chimed(count: Int) }

/// Both members owned: a press rings the bell, and the chime hears the ring in the same step.
/// States: rings = heard = 0, 1, 2. Three.
@TLAModel(effects: ExportDoorbellOut.self)
struct ExportDoorbell {
    @Owned private(set) var bell = ExportBell()
    @Owned private(set) var chime = ExportChime()

    @Action mutating func press() throws {
        try bell.press()
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: ExportBellOut) throws {
        switch output {
        case .ring: try chime.hear()
        }
    }

    @Outputs(of: \Self.chime)
    private mutating func chimeSaid(_ output: ExportChimeOut) {
        switch output {
        case .chimed(let count): effects.chimed(count: count)
        }
    }

    @Invariant var heardEveryRing: Bool { chime.heard == bell.rings }
}

/// A tally that says `ticked` before it counts.
@TLAModel(effects: ExportTallyOut.self)
struct ExportTally {
    private(set) var count = 0

    @Action mutating func tick() throws {
        try #when(count < 2)
        effects.ticked()
        count += 1
    }

    @Invariant var atMostTwo: Bool { count <= 2 }
}

@Effects enum ExportTallyOut: Hashable, Sendable { case ticked }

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
    private mutating func tallySaid(_ output: ExportTallyOut) {
        switch output {
        case .ticked: seen = tally.count
        }
    }

    @Invariant var seesTheNewCount: Bool { seen == tally.count }
}
