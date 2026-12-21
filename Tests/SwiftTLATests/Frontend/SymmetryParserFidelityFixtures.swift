import SwiftTLA
import SwiftTLAMacros

/// A symmetry over a configured set: the export names it, and a scenario may select it.
@TLAName("GeneratedParameterSymmetry") @TLAModel
struct GeneratedParameterSymmetryModel {
    let members: Set<Int>

    private(set) var value: Int = 0

    @Action mutating func stay() throws { try #when(true) }

    @Symmetry var membersSymmetry: Set<Int> { members }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { value >= 0 }
}

extension GeneratedParameterSymmetryModel {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [
            .init("first", configuration: .init(members: [1, 2]), checking: [.TypeOK], symmetry: "membersSymmetry"),
            .init("second", configuration: .init(members: [3, 4]), checking: [.TypeOK], symmetry: "membersSymmetry")
        ]
    }
}
