import Foundation
import SwiftTLA
import SwiftTLATesting

/// The verdicts of one wall, split: the holder's piece, the member's piece, the premises that let a piece's *held*
/// stand, replay of the pieces' findings on the full system, and the full check where the pieces cannot decide
/// (DESIGN.md, "Soundness", "Claim kinds", "Replay and fallback"; ARGUMENT.md sections 3 to 5).
///
/// For each claim:
/// - `NoUnacceptedMessage`, stopping and stuck, and any claim that reads `isIdle` or `pendingDeliveries`: never by
///   pieces. The full check's verdict, or *undecided* with the reason when it cannot finish.
/// - Eventually claims (`@AlwaysEventually`, `@Eventually`, leads-to, `@Temporal`): the full check. The rounds rule
///   is not built (DESIGN.md, "Eventually claims: rounds per step").
/// - `@Reachable`: *reached* only when replay finds the piece's witness on the full system, ending where the full
///   system's own claim is true; *not reached* on a piece is never final (a piece has more behaviours): full check.
/// - Invariants, including `NoQueueOverfill`: *held (by pieces)* when every side that checks it holds it and each
///   such side's premises held (holder side: P0, P1, P3 and the stand-in's door promise; member side: P0, P1, P3 and
///   the derived promise, which is the holder side's `NoUnacceptedMessage`). P1 walks the member under the
///   harness's environment only, so it needs P3 on either side; both rest on P0 (the pieces are this system's). `NoQueueOverfill` must be checked on the holder's
///   side, which sends into the wall (catalog S6). A piece's finding is *violated* only when replay finds a run of
///   the full system that ends where the full system's own claim fails; otherwise the full check.
public struct SplitCheck<Holder: StateMachine, Harness: StateMachine, StandIn: StateMachine, Full: StateMachine> {
    /// The system or variant, as RESULTS.md names it.
    public var system: String
    public var holder: PieceCheck
    public var holderStart: [Holder]
    /// The member's piece (`MHarness`), nil when none could be written.
    public var member: PieceCheck?
    public var memberStart: [Harness]
    /// The stand-in model alone, for P1.
    public var standInStart: [StandIn]
    public var fullStart: [Full]
    /// The model behind the wall, whose stand-in split-gen named `<member>StandIn`.
    public var memberName: String
    /// The wall's role in the holder: `kitchen`.
    public var role: String
    /// The system's source folder: its models and `Split/`. The kit reads from it the claims that read `isIdle` or
    /// `pendingDeliveries`, checks P0 on the declarations, and reads the harness's output arms for P1 and P3.
    public var sourceDirectory: URL
    public var replayLimit: Int
    public var premiseLimit: Int

    public init(system: String, holder: PieceCheck, holderStart: [Holder], member: PieceCheck?, memberStart: [Harness],
                standInStart: [StandIn], fullStart: [Full], memberName: String, role: String, sourceDirectory: URL,
                replayLimit: Int = 1_000_000, premiseLimit: Int = 2_000_000) {
        self.system = system
        self.holder = holder
        self.holderStart = holderStart
        self.member = member
        self.memberStart = memberStart
        self.standInStart = standInStart
        self.fullStart = fullStart
        self.memberName = memberName
        self.role = role
        self.sourceDirectory = sourceDirectory
        self.replayLimit = replayLimit
        self.premiseLimit = premiseLimit
    }

    var renaming: [Projection.Renaming] { standInRenaming(member: memberName) }

    /// The fields the holder's piece shares with the full system, from their starting states.
    public func holderProjection() throws -> Projection {
        Projection.shared(piece: try holderStart[0].fields, full: try fullStart[0].fields, renaming: renaming)
    }

    /// The fields the member's piece shares with the full system.
    public func memberProjection() throws -> Projection {
        Projection.shared(piece: try memberStart[0].fields, full: try fullStart[0].fields, renaming: renaming)
    }

