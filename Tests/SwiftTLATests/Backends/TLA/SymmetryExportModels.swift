import SwiftTLA
import SwiftTLAMacros

/// Either member may start, and `choose` moves to either member; `members` permutes them.
@TLAName("SymmetryScenario") @TLAModel
struct SymmetryScenarioModel {
    enum SymmetryExportMember: CaseIterable { case a, b }

    private(set) var value: SymmetryExportMember = #anyOf(SymmetryExportMember.allCases)

    @Action mutating func choose(member: SymmetryExportMember) {
        value = member
    }

    @TLAName("members") @Symmetry var members: Set<SymmetryExportMember> { Set(SymmetryExportMember.allCases) }
}

/// A temporal property and an invariant beside a model-value symmetry; only a safety-only scenario may select it.
@TLAName("TemporalSymmetry") @TLAModel
struct TemporalSymmetryModel {
    enum SymmetryExportMember: CaseIterable { case a, b }

    private(set) var state: Int = 1

    @TLAName("members") @Symmetry var members: Set<SymmetryExportMember> { Set(SymmetryExportMember.allCases) }
    @TLAName("progress") @Temporal var progress: TemporalProperty { .eventually(state == 1) }
    @TLAName("stable") @Invariant var stable: Bool { state >= 0 }
}
