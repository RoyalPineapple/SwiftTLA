import Foundation
import SwiftTLA
import SwiftTLATesting

/// The verdicts of one wall, split: the holder's piece, the member's piece, replay of their findings in the full
/// system, and a full check where the split cannot decide (DESIGN.md, "Replay and fallback").
///
/// For each claim a piece checked:
/// - held (or a `@Reachable` claim not reached): decided on that side. The piece has every behaviour the real system
///   shows at the wall, so this is sound for safety; for behaviour claims of the holder it is sound only when no fair
///   step of the stand-in lost a guard, which `holderLivenessInFull` turns off.
/// - failing, and decided by one state: the piece's shortest counterexample is replayed in the full system. Found: the
///   verdict is violated, with that run. Not found, or the replay's limit: checked in full.
/// - anything else: checked in full.
/// A claim of the full system that neither piece checked is *not decided* unless `compareWithFull` runs the full check.
public struct SplitCheck<Holder: StateMachine, Member: StateMachine, Full: StateMachine> {
    public var holder: PieceCheck
    public var holderStart: [Holder]
    public var member: PieceCheck
    public var memberStart: [Member]
    public var fullStart: [Full]
    /// The model behind the wall, whose stand-in split-gen named `<member>StandIn`.
    public var memberName: String
    public var replayLimit: Int
    /// The holder's behaviour claims go to the full check: a fair step of the stand-in lost a guard (DESIGN.md, Liveness).
    public var holderLivenessInFull: Bool

    public init(holder: PieceCheck, holderStart: [Holder], member: PieceCheck, memberStart: [Member], fullStart: [Full],
                memberName: String, replayLimit: Int = 1_000_000, holderLivenessInFull: Bool = false) {
        self.holder = holder
        self.holderStart = holderStart
        self.member = member
        self.memberStart = memberStart
        self.fullStart = fullStart
        self.memberName = memberName
        self.replayLimit = replayLimit
        self.holderLivenessInFull = holderLivenessInFull
    }

    /// The fields the holder's piece shares with the full system, from their starting states.
    public func holderProjection() throws -> Projection {
        Projection.shared(piece: try holderStart[0].fields, full: try fullStart[0].fields,
                          renaming: standInRenaming(member: memberName))
    }

    /// The fields the member's piece shares with the full system.
    public func memberProjection() throws -> Projection {
        Projection.shared(piece: try memberStart[0].fields, full: try fullStart[0].fields,
                          renaming: standInRenaming(member: memberName))
    }

    /// Every claim's verdict. `fullCheck` is the `#check` of the full system (the test writes it); it runs at most
    /// once, when a claim falls back to it or when `compareWithFull` asks for the comparison column.
    public func verdicts(compareWithFull: Bool, fullCheck: () async throws -> PieceCheck) async throws -> VerdictTable {
        var full: PieceCheck?
        func fullResult() async throws -> PieceCheck {
            if let full { return full }
            let checked = try await fullCheck()
            full = checked
            return checked
        }
        var rows: [VerdictRow] = []
        for claim in holder.report.claims.keys.sorted() {
            rows.append(try await decide(claim, piece: holder, side: .holderSide, start: holderStart,
                projection: holderProjection(), livenessInFull: holderLivenessInFull, full: fullResult))
        }
        for claim in member.report.claims.keys.sorted() {
            rows.append(try await decide(claim, piece: member, side: .memberSide, start: memberStart,
                projection: memberProjection(), livenessInFull: false, full: fullResult))
        }
        let covered = Set(rows.map(\.claim))
        for claim in Full.claimNames.subtracting(covered).sorted() {
            rows.append(VerdictRow(claim: claim, decided: .notDecided, verdict: nil, states: nil, seconds: 0,
                                   note: "neither piece checks it"))
        }
        if compareWithFull {
            let comparison = try await fullResult()
            for index in rows.indices { rows[index].fullVerdict = comparison.verdict(of: rows[index].claim) }
            for index in rows.indices where rows[index].decided == .notDecided {
                rows[index].decided = .full
                rows[index].verdict = rows[index].fullVerdict
                rows[index].states = comparison.states
                rows[index].seconds = comparison.seconds
            }
        }
        var checks = [holder, member].map { (name: $0.name, states: $0.states, seconds: $0.seconds) }
        if let full { checks.append((name: full.name, states: full.states, seconds: full.seconds)) }
        return VerdictTable(rows: rows, checks: checks)
    }

    private func decide<Piece: StateMachine>(
        _ claim: String, piece: PieceCheck, side: DecidedWhere, start: [Piece], projection: Projection,
        livenessInFull: Bool, full: () async throws -> PieceCheck
    ) async throws -> VerdictRow {
        let verdict = piece.verdict(of: claim)
        let safety = Piece.safetyClaimNames.contains(claim)
        let inFull = Full.claimNames.contains(claim)
        func checkedInFull(_ why: String, replay: ReplayResult? = nil) async throws -> VerdictRow {
            guard inFull else {
                return VerdictRow(claim: claim, decided: .notDecided, verdict: nil, states: piece.states,
                                  seconds: piece.seconds, note: "\(why); the full system has no such claim", replay: replay)
            }
            let checked = try await full()
            return VerdictRow(claim: claim, decided: .full, verdict: checked.verdict(of: claim), states: checked.states,
                              seconds: checked.seconds, note: why, replay: replay)
        }
        if verdict == .held || verdict == .notReached, safety || !livenessInFull {
            return VerdictRow(claim: claim, decided: side, verdict: verdict, states: piece.states, seconds: piece.seconds)
        }
        guard verdict == .violated, safety, inFull else {
            let why = safety ? "\(piece.name) says \(verdict?.rawValue ?? "unchecked")"
                : "\(piece.name) says \(verdict?.rawValue ?? "unchecked"); behaviour claims are not replayed"
            return try await checkedInFull(why)
        }
        let started = Date()
        guard let trace = try piece.counterexample(for: claim)
                ?? shortestCounterexample(to: claim, from: start)?.map(\.fields) else {
            return try await checkedInFull("\(piece.name) says violated, but no counterexample was found")
        }
        let result = try replay(trace, projectedOnto: projection, in: fullStart, claim: claim, maximumStates: replayLimit)
        let seconds = piece.seconds + Date().timeIntervalSince(started)
        switch result {
        case .found(let run, let states):
            return VerdictRow(claim: claim, decided: .replayed, verdict: .violated, states: states, seconds: seconds,
                              note: "\(piece.name) trace of \(trace.count) states replayed as a full run of \(run.count)",
                              replay: result)
        case .notFound(let states):
            return try await checkedInFull("\(piece.name) finding not in the full system (replay searched \(states) states)", replay: result)
        case .limitReached(let states):
            return try await checkedInFull("replay reached its limit at \(states) states", replay: result)
        }
    }
}