    /// P0, checked on the declarations in the source folder, with what P1 and P3 read from the harness's code.
    func wallSource() throws -> WallSource {
        try checkPiecesAreTheSystems(
            sourceDirectory: sourceDirectory, holder: Full._modelDeclarationName, holderPiece: Holder._modelDeclarationName,
            member: memberName, role: role, standIn: StandIn._modelDeclarationName,
            harness: member != nil && !memberStart.isEmpty ? Harness._modelDeclarationName : nil)
    }

    /// P1, checked over the harness's graph. Fails when there is no harness.
    func standInCoversMember(_ source: WallSource) throws -> PremiseResult {
        guard member != nil, !memberStart.isEmpty else {
            return PremiseResult(name: .standInCoversMember, held: false, edges: 0, uncoveredEdges: 0, states: 0,
                                 seconds: 0, note: "no harness: the member's graph cannot be walked")
        }
        return try checkStandInCoversMember(harness: memberStart, standIn: standInStart, role: role,
                                            renaming: renaming, droppedOutputs: source.droppedOutputs,
                                            maximumStates: premiseLimit)
    }

    /// P3, checked over the holder's graph in step with the harness's environment. Fails when there is no harness.
    func environmentCoversHolder(_ source: WallSource) throws -> PremiseResult {
        guard member != nil, !memberStart.isEmpty else {
            return PremiseResult(name: .environmentCoversHolder, held: false, edges: 0, uncoveredEdges: 0, states: 0,
                                 seconds: 0, note: "no harness")
        }
        return try checkEnvironmentCoversHolder(holder: holderStart, harness: memberStart, role: role,
                                                drainArms: source.drainArms, drainGuards: source.drainGuards, maximumStates: premiseLimit)
    }

    /// The three premises, in order: P0, P1, P3.
    public func premises() throws -> [PremiseResult] {
        let source = try wallSource()
        return [source.premise, try standInCoversMember(source), try environmentCoversHolder(source)]
    }

