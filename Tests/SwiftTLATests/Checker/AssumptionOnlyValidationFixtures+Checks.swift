@_spi(AssumptionComparison) import SwiftTLA
import UpstreamParity

// The comparison tool's assumption checks for the fixtures in AssumptionOnlyValidationFixtures.swift, kept apart
// because a file with a model imports only SwiftTLA.

extension AssumptionOnlyFixture {
    static func scenarios() throws -> [AssumptionCheck] {
        [
            check("even", label: "Even value", try .init(limit: 2)),
            check("odd", label: "Odd value", try .init(limit: 3))
        ]
    }

    private static func check(_ name: String, label: String, _ configuration: Configuration) -> AssumptionCheck {
        .init(name, label: label, model: _modelDeclarationName, compilationIdentity: _compilationIdentity,
              parameters: { try configuration.formalParameters() }, evaluate: { try evaluateAssumptions(configuration: configuration) })
    }
}

extension PrintedAssumptionFixture {
    static func scenarios() throws -> [AssumptionCheck] {
        [check("solution", .init(limit: 2)), check("fallback", .init(limit: 3))]
    }

    private static func check(_ name: String, _ configuration: Configuration) -> AssumptionCheck {
        .init(name, model: _modelDeclarationName, compilationIdentity: _compilationIdentity,
              parameters: { try configuration.formalParameters() }, evaluate: { try evaluateAssumptions(configuration: configuration) })
    }
}
