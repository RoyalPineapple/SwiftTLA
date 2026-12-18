import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SetChoiceMachine {
    @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([1]), Set<Int>([1, 2])])) package let members: Set<Int>
    private(set) var selected: Int = 0

    @Action("pick") mutating func pick() throws {
        let member = try oneOf(members)
        selected = member
    }
}

enum SetChoiceScenarios {
    typealias Run = SetChoiceMachine.Machine.ValidationScenario

    static func all() throws -> [Run] {
        try [
            .run("empty", label: "Empty", configuration: .init(members: []), checking: [], deadlock: .violated),
            .run("singleton", label: "Singleton", configuration: .init(members: [1]), checking: []),
            .run("multiple", label: "Multiple", configuration: .init(members: [1, 2]), checking: []),
        ]
    }
}
