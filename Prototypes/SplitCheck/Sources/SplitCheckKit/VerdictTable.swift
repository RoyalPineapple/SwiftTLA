import Foundation
import SwiftTLATesting

/// Where a claim's verdict came from.
public enum DecidedWhere: String, Sendable, Equatable {
    /// The holder's piece (`HWith<M>StandIn`) held it, and the holder side's premises held.
    case holderSide = "pieces (holder side)"
    /// The member's piece (`MHarness`) held it, and the member side's premises held.
    case memberSide = "pieces (member side)"
    /// Both pieces held it (`NoQueueOverfill`: the wall on the holder's side, the member's own queues on its side).
    case bothSides = "pieces (both sides)"
    /// A piece's finding, replayed on the full system to a state where the full system's own claim fails (or, for a
    /// `@Reachable` claim, is true).
    case replayed
    /// The full check's own verdict.
    case full
    /// The full check stopped at another finding first; the kit swept every full state (`sweepInvariants`).
    case fullSweep = "full (kit sweep)"
    /// Nothing could decide it: the full check did not finish, or stopped at another finding first.
    case undecided
}

public typealias Verdict = SwiftTLATesting.CheckReport.ClaimResult

/// How a row depends on a piece written by the old rules.
public enum OldRuleDependence: String, Sendable, Equatable {
    /// The verdict is the piece's *held*.
    case verdict
    /// The run came from the piece; the verdict is the replay's, on the full system.
    case trace
    /// The piece's answer (a finding replay could not confirm, an undetermined claim, a failed premise) sent the
    /// claim to the full check; the verdict is the full system's.
    case route
}

/// One claim's verdict.
public struct VerdictRow: Sendable, Equatable {
    public var claim: String
    public var decided: DecidedWhere
    public var verdict: Verdict?
    /// States of the search that decided it: the pieces', the replay's, or the full check's.
    public var states: Int?
    public var seconds: Double
    /// The full check's verdict for comparison, nil when the full system has no such claim or was not checked.
    public var fullVerdict: Verdict?
    public var note: String
    /// The replay of the piece's finding in the full system, when there was one.
    public var replay: ReplayResult?
    /// The comparison verdict is the kit's sweep of every full state: the full check stopped before deciding it.
    public var fullVerdictBySweep = false
    /// How the row depends on a piece written by the old rules (DESIGN.md, "What the prototype code does today").
    public var oldRulePiece: OldRuleDependence?

    public init(claim: String, decided: DecidedWhere, verdict: Verdict?, states: Int?, seconds: Double,
                fullVerdict: Verdict? = nil, note: String = "", replay: ReplayResult? = nil,
                oldRulePiece: OldRuleDependence? = nil) {
        self.replay = replay
        self.claim = claim
        self.decided = decided
        self.verdict = verdict
        self.states = states
        self.seconds = seconds
        self.fullVerdict = fullVerdict
        self.note = note
        self.oldRulePiece = oldRulePiece
    }

    /// The verdict as the split says it: *held (by pieces)* for a claim the pieces decided.
    public var verdictText: String {
        switch decided {
        case .holderSide, .memberSide, .bothSides: "held (by pieces)"
        case .undecided: "undecided"
        case .replayed, .full, .fullSweep: verdict?.rawValue ?? "-"
        }
    }

    /// The split verdict differs from the full check's. Only two decided verdicts can differ: a row the split did not
    /// decide, or one the full check left undetermined (it stops at its first finding), never mismatches.
    public var mismatch: Bool {
        guard decided != .undecided, let verdict, let fullVerdict, fullVerdict != .undetermined else { return false }
        return verdict != fullVerdict
    }
}

public struct VerdictTable: Sendable, CustomStringConvertible {
    public var system: String
    public var rows: [VerdictRow]
    /// The checks the table was built from, with their states and seconds.
    public var checks: [(name: String, states: Int?, seconds: Double)]
    public var premises: [PremiseResult]
    public var notes: [String]
    /// Why each side's *held* cannot stand, empty when it can.
    public var holderVoid: [String]
    public var memberVoid: [String]

    public init(system: String = "", rows: [VerdictRow], checks: [(name: String, states: Int?, seconds: Double)] = [],
                premises: [PremiseResult] = [], notes: [String] = [], holderVoid: [String] = [], memberVoid: [String] = []) {
        self.system = system
        self.rows = rows
        self.checks = checks
        self.premises = premises
        self.notes = notes
        self.holderVoid = holderVoid
        self.memberVoid = memberVoid
    }

    public var mismatches: [VerdictRow] { rows.filter(\.mismatch) }

    public func row(_ claim: String) -> VerdictRow? { rows.first { $0.claim == claim } }

    public var markdown: String {
        func seconds(_ value: Double) -> String { String(format: "%.2f", value) }
        func cell(_ text: String) -> String { text.replacingOccurrences(of: "|", with: "\\|") }
        var lines = ["| System | Claim | Decided | Verdict | States | Seconds | Full | Mismatch | Old-rule piece | Note |",
                     "| --- | --- | --- | --- | ---: | ---: | --- | --- | --- | --- |"]
        for row in rows {
            lines.append("| \(system) | \(row.claim) | \(row.decided.rawValue) | \(row.verdictText) | "
                + "\(row.states.map(String.init) ?? "-") | \(seconds(row.seconds)) | \(row.fullVerdict?.rawValue ?? "-")\(row.fullVerdictBySweep ? " (sweep)" : "") | "
                + "\(row.mismatch ? "MISMATCH" : "") | \(row.oldRulePiece?.rawValue ?? "") | \(cell(row.note)) |")
        }
        lines += ["", "| Check | States | Seconds |", "| --- | ---: | ---: |"]
        for check in checks {
            lines.append("| \(check.name) | \(check.states.map(String.init) ?? "-") | \(seconds(check.seconds)) |")
        }
        lines += [""] + premises.map { "- \(cell($0.summary))" }
        if !holderVoid.isEmpty { lines.append("- holder side void: " + holderVoid.joined(separator: "; ")) }
        if !memberVoid.isEmpty { lines.append("- member side void: " + memberVoid.joined(separator: "; ")) }
        lines += notes.map { "- \($0)" }
        return lines.joined(separator: "\n")
    }

    public var description: String { markdown }
}
