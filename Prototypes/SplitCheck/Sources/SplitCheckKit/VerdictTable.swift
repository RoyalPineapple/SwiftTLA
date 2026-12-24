import Foundation
import SwiftTLATesting

/// Where a claim's verdict came from.
public enum DecidedWhere: String, Sendable, Equatable {
    /// The holder's piece (`HWith<M>StandIn`) held it.
    case holderSide = "split (holder side)"
    /// The member's piece (`MHarness`) held it.
    case memberSide = "split (member side)"
    /// A piece found it failing, and the same run was found in the full system.
    case replayed
    /// Checked on the full system: the replay found nothing, or the claim is a behaviour claim.
    case full
    /// Neither side decided it, and no full check was given.
    case notDecided = "not decided"
}

public typealias Verdict = SwiftTLATesting.CheckReport.ClaimResult

/// One claim's verdict.
public struct VerdictRow: Sendable, Equatable {
    public var claim: String
    public var decided: DecidedWhere
    public var verdict: Verdict?
    /// States of the search that decided it: the piece's, the replay's, or the full check's.
    public var states: Int?
    public var seconds: Double
    /// The full check's verdict for comparison, nil when the full system has no such claim or was not checked.
    public var fullVerdict: Verdict?
    public var note: String
    /// The replay of the piece's finding in the full system, when there was one.
    public var replay: ReplayResult?

    public init(claim: String, decided: DecidedWhere, verdict: Verdict?, states: Int?, seconds: Double,
                fullVerdict: Verdict? = nil, note: String = "", replay: ReplayResult? = nil) {
        self.replay = replay
        self.claim = claim
        self.decided = decided
        self.verdict = verdict
        self.states = states
        self.seconds = seconds
        self.fullVerdict = fullVerdict
        self.note = note
    }

    /// The split verdict differs from the full check's. Only two decided verdicts can differ: a row the split did not
    /// decide, or one the full check left undetermined (it stops at its first finding), never mismatches.
    public var mismatch: Bool {
        guard let verdict, let fullVerdict, verdict != .undetermined, fullVerdict != .undetermined else { return false }
        return verdict != fullVerdict
    }
}

public struct VerdictTable: Sendable, CustomStringConvertible {
    public var rows: [VerdictRow]
    /// The checks the table was built from, with their states and seconds.
    public var checks: [(name: String, states: Int?, seconds: Double)]

    public init(rows: [VerdictRow], checks: [(name: String, states: Int?, seconds: Double)] = []) {
        self.rows = rows
        self.checks = checks
    }

    public var mismatches: [VerdictRow] { rows.filter(\.mismatch) }

    public func row(_ claim: String) -> VerdictRow? { rows.first { $0.claim == claim } }

    public var markdown: String {
        func seconds(_ value: Double) -> String { String(format: "%.2f", value) }
        var lines = ["| Claim | Decided | Verdict | States | Seconds | Full | Mismatch | Note |",
                     "| --- | --- | --- | ---: | ---: | --- | --- | --- |"]
        for row in rows {
            lines.append("| \(row.claim) | \(row.decided.rawValue) | \(row.verdict?.rawValue ?? "-") | "
                + "\(row.states.map(String.init) ?? "-") | \(seconds(row.seconds)) | \(row.fullVerdict?.rawValue ?? "-") | "
                + "\(row.mismatch ? "MISMATCH" : "") | \(row.note) |")
        }
        if !checks.isEmpty {
            lines += ["", "| Check | States | Seconds |", "| --- | ---: | ---: |"]
            for check in checks {
                lines.append("| \(check.name) | \(check.states.map(String.init) ?? "-") | \(seconds(check.seconds)) |")
            }
        }
        return lines.joined(separator: "\n")
    }

    public var description: String { markdown }
}
