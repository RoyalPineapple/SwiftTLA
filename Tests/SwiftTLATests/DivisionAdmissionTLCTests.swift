import SwiftTLA
import Testing

struct DivisionAdmissionTLCTests {
    enum Probe: String, CaseIterable, Sendable {
        case admitted
        case rejectedAction
        case coincidentInvariant
        case beyondBoundary
        case shortCircuit
    }

    @Test("Pinned TLC distinguishes generated evaluation failures from constraint admission",
          .enabled(if: pinnedTLCIsInstalled), arguments: Probe.allCases)
    func configuredBoundaryVariants(probe: Probe) throws {
        let configuration = try DivisionAdmission.Configuration(stateLimit: probe == .beyondBoundary ? 2 : 4,
            limitActions: probe == .rejectedAction, guardDivision: probe == .shortCircuit)
        let source = try compiledFixture(DivisionAdmission.self, in: "ConstraintBoundaryEvaluationFixtures.swift")
        let rendered = try source.render(configuration: configuration)
        let selected: Set<String> = probe == .coincidentInvariant ? ["BeforeZeroDivisor"] : []
        let bundle = try rendered.tlaBundle(checking: selected, checkDeadlock: false)
        let result = try pinnedTLCRun(bundle: bundle, id: "evaluation-admission-\(probe.rawValue)")
        switch probe {
        case .admitted, .rejectedAction, .coincidentInvariant:
            try #require(result.outcome == .safetyViolation, "\(result.output)")
            try #require(result.output.contains("Invariant __SwiftTLAEvaluationOK is violated"), "\(result.output)")
            try requireExcludedTerminal(result.output, wireIntegers: bundle.usesConfiguredInt64)
            print("Semantic probe · evaluation-admission-\(probe.rawValue) · TLC=evaluation invariant at x=3")
        case .beyondBoundary, .shortCircuit:
            try #require(result.outcome == .completed, "\(result.output)")
            print("Semantic probe · evaluation-admission-\(probe.rawValue) · TLC=completed")
        }
    }
}
