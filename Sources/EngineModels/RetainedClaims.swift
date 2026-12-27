import SwiftTLA
import SwiftTLAMacros

/// A mapping supplied after exploration asks questions over the same numbered rows.
/// The review owns admission and verdicts. The caller supplies only the author's
/// abstract observations and the temporal judge's answers.
@Fair
@TLAModel
struct RetainedClaims {
    @Outputs enum Output: Hashable, Sendable {
        case transition(source: Int, slot: Int)
        case condition(number: Int)
        case behavior
        case finished
    }

    let initialAllowed: [Bool]
    let offsets: [Int]
    let targets: [Int]
    let redirects: Set<Int>
    let projections: [Int]
    let fairnessCount: Int
    let scope: ProjectionScope
    let fairnessUnavailable: Bool
    @Owned private(set) var review: ProjectionReview
    private(set) var published = false

    init(initialAllowed: [Bool], offsets: [Int], targets: [Int], redirects: Set<Int>, projections: [Int],
         fairnessCount: Int, scope: ProjectionScope, fairnessUnavailable: Bool) {
        self.initialAllowed = initialAllowed
        self.offsets = offsets
        self.targets = targets
        self.redirects = redirects
        self.projections = projections
        self.fairnessCount = fairnessCount
        self.scope = scope
        self.fairnessUnavailable = fairnessUnavailable
        review = ProjectionReview(initialAllowed: initialAllowed, offsets: offsets, targets: targets,
            redirects: redirects, projections: projections, fairnessCount: fairnessCount, scope: scope,
            fairnessUnavailable: fairnessUnavailable)
    }

    @Process private static func run() async throws {
        while true { try await advance() }
    }

    @Step private mutating func advance() throws {
        try #when(!published)
        if review.phase == .initials {
            try review.scanInitial()
        } else if review.phase == .edges {
            try review.scanEdge()
        } else {
            if review.phase == .probing {
                outputs.transition(source: review.source, slot: review.edge + 1)
            } else if review.phase == .fairness {
                outputs.condition(number: review.condition)
            } else if review.phase == .fairBehavior {
                outputs.behavior()
            } else {
                outputs.finished()
            }
            published = true
        }
    }

    @Action mutating func answerTransition(allowed: Bool) throws {
        try #when(published)
        try review.answerTransition(allowed: allowed)
        published = false
    }

    @Action mutating func answerCondition(holds: Bool) throws {
        try #when(published)
        try review.answerFairness(holds: holds)
        published = false
    }

    @Action mutating func answerBehavior(exists: Bool) throws {
        try #when(published)
        try review.answerFairBehavior(exists: exists)
        published = false
    }

    @Invariant var publishedOnlyAtAQuestionOrVerdict: Bool {
        !published || (review.phase != .initials && review.phase != .edges)
    }

    @Temporal var answers: TemporalProperty { .eventually(published && review.phase == .done) }
}