    /// Every claim's verdict. `fullCheck` is the `#check` of the full system (the test writes it); it runs once,
    /// for the claims that go to it and for the comparison column.
    public func verdicts(fullCheck: () async throws -> PieceCheck?) async throws -> VerdictTable {
        let premises = try premises()
        let (p0, p1, p3) = (premises[0], premises[1], premises[2])
        let claimsReadingTheWall = try claimsReadingIdleOrPending(inDirectory: sourceDirectory)
        let full = try await fullCheck()
        var notes: [String] = []
        // A check that stopped at a finding leaves its other claims undetermined: sweep that machine's invariants.
        func needsSweep(_ piece: PieceCheck?) -> Bool { piece.map { $0.report.outcome != .held } ?? false }
        let sweeps = Sweeps(
            holder: needsSweep(holder) ? try sweepInvariants(holderStart, maximumStates: replayLimit) : nil,
            member: needsSweep(member) && !memberStart.isEmpty ? try sweepInvariants(memberStart, maximumStates: replayLimit) : nil,
            full: (full == nil || needsSweep(full)) ? try sweepInvariants(fullStart, maximumStates: replayLimit) : nil)

        // What lets each side's *held* stand.
        // P1 walks the member only under the harness's environment, so it covers the member under the holder only when
        // that environment covers the holder: the two premises stand together (ARGUMENT.md section 3, "by induction on
        // run length"), and each side needs both. Both are about the pieces that ran, so both need P0.
        var holderVoid: [String] = []
        if !p0.held { holderVoid.append("P0 failed") }
        if !p1.held { holderVoid.append("P1 failed") }
        if !p3.held { holderVoid.append("P3 failed") }
        let doorPromise = member?.report.claims[doorPromiseName]
        if let member, let doorPromise, doorPromise != .held {
            holderVoid.append("the stand-in's door promise is \(doorPromise.rawValue) in \(member.name)")
        }
        var memberVoid: [String] = []
        if !p0.held { memberVoid.append("P0 failed") }
        if !p1.held { memberVoid.append("P1 failed") }
        if !p3.held { memberVoid.append("P3 failed") }
        let derived = verdict(of: unacceptedName, in: holder.report, sweep: sweeps.holder)
        if derived != .held {
            memberVoid.append("the derived promise (\(unacceptedName) on the holder's side) is \(derived?.rawValue ?? "unchecked")")
        }
        if member == nil { memberVoid.append("no harness") }

        let memberClaims = (member?.report.claims ?? [:]).filter { $0.key != doorPromiseName }
        var names = Set(holder.report.claims.keys).union(memberClaims.keys).union(Full.claimNames)
        if let full { names.formUnion(full.report.claims.keys) }
        var rows: [VerdictRow] = []
        for claim in names.sorted() {
            var row = try decide(claim, memberClaims: memberClaims, holderVoid: holderVoid, memberVoid: memberVoid, full: full,
                                 sweeps: sweeps, claimsReadingTheWall: claimsReadingTheWall)
            let reported = full?.verdict(of: claim)
            if reported == nil || reported == .undetermined, let swept = sweeps.full?.verdict(of: claim) {
                row.fullVerdict = swept
                row.fullVerdictBySweep = true
            } else {
                row.fullVerdict = reported
            }
            rows.append(row)
        }
        if Full.hasProcess {
            rows.append(stoppingRow(full: full, sweep: sweeps.full))
        }
        if let full, full.report.outcome != .held {
            notes.append("full check: \(describe(full.report.outcome))")
        }
        for (name, sweep) in [(holder.name, sweeps.holder), (member?.name ?? "", sweeps.member), (full?.name ?? "full", sweeps.full)] {
            guard let sweep else { continue }
            notes.append("kit sweep of \(name): \(sweep.states) states, " + String(format: "%.2f s", sweep.seconds)
                + (sweep.complete ? "" : ", stopped at its limit") + "; invariants violated: "
                + (sweep.violated.isEmpty ? "none" : sweep.violated.sorted().joined(separator: ", "))
                + (sweep.stopped == true ? "; a state stops" : ""))
        }
        var checks = [holder].map { (name: $0.name, states: $0.states, seconds: $0.seconds) }
        if let member { checks.append((name: member.name, states: member.states, seconds: member.seconds)) }
        if let full { checks.append((name: full.name, states: full.states, seconds: full.seconds)) }
        return VerdictTable(system: system, rows: rows, checks: checks, premises: premises, notes: notes,
                            holderVoid: holderVoid, memberVoid: memberVoid)
    }

    struct Sweeps {
        var holder: InvariantSweep?
        var member: InvariantSweep?
        var full: InvariantSweep?
    }

    /// A check's verdict of a claim, or, when the check stopped before deciding it, the sweep's.
    func verdict(of claim: String, in report: SwiftTLATesting.CheckReport, sweep: InvariantSweep?) -> Verdict? {
        let reported = report.claims[claim]
        if reported == nil || reported == .undetermined, let swept = sweep?.verdict(of: claim) { return swept }
        return reported
    }

    let doorPromiseName = "everyMessageLeavesTheDoor"
    let unacceptedName = "NoUnacceptedMessage"
    let overfillName = "NoQueueOverfill"

    private func lastPart(_ claim: String) -> String {
        String(claim.split(separator: ".").last ?? Substring(claim))
    }

