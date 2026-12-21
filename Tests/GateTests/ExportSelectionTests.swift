import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct ExportSelectionTests {
    private func exported(_ name: String, including other: [String] = []) throws -> ExportedModule {
        let models = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Models")
        let sources = try ([name] + other).map { file in
            (file + ".swift", try String(contentsOf: models.appendingPathComponent(file + ".swift"), encoding: .utf8))
        }
        let result = Gate.check(sources: sources, values: ["limit": "8"])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == name }).exported()
    }

    @Test func graphSearchKeepsOnlyTheChecksThatProtectEachTurn() throws {
        let checks = try exported("Divider").checks
        let graph = try checks.selecting([], checkDeadlock: false)
        #expect(graph == "SPECIFICATION Spec\nINVARIANT divide_defined\nINVARIANT TypeOK\nCHECK_DEADLOCK FALSE\n")
        let checking = try checks.selecting([TLAName("truncates")!], checkDeadlock: false)
        #expect(checking.contains("INVARIANT truncates_defined\nINVARIANT truncates\n"))
    }

    @Test func theGraphAndAWitnessBothKeepActionConstraints() throws {
        let edge = try exported("EdgeBound")
        let two = TLAName("canReachTwo")!
        let four = TLAName("canReachFour")!
        let witness = try edge.checks.selecting([two], checkDeadlock: false)
        #expect(witness.contains("ACTION_CONSTRAINT smallStep\nINVARIANT canReachTwo_unreached\n"))
        #expect(!witness.contains("canReachFour"))
        #expect(try edge.checks.selecting([], checkDeadlock: false).contains("ACTION_CONSTRAINT smallStep\n"))
        #expect(throws: ExportedConfiguration.SelectionError.multipleWitnesses) {
            try edge.checks.selecting([two, four], checkDeadlock: false)
        }
        #expect(throws: ExportedConfiguration.SelectionError.witnessWithDeadlockCheck) {
            try edge.checks.selecting([two], checkDeadlock: true)
        }
    }

    @Test func theGraphComparisonCanObserveTheFirstOfSeveralWitnessesOrADeadlock() throws {
        let edge = try exported("EdgeBound")
        let checks: Set<TLAName> = [TLAName("canReachTwo")!, TLAName("canReachFour")!]
        let graph = try edge.checks.selecting(checks, checkDeadlock: true, search: .firstViolation)
        #expect(graph.contains("ACTION_CONSTRAINT smallStep\n"))
        #expect(graph.hasSuffix("INVARIANT canReachFour_unreached\nINVARIANT canReachTwo_unreached\nCHECK_DEADLOCK TRUE\n"))
        #expect(!graph.contains("canReachFive"))
    }

    @Test func constantsAreStatePredicatesForTLCButRemainConstantsForAssumptions() throws {
        let source = """
            @TLAModel struct Configured {
                let enabled: Bool
                private(set) var value = 0
                @Assumption var valid: Bool { enabled }
                @Invariant var safe: Bool { false }
                @Reachable var goal: Bool { enabled }
                @Action mutating func stay() { value = 0 }
            }
            """
        let result = Gate.check(source: source, file: "Configured.swift", values: ["enabled": "true"])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.tla.contains("safe == FALSE /\\ value = value"))
        #expect(module.tla.contains("goal == enabled /\\ value = value"))
        #expect(module.tla.contains("goal_unreached == ~goal"))
        #expect(module.tla.contains("valid == enabled\n"))
        #expect(module.tla.contains("ASSUME valid"))
    }

    @Test func aSelectionCanCheckOnlyLivenessOrOnlySafety() throws {
        let checks = try exported("Countdown").checks
        let temporal = try checks.selecting([TLAName("ringsAtLast")!], checkDeadlock: true)
        #expect(temporal == "SPECIFICATION Spec\nINVARIANT TypeOK\nPROPERTY ringsAtLast\nCHECK_DEADLOCK TRUE\n")
        let safety = try checks.selecting([TLAName("ringsOnlyAtZero")!], checkDeadlock: false, behavior: .initialAndNext)
        #expect(safety == "INIT Init\nNEXT Next\nINVARIANT ringsOnlyAtZero\nINVARIANT TypeOK\nCHECK_DEADLOCK FALSE\n")
        let unknown = TLAName("missing")!
        #expect(throws: ExportedConfiguration.SelectionError.unknownClaims([unknown])) {
            try checks.selecting([unknown], checkDeadlock: false)
        }
    }

    @Test func theRefinementNamesItsActualTargetAndForm() throws {
        let source = try exported("SafetyCounter", including: ["Tally"])
        let instance = TLAName("asTally_target")!
        #expect(source.checks.claims[TLAName("asTally")!] == .refinement(instance: instance, behavior: .initialAndNext))
        let target = try #require(source.imports[instance])
        #expect(target.identifiers.module.text == "Tally")
        #expect(target.identifiers.actions[TLAName("increment")!] == "increment")
        #expect(target.identifiers.variables[TLAName("count")!] == "count")
        #expect(try source.checks.selecting([], checkDeadlock: false).contains("CONSTANT limit = 8\n"))
    }
}
