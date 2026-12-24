import SwiftTLA
import SwiftTLAMacros

/// Controls the order of requests that produce candidate counterexamples for a temporal claim.
///
/// ## Why this matters
///
/// An infinite counterexample in a finite graph can have a finite prefix followed by a cycle that repeats indefinitely.
/// TLA+ tools call this shape a lasso. The prefix starts at an initial state and leads to the first node of the cycle.
/// Some claims also require the prefix or cycle to visit a particular set of states.
///
/// `FairCycleSearch` finds a shortest fair cycle through a selected root. `ShortestTraceSearch` supplies shortest paths from the initial states.
/// This model coordinates the search for candidates. `WitnessSelection` chooses the best candidate after the driver assembles its prefix and cycle.
/// `LivenessChecker.swift` keeps the actual states, actions and paths and answers each request from the model.
///
/// ## Configuration and indexes
///
/// The driver supplies `componentSizes`, the count of eligible cycle roots for each component in the selected order.
/// `stateCount` counts the graph's states, which bounds the number of states on a prefix.
/// `initialCount` counts the initial states. `requiresPrefix` tells whether a required prefix state must appear, and `requiredPrefixCount` gives their count.
/// `component`, `root`, `initial` and `required` are zero-based indexes into the driver's ordered lists.
/// The static `shouldSearch` and `componentEligible` helpers exclude impossible requirements before the model asks for any paths.
///
/// ## Request order
///
/// `advanceRoot` visits every component and each root in that component. `answerCycle` records whether a fair cycle exists through that root.
/// If no cycle exists, the model requests the next root. If a cycle exists, the model requests the prefixes that can lead to it.
/// `skipRoot` passes over a root without a cycle request when no candidate through it can win. The driver gives the
/// fewest states any prefix to the root can have (zero when no prefix reaches it) and the best candidate's prefix
/// length (zero before the first candidate). Prefix length ranks first, so the model skips only when no prefix reaches
/// the root, or when a candidate exists and the root's shortest prefix is longer than the best one. A root whose
/// shortest prefix ties the best candidate's still gets its cycle request.
///
/// - Without a required prefix state, each initial state receives one direct prefix request in `directPrefix`.
/// - With a required prefix state, the model requests a path from the initial state to that required state in `prefixToRequired`.
/// - If that path exists, `continuation` requests a path from the required state to the root of the current cycle.
/// - A candidate exists only when the cycle and all necessary prefix parts exist. `producedCandidate` tells the driver when it can assemble the paths.
/// - `advancePrefix` moves through required states and initial states before it returns to the next root.
///
/// The driver keeps the current cycle and the first part of the current required prefix while it obtains a continuation.
/// The failed requests produce no candidate. This avoids retaining all of the potential paths at once.
///
/// ## What the model checks
///
/// The root and prefix counters account for every answered request in order. A candidate can appear only after the model receives sufficient path answers.
/// The bounds on the candidate count and query positions relate each candidate to one of the configured combinations.
/// The eligibility claims check the helper decisions about required states. On completion every eligible root has received its cycle request
/// or was skipped, and a skip happened only where the given prefix lengths rule the root out.
/// `terminates` requires the finite orchestration to finish under `@Fair`. The individual search engines establish the validity and order of each path they supply.
@Fair
@TLAModel
package struct LassoCandidateControl {
    package enum Phase: String, CaseIterable, Sendable {
        case advanceRoot, cycle, directPrefix, prefixToRequired, continuation, advancePrefix, done
    }

    package let componentSizes: [Int]
    package let stateCount: Int
    package let initialCount: Int
    package let requiresPrefix: Bool
    package let requiredPrefixCount: Int

    private(set) package var phase: Phase = .advanceRoot
    private(set) package var component: Int = 0
    private(set) package var root: Int = 0
    private(set) package var initial: Int = 0
    private(set) package var required: Int = 0
    private(set) package var cyclesAnswered: Int = 0
    private(set) package var skippedRoots: Int = 0
    private(set) package var prefixesAnswered: Int = 0
    private(set) package var producedCandidate: Bool = false
    private(set) package var candidateCount: Int = 0

    /// The last search results are kept until the candidate decision has been checked.
    private(set) package var cycleFound: Bool = false
    private(set) package var prefixFound: Bool = false
    private(set) package var continuationFound: Bool = false
    private(set) package var continuationAnswered: Bool = false
    private(set) package var successfulAnswers: Int = 0

    @Assumption var validCounts: Bool {
        stateCount >= 0 && initialCount >= 0 && requiredPrefixCount >= 0 && componentSizes.allSatisfy { size in size >= 0 }
    }

    package static func shouldSearch(hasComponents: Bool, prefixRequired: Bool, prefixExists: Bool,
                                     cycleRequired: Bool, cycleExists: Bool) -> Bool {
        hasComponents && (!prefixRequired || prefixExists) && (!cycleRequired || cycleExists)
    }

    package static func componentEligible(cycleRequired: Bool, requiredMember: Bool) -> Bool {
        !cycleRequired || requiredMember
    }

    @Action mutating func advanceRoot() throws {
        try #when(phase == .advanceRoot)
        if component == componentSizes.count {
            phase = .done
        } else if root == componentSizes[component] {
            component += 1
            root = 0
        } else {
            phase = .cycle
        }
    }

    @Action mutating func answerCycle(found: Bool) throws {
        try #when(phase == .cycle)
        cyclesAnswered += 1
        cycleFound = found
        prefixFound = false
        continuationFound = false
        continuationAnswered = false
        prefixesAnswered = 0
        producedCandidate = false
        if found && initialCount > 0 && (!requiresPrefix || requiredPrefixCount > 0) {
            initial = 0
            required = 0
            phase = requiresPrefix ? .prefixToRequired : .directPrefix
        } else {
            root += 1
            phase = .advanceRoot
        }
    }

    /// The driver passes over the current root: no candidate through it can be preferred to the candidates it can still get.
    var prefixLengths: ClosedRange<Int> { 0...stateCount }

    @Action mutating func skipRoot(@In(\Self.prefixLengths) shortest: Int, @In(\Self.prefixLengths) best: Int) throws {
        try #when(phase == .cycle)
        try #when(shortest == 0 || (candidateCount > 0 && best > 0 && shortest > best))
        skippedRoots += 1
        root += 1
        phase = .advanceRoot
    }

    @Action mutating func answerPrefix(found: Bool) throws {
        try #when(phase == .directPrefix || phase == .prefixToRequired)
        prefixesAnswered += 1
        prefixFound = found
        continuationFound = false
        continuationAnswered = false
        if found && !requiresPrefix { successfulAnswers += 1 }
        producedCandidate = found && phase == .directPrefix
        if producedCandidate { candidateCount += 1 }
        if found && phase == .prefixToRequired {
            phase = .continuation
        } else {
            phase = .advancePrefix
        }
    }

    @Action mutating func answerContinuation(found: Bool) throws {
        try #when(phase == .continuation)
        continuationFound = found
        continuationAnswered = true
        if found { successfulAnswers += 1 }
        producedCandidate = found
        if found { candidateCount += 1 }
        phase = .advancePrefix
    }

    @Action mutating func advancePrefix() throws {
        try #when(phase == .advancePrefix)
        producedCandidate = false
        if requiresPrefix && required + 1 < requiredPrefixCount {
            required += 1
            phase = .prefixToRequired
        } else if initial + 1 < initialCount {
            initial += 1
            required = 0
            phase = requiresPrefix ? .prefixToRequired : .directPrefix
        } else {
            root += 1
            phase = .advanceRoot
        }
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws { try #when(phase == .done) }

    func earlierRoots(_ count: Int) -> Int {
        count == 0 ? 0 : componentSizes[count - 1] + earlierRoots(count - 1)
    }

    var readingPrefixes: Bool {
        phase == .prefixToRequired || phase == .directPrefix || phase == .continuation || phase == .advancePrefix
    }

    @Invariant var rootRequestsAreInOrder: Bool {
        component >= 0 && component <= componentSizes.count && root >= 0
            && (component == componentSizes.count ? root == 0 : root <= componentSizes[component])
            && cyclesAnswered + skippedRoots == earlierRoots(component) + root + (readingPrefixes ? 1 : 0)
    }

    @Invariant var prefixRequestsAreInOrder: Bool {
        let multiplicity = requiresPrefix ? requiredPrefixCount : 1
        return !readingPrefixes || (initial >= 0 && initial < initialCount && required >= 0 && required < multiplicity
            && prefixesAnswered == initial * multiplicity + required
                + (phase == .continuation || phase == .advancePrefix ? 1 : 0)
            && (phase != .continuation || requiresPrefix) && (phase != .directPrefix || !requiresPrefix)
            && (phase != .prefixToRequired || requiresPrefix))
    }

    /// A candidate requires an actual successful cycle and prefix answer, plus a successful continuation when the
    /// prefix has a required intermediate state. A failed prefix needs no continuation. A successful cycle cannot be
    /// left until all its requested prefix combinations have been answered.
    @Invariant var candidatesMatchSearchAnswers: Bool {
        (!readingPrefixes || cycleFound)
            && (phase != .continuation || (requiresPrefix && prefixFound && !continuationAnswered))
            && (phase != .advancePrefix || ((producedCandidate == (prefixFound && (!requiresPrefix || continuationFound)))
                && (!requiresPrefix || !prefixFound || continuationAnswered)))
            && (phase != .advanceRoot || !cycleFound
                || prefixesAnswered == initialCount * (requiresPrefix ? requiredPrefixCount : 1))
            && candidateCount == successfulAnswers
    }

    @Invariant var everyCandidateHasAPrefix: Bool {
        (!producedCandidate || phase == .advancePrefix) && candidateCount >= 0
            && candidateCount <= cyclesAnswered * initialCount * (requiresPrefix ? requiredPrefixCount : 1)
    }

    @Invariant var eligibilityHonorsRequirements: Bool {
        [false, true].allSatisfy { needed in
            [false, true].allSatisfy { present in
                Self.componentEligible(cycleRequired: needed, requiredMember: present) == (!needed || present)
                    && [false, true].allSatisfy { components in
                        [false, true].allSatisfy { prefixRequired in
                            [false, true].allSatisfy { prefixExists in
                                Self.shouldSearch(hasComponents: components, prefixRequired: prefixRequired, prefixExists: prefixExists,
                                    cycleRequired: needed, cycleExists: present)
                                    == (components && (!prefixRequired || prefixExists) && (!needed || present))
                            }
                        }
                    }
            }
        }
    }

    @Invariant var finishedAnsweredEveryRoot: Bool {
        phase != .done || cyclesAnswered + skippedRoots == earlierRoots(componentSizes.count)
    }
    @Temporal var terminates: TemporalProperty { .eventually(phase == .done) }
}
