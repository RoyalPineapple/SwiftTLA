import SwiftTLA
import SwiftTLAMacros

/// Each member acts only while it owns the stage. The state constraint stops the search past stage 1 and the action
/// constraint rejects a step that lowers the stage, so exchanging the two members preserves every outcome.
@TLAModel
struct SymmetricBoundary {
    enum Member: String, CaseIterable, FiniteTLAValueDomain {
        case a, b
        static var defaultValue: Self { .a }
        static let finiteValues: [Self] = [.a, .b]
    }

    private(set) var owner: Member = anyOf(Member.allCases)
    private(set) var stage: Int = 0

    @Action("advance") mutating func advance(member: Member) throws {
        try require(owner == member && stage == 0)
        stage = 1
    }

    @Action("outside") mutating func outside(member: Member) throws {
        try require(owner == member && stage == 0)
        stage = 2
    }

    @Action("reverse") mutating func reverse(member: Member) throws {
        try require(owner == member && stage == 1)
        stage = 0
    }

    @Constraint var withinStage: Bool { stage <= 1 }
    @ActionConstraint(on: \Self.stage)
    func nonDecreasing(_ before: Int, _ after: Int) -> Bool { before <= after }
    @Fairness var progress: FairnessRule<Action> { .weak(.next, on: stage) }
    @Reachable("Reached") var reached: Bool { stage == 1 }
    @Invariant("Nonnegative") var nonnegative: Bool { stage >= 0 }
    @StateView("stageOnly") var stageOnly: Int { stage }

    @Refinement("ProgressMapping", behavior: .initialAndNext)
    var progressMapping: (configuration: FairRefinementTarget.Configuration, state: FairRefinementTarget.State) {
        get throws {
            (configuration: try .init(N: 1), state: .init(value: stage))
        }
    }
}
