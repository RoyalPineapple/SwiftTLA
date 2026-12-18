import SwiftTLA
import SwiftTLAMacros

@TLAModel(refinementTarget: true)
struct ControlFieldModel {
    enum Location: String, CaseIterable, Sendable {
        case outside = "l0"
        case waiting = "l1"
    }

    private(set) var held: Bool = false
    @Control @TLAName("pc") private(set) var location: [Int: Location] = [1: Location.outside, 2: Location.outside]

    @TLAName("Enter") @Action mutating func enter(@In(1...2) process: Int) throws {
        try require(location[process]! == .outside)
        location[process] = .waiting
    }

    @TLAName("Acquire") @Action mutating func acquire(@In(1...2) process: Int) throws {
        try require(!held && location[process]! == .waiting)
        held = true
    }
}

@TLAModel
struct ConfiguredControlFieldModel {
    let initiallyEnabled: Bool
    private(set) var count: Int = 0
    @Control private(set) var enabled: Bool

    init(initiallyEnabled: Bool) {
        self.initiallyEnabled = initiallyEnabled
        enabled = initiallyEnabled
    }

    @TLAName("Advance") @Action mutating func advance() throws {
        try require(enabled)
        enabled = false
        count += 1
    }
}