    private func decide(_ claim: String, memberClaims: [String: Verdict], holderVoid: [String], memberVoid: [String],
                        full: PieceCheck?, sweeps: Sweeps, claimsReadingTheWall: Set<String>) throws -> VerdictRow {
        func inFull(_ why: String, replay: ReplayResult? = nil) -> VerdictRow {
            fullRow(claim, why: why, full: full, sweep: sweeps.full, replay: replay)
        }
        if lastPart(claim) == unacceptedName {
            return inFull("never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1)")
        }
        if claimsReadingTheWall.contains(lastPart(claim)) {
            return inFull("never by pieces: reads isIdle or pendingDeliveries (catalog S2)")
        }
        let property = Full.property(named: claim)
        let isInvariant = property.map { Full.invariantProperties.contains($0) } ?? false
        let isReachable = property.map { Full.reachabilityProperties.contains($0) } ?? false
        guard property != nil else {
            return VerdictRow(claim: claim, decided: .undecided, verdict: nil, states: nil, seconds: 0,
                              note: "the full system has no such claim")
        }
        if !isInvariant && !isReachable {
            return inFull("eventually claims go to the full check: rounds per step are not built")
        }
        // The sides that check the claim, with their verdicts.
        // `swept`: the piece's check stopped before deciding the claim, and the kit's sweep of it did.
        var sides: [(side: DecidedWhere, piece: PieceCheck, verdict: Verdict, void: [String], swept: InvariantSweep?)] = []
        func sweepDecided(_ report: SwiftTLATesting.CheckReport, _ sweep: InvariantSweep?) -> InvariantSweep? {
            let reported = report.claims[claim]
            return reported == nil || reported == .undetermined ? sweep : nil
        }
        if holder.report.claims[claim] != nil, let verdict = verdict(of: claim, in: holder.report, sweep: sweeps.holder) {
            sides.append((.holderSide, holder, verdict, holderVoid, sweepDecided(holder.report, sweeps.holder)))
        }
        if let member, memberClaims[claim] != nil, let verdict = verdict(of: claim, in: member.report, sweep: sweeps.member) {
            sides.append((.memberSide, member, verdict, memberVoid, sweepDecided(member.report, sweeps.member)))
        }
        guard !sides.isEmpty else { return inFull("neither piece checks it") }

        if isReachable {
            var replays: [String] = []
            for side in sides where side.verdict == .reached {
                guard let witness = side.piece.report.witnesses[claim] else { continue }
                let result = try replayOnFull(witness.steps.map(\.state), side: side.side, goal: .reaches(claim))
                if case .found(let run, let states) = result {
                    return VerdictRow(claim: claim, decided: .replayed, verdict: .reached, states: states,
                                      seconds: side.piece.seconds,
                                      note: "\(side.piece.name) witness replayed as a full run of \(run.count) states",
                                      replay: result, piece: .trace)
                }
                replays.append("\(side.piece.name) says reached, replay \(describe(result))")
            }
            let why = replays.isEmpty ? "not reached on a piece is never final: a piece has more behaviours"
                : replays.joined(separator: "; ")
            return routed(inFull(why))
        }

        // An invariant: a finding first, replayed on the full system.
        var replays: [String] = []
        var lastReplay: ReplayResult?
        for side in sides where side.verdict == .violated {
            let started = Date()
            guard let trace = try side.piece.counterexample(for: claim) ?? counterexample(claim, side: side.side) else {
                replays.append("\(side.piece.name) says violated, but no counterexample was found")
                continue
            }
            let result = try replayOnFull(trace, side: side.side, goal: .breaks(claim))
            lastReplay = result
            if case .found(let run, let states) = result {
                return VerdictRow(claim: claim, decided: .replayed, verdict: .violated, states: states,
                                  seconds: side.piece.seconds + Date().timeIntervalSince(started),
                                  note: "\(side.piece.name) trace of \(trace.count) states replayed as a full run of "
                                      + "\(run.count) that breaks the claim", replay: result, piece: .trace)
            }
            replays.append("\(side.piece.name) finding: replay \(describe(result))")
        }
        if !replays.isEmpty { return routed(inFull(replays.joined(separator: "; "), replay: lastReplay)) }

        if claim == overfillName, !sides.contains(where: { $0.side == .holderSide }) {
            return inFull("NoQueueOverfill is judged on the sender's side, which did not check it")
        }
        let notHeld = sides.filter { $0.verdict != .held }
        if !notHeld.isEmpty {
            return routed(inFull(notHeld.map { "\($0.piece.name) says \($0.verdict.rawValue)" }.joined(separator: "; ")))
        }
        let void = sides.flatMap { side in side.void.map { "\(side.side == .holderSide ? "holder" : "member") side: \($0)" } }
        if !void.isEmpty { return routed(inFull("held on the pieces, but " + void.joined(separator: "; "))) }
        let decided: DecidedWhere = sides.count == 2 ? .bothSides : sides[0].side
        let swept = sides.compactMap { side in side.swept.map { "\(side.piece.name) by the kit sweep (\($0.states) states): its check stopped first" } }
        return VerdictRow(claim: claim, decided: decided, verdict: .held,
                          states: sides.map { $0.swept?.states ?? $0.piece.states ?? 0 }.reduce(0, +),
                          seconds: sides.map { $0.piece.seconds + ($0.swept?.seconds ?? 0) }.reduce(0, +),
                          note: swept.joined(separator: "; "), piece: .verdict)
    }

