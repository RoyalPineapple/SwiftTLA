import SwiftTLA
import SwiftTLAMacros

@TLAModel(refinementTarget: true)
struct ControlFieldModel {
    enum Location: String, CaseIterable, Sendable {
        case outside = "l0"
        case waiting = "l1"
    }

    var held: Bool = false
    @Control @TLAName("pc") var location: [Int: Location] = [1: Location.outside, 2: Location.outside]

    @Action("Enter") mutating func enter(@In(1...2) process: Int) throws {
        try require(location[process]! == .outside)
        location[process] = .waiting
    }

    @Action("Acquire") mutating func acquire(@In(1...2) process: Int) throws {
        try require(!held && location[process]! == .waiting)
        held = true
    }
}

@TLAModel
struct ConfiguredControlFieldModel {
    let initiallyEnabled: Bool
    var count: Int = 0
    @Control var enabled: Bool

    init(initiallyEnabled: Bool) {
        self.initiallyEnabled = initiallyEnabled
        enabled = initiallyEnabled
    }

    @Action("Advance") mutating func advance() throws {
        try require(enabled)
        enabled = false
        count += 1
    }
}
