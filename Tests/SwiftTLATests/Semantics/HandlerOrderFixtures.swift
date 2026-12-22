import SwiftTLA
import SwiftTLAMacros

// One press sends three notes to a linked recorder. The bell's handler calls the owned chime, whose handler sends 1,
// then sends 3 itself; the press sends 2 after the bell. The recorder answers in inbox order: 1, 3, 2.

@TLAModel(outputs: OrderBellOut.self)
struct OrderBell {
    private(set) var rings = 0

    @Action mutating func press() throws {
        try #when(rings < 1)
        rings += 1
        outputs.ring()
    }
}

@Outputs enum OrderBellOut: Hashable, Sendable { case ring }

@TLAModel(outputs: OrderRecorderOut.self)
struct OrderRecorder {
    private(set) var notes = 0

    @Action mutating func note(@In(1...3) value: Int) {
        notes += 1
        outputs.noted(value: value)
    }
}

@Outputs enum OrderRecorderOut: Hashable, Sendable { case noted(value: Int) }

@TLAModel(outputs: OrderChimeOut.self)
struct OrderChime {
    private(set) var heard = 0

    @Action mutating func hear() {
        heard += 1
        outputs.chimed()
    }
}

@Outputs enum OrderChimeOut: Hashable, Sendable { case chimed }

/// `heard` keeps the notes in the order the recorder answered them.
@TLAModel
struct OrderChainPanel {
    @Owned private(set) var bell = OrderBell()
    @Owned private(set) var chime = OrderChime()
    @Linked(capacity: 3) var recorder = OrderRecorder()
    private(set) var heard = 0

    @Action mutating func press() throws {
        try bell.press()
        try $recorder.send(.note(value: 2))
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: OrderBellOut) throws {
        switch output {
        case .ring:
            chime.hear()
            try $recorder.send(.note(value: 3))
        }
    }

    @Outputs(of: \Self.chime)
    private mutating func chimeSaid(_ output: OrderChimeOut) throws {
        switch output {
        case .chimed: try $recorder.send(.note(value: 1))
        }
    }

    @Outputs(of: \Self.$recorder)
    private mutating func recorderSaid(_ output: OrderRecorderOut) {
        switch output {
        case .noted(let value): heard = heard * 10 + value
        }
    }

    @Invariant var inOrder: Bool { heard == 0 || heard == 1 || heard == 13 || heard == 132 }
    @Reachable var answeredAll: Bool { heard == 132 }
}
