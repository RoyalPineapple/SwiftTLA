import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ConditionalPhaseDomain {
    enum Phase: String, CaseIterable {
        case idle = "I"
        case active = "A"
    }

    let restricted: Bool
    var processes: Set<Int> = Set(1...2)
    var phases: [Int: Phase]

    init(restricted: Bool) {
        self.restricted = restricted
        phases = anyOf(Dictionary.all(from: 1...2, to: restricted ? Set([Phase.idle]) : Set([Phase.idle, Phase.active])))
    }

    @Action("Stay") mutating func stay() throws { try require(true) }
}