    /// A row that went to the full check because of what a piece said or failed.
    private func routed(_ row: VerdictRow) -> VerdictRow {
        var row = row
        row.piece = .route
        return row
    }

    private func counterexample(_ claim: String, side: DecidedWhere) throws -> [Fields]? {
        switch side {
        case .holderSide: try shortestCounterexample(to: claim, from: holderStart, maximumStates: replayLimit)?.map(\.fields)
        default: try shortestCounterexample(to: claim, from: memberStart, maximumStates: replayLimit)?.map(\.fields)
        }
    }

    private func replayOnFull(_ trace: [Fields], side: DecidedWhere, goal: ReplayGoal) throws -> ReplayResult {
        let projection = side == .holderSide ? try holderProjection() : try memberProjection()
        return try replay(trace, projectedOnto: projection, in: fullStart, goal: goal, maximumStates: replayLimit)
    }

    private func fullRow(_ claim: String, why: String, full: PieceCheck?, sweep: InvariantSweep?,
                         replay: ReplayResult?) -> VerdictRow {
        let reported = full?.verdict(of: claim)
        if let full, let reported, reported != .undetermined {
            return VerdictRow(claim: claim, decided: .full, verdict: reported, states: full.states, seconds: full.seconds,
                              note: why, replay: replay)
        }
        let stopped = full.map { describe($0.report.outcome) } ?? "it did not run"
        if let sweep, let swept = sweep.verdict(of: claim) {
            return VerdictRow(claim: claim, decided: .fullSweep, verdict: swept, states: sweep.states,
                              seconds: sweep.seconds, note: "\(why); the full check \(stopped), so the kit swept every "
                                  + "full state", replay: replay)
        }
        return VerdictRow(claim: claim, decided: .undecided, verdict: nil, states: full?.states, seconds: full?.seconds ?? 0,
                          note: "\(why); the full check could not decide it (\(stopped))", replay: replay)
    }

    /// Stopping (and stuck) as a row: the full check's outcome, or the sweep's when the full check ended at another
    /// finding first. Never by pieces.
    private func stoppingRow(full: PieceCheck?, sweep: InvariantSweep?) -> VerdictRow {
        let claim = "stopping (built in)"
        var verdict: Verdict?
        switch full?.report.outcome {
        case .held: verdict = .held
        case .stopped: verdict = .violated
        default: verdict = nil
        }
        if let verdict, let full {
            return VerdictRow(claim: claim, decided: .full, verdict: verdict, states: full.states, seconds: full.seconds,
                              fullVerdict: verdict, note: "never by pieces (catalog S1)")
        }
        if let sweep, sweep.complete, let stopped = sweep.stopped {
            let swept: Verdict = stopped ? .violated : .held
            var row = VerdictRow(claim: claim, decided: .fullSweep, verdict: swept, states: sweep.states,
                                 seconds: sweep.seconds, fullVerdict: swept,
                                 note: "never by pieces (catalog S1); the full check \(full.map { describe($0.report.outcome) } ?? "did not run"), so the kit swept every full state")
            row.fullVerdictBySweep = true
            return row
        }
        return VerdictRow(claim: claim, decided: .undecided, verdict: nil, states: full?.states, seconds: full?.seconds ?? 0,
                          note: "never by pieces (catalog S1); the full check ended \(full.map { describe($0.report.outcome) } ?? "without running")")
    }
}

