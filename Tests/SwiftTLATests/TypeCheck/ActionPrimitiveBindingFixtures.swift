import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct UnqualifiedRequirementModel {
    var count: Int = 0

    @Action("increment")
    mutating func increment() throws {
        try require(count == 0)
        count += 1
    }
}

@TLAModel
struct QualifiedRequirementModel {
    var count: Int = 0

    private func require(_ condition: Bool) {}

    @Action("increment")
    mutating func increment() throws {
        try SwiftTLA.require(count == 0)
        count += 1
    }
}

@TLAModel
struct LabelledRequirementHelperModel {
    var count: Int = 0

    private mutating func require(enabled: Bool) {
        if !enabled { count = 7 }
    }

    @Action("increment")
    mutating func increment() {
        require(enabled: false)
        count += 1
    }
}
