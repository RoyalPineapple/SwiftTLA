import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ConstrainedParameterizedChoice {
    private(set) var value: Int = 0

    @Action("choose") mutating func choose(@In(Set([1, 2])) branch: Int) throws {
        let selected = try oneOf(1...3)
        value = selected
    }

    @Constraint var admissibleValue: Bool { value <= 2 }
}