func describe(_ outcome: SwiftTLATesting.CheckReport.Outcome) -> String {
    switch outcome {
    case .held: "held"
    case .violated(let claim): "violated \(claim), and it stops at its first finding"
    case .stopped: "stopped"
    case .crashed: "crashed"
    case .stateLimitReached: "reached its state limit"
    case .undetermined(let claim): "undetermined \(claim)"
    }
}

func describe(_ result: ReplayResult) -> String {
    switch result {
    case .found(_, let states): "found a run (\(states) states)"
    case .notFound(let states): "found no run of the full system that ends where its claim does (\(states) states)"
    case .limitReached(let states): "reached its limit at \(states) states"
    }
}

/// The verdicts of a system the kit does not split (no wall, or a wall split-gen does not write): every claim is the
/// full check's, or the kit sweep's where the full check stopped at another finding first. `why` says why it is not
/// split. Nothing is decided by pieces.
public func unsplitVerdicts<Full: StateMachine>(system: String, fullStart: [Full], why: String, replayLimit: Int = 1_000_000,
                                                fullCheck: () async throws -> PieceCheck?) async throws -> VerdictTable {
    let full = try await fullCheck()
    let sweep = full.map { $0.report.outcome != .held } ?? true ? try sweepInvariants(fullStart, maximumStates: replayLimit) : nil
    var names = Full.claimNames
    if let full { names.formUnion(full.report.claims.keys) }
    var rows: [VerdictRow] = []
    let stopped = full.map { describe($0.report.outcome) } ?? "it did not run"
    for claim in names.sorted() {
        let reported = full?.verdict(of: claim)
        var row: VerdictRow
        if let full, let reported, reported != .undetermined {
            row = VerdictRow(claim: claim, decided: .full, verdict: reported, states: full.states, seconds: full.seconds,
                             fullVerdict: reported, note: why)
        } else if let sweep, let swept = sweep.verdict(of: claim) {
            row = VerdictRow(claim: claim, decided: .fullSweep, verdict: swept, states: sweep.states, seconds: sweep.seconds,
                             fullVerdict: swept, note: "\(why); the full check \(stopped), so the kit swept every full state")
            row.fullVerdictBySweep = true
        } else {
            row = VerdictRow(claim: claim, decided: .undecided, verdict: nil, states: full?.states, seconds: full?.seconds ?? 0,
                             fullVerdict: reported, note: "\(why); the full check could not decide it (\(stopped))")
        }
        rows.append(row)
    }
    if Full.hasProcess {
        var verdict: Verdict?
        switch full?.report.outcome {
        case .held: verdict = .held
        case .stopped: verdict = .violated
        default: verdict = nil
        }
        if let verdict, let full {
            rows.append(VerdictRow(claim: "stopping (built in)", decided: .full, verdict: verdict, states: full.states,
                                   seconds: full.seconds, fullVerdict: verdict, note: why))
        } else if let sweep, sweep.complete, let isStopped = sweep.stopped {
            let swept: Verdict = isStopped ? .violated : .held
            var row = VerdictRow(claim: "stopping (built in)", decided: .fullSweep, verdict: swept, states: sweep.states,
                                 seconds: sweep.seconds, fullVerdict: swept, note: "\(why); the kit swept every full state")
            row.fullVerdictBySweep = true
            rows.append(row)
        } else {
            rows.append(VerdictRow(claim: "stopping (built in)", decided: .undecided, verdict: nil, states: full?.states,
                                   seconds: full?.seconds ?? 0, note: "\(why); the full check ended \(stopped)"))
        }
    }
    var notes: [String] = ["not split: \(why)"]
    if let full, full.report.outcome != .held { notes.append("full check: \(describe(full.report.outcome))") }
    if let sweep {
        notes.append("kit sweep of \(full?.name ?? "full"): \(sweep.states) states" + (sweep.complete ? "" : ", stopped at its limit"))
    }
    return VerdictTable(system: system, rows: rows,
                        checks: full.map { [(name: $0.name, states: $0.states, seconds: $0.seconds)] } ?? [], notes: notes)
}
