import Foundation
import SwiftTLA
import SwiftTLACheckedModel
@testable import SwiftTLAEngineModels
import Testing
import UpstreamParity
import SwiftTLAExport
import SwiftTLAGateCore

/// Select a fixed instance at initialization. The selector never changes, so each component
/// of the disjoint union has exactly its own transitions. This avoids starting 4,128 JVMs.
struct CheckerTerminationBatch {
    typealias Configuration = CheckerSelfCheck.Configuration
    let module: String
    let variables: String
    let invariants: [String]
    let fairness: String
    let judgeTurns: [String]

    init() throws {
        let folder = "../../Sources/EngineModels/"
        let files = [CheckerTerminationTLCTests.subject] + CheckerTerminationTLCTests.imports
        let result = try checkedFixture(folder + files[0] + ".swift", importing: files.dropFirst().map { folder + $0 + ".swift" })
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "CheckerSelfCheck" })
        let exported = try model.exported()
        let config = exported.configuration
        let lines = exported.tla.components(separatedBy: "\n")
        // The progress predicates do not depend on the input constants. Verify this before
        // sharing them. TLC cannot interpret temporal formulas under a state-level CASE.
        try #require(lines.contains("answers == <>(verdict > 0 \\/ noInitialStates)"))
        try #require(lines.contains("checker_explore_exploration_terminates == <>(checker.explore.exploration.phase = \"done\")"))
        let properties = config.components(separatedBy: "\n").filter { $0.hasPrefix("PROPERTY ") }
        try #require(Set(properties) == ["PROPERTY answers", "PROPERTY checker_explore_exploration_terminates",
                                         "PROPERTY checker_judge_loops_finishes", "PROPERTY checker_judge_lassos_answers"])
        var turns = [String]()
        for action in model.actions {
            let name = action.name.tla ?? action.name.unescapedSwift
            guard name.hasPrefix("checker_judge_") else { continue }
            try #require(action.parameters.isEmpty)
            turns.append(name)
        }
        try #require(!turns.isEmpty)
        judgeTurns = turns
        let prefix = "Spec == Init /\\ [][Next]_vars "
        let definition = try #require(lines.first { $0.hasPrefix(prefix) })
        let declaration = try #require(lines.first { $0.hasPrefix("VARIABLES ") })
        module = exported.tla
        variables = declaration
        fairness = String(definition.dropFirst(prefix.count))
        invariants = config.components(separatedBy: "\n").filter { $0.hasPrefix("INVARIANT ") }
            .map { String($0.dropFirst("INVARIANT ".count)) }
        let hasBugCheck = invariants.contains("neverABug")
        try #require(hasBugCheck)
    }

    func compare(_ inputs: [Configuration], id: String) throws -> Int {
        func select(_ operation: String) -> String {
            "CASE " + inputs.indices.map { "sample = \($0) -> C\($0)!\(operation)" }.joined(separator: " [] ")
        }
        let instances = inputs.enumerated().map { i, c in
            "C\(i) == INSTANCE CheckerSelfCheck WITH size <- \(c.size), edges <- \(c.edges), " +
            "initial <- \(c.initial), bad <- \(c.bad), goal <- \(c.goal), deadlock <- \(c.deadlock ? "TRUE" : "FALSE"), " +
            "budget <- \(c.budget), withholdConfirmation <- \(c.withholdConfirmation ? "TRUE" : "FALSE")"
        }
        let operations = ["begin", "arrive(state)", "noMoreArrivals", "answer", "checker_paths_start",
                          "checker_paths_take", "checker_paths_scan", "checker_paths_write"] + judgeTurns
        let definitions = (operations + invariants).map { "\($0) == \(select($0))" }
        let source = """
        ---- MODULE CheckerFamily ----
        EXTENDS Integers, Sequences
        VARIABLE sample
        \(variables)
        \(instances.joined(separator: "\n"))
        vars == C0!vars
        allVars == <<sample, vars>>
        \(definitions.joined(separator: "\n"))
        Initial == \(select("Init"))
        Move == \(select("Next"))
        Init == sample \\in 0..\(inputs.count - 1) /\\ Initial
        Next == UNCHANGED sample /\\ Move
        Spec == Init /\\ [][Next]_allVars \(fairness)
        answers == C0!answers
        checker_explore_exploration_terminates == C0!checker_explore_exploration_terminates
        checker_judge_loops_finishes == C0!checker_judge_loops_finishes
        checker_judge_lassos_answers == C0!checker_judge_lassos_answers
        ====
        """
        let checks = invariants.map { "INVARIANT \($0)" }
        let config = (["SPECIFICATION Spec"] + checks + ["PROPERTY answers", "PROPERTY checker_explore_exploration_terminates",
                                                          "PROPERTY checker_judge_loops_finishes",
                                                          "PROPERTY checker_judge_lassos_answers", "CHECK_DEADLOCK FALSE"]).joined(separator: "\n")
        let (outcome, log) = try pinnedTLCRun(
            modules: [("CheckerFamily", source), ("CheckerSelfCheck", module)], root: "CheckerFamily", cfg: config, id: id,
            dependencies: [.init(importingModule: "CheckerFamily", importedModule: "CheckerSelfCheck", structuralPath: [])])
        try #require(outcome == .completed, "\(id) \(log.suffix(3000))")
        let marker = " distinct states found, 0 states left on queue."
        let summary = try #require(log.components(separatedBy: marker).dropLast().last, "\(id) \(log.suffix(1000))")
        let number = try #require(summary.split(separator: " ").last)
        let states = try #require(Int(number))
        try #require(states > 0)
        return states
    }
}
