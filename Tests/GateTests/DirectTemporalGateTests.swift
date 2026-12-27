import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct DirectTemporalGateTests {
    private func source(_ expression: String) -> String {
        """
        @TLAModel struct CountingSwitch {
            private(set) var count = 0
            @Action mutating func flip() { count = 1 - count }
            @Temporal var obligation: TemporalProperty { \(expression) }
        }
        """
    }

    @Test func nestedBranchesKeepTheirOwnShapeAndOrder() throws {
        let result = Gate.check(source: source("""
            .all([
                .eventually(count == 1),
                .conditional(count == 0,
                    then: .eventuallyIfEver(count == 1, count == 0),
                    else: .all([.always(count == 0), .eventuallyAlways(count == 1)]))
            ])
            """), file: "CountingSwitch.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let claim = try #require(model.temporals.first)
        guard case .all(let terms) = claim.shape, terms.count == 2,
              case .eventually = terms[0],
              case .conditional(_, let yes, let no) = terms[1],
              case .eventuallyIfEver = yes,
              case .all(let alternative) = no, alternative.count == 2,
              case .always = alternative[0], case .eventuallyAlways = alternative[1] else {
            Issue.record("Lost a temporal branch or reordered its obligations: \(model.dump)")
            return
        }
        #expect(claim.shape.conditions.count == 6)
        let module = try model.exported()
        #expect(module.configuration.contains("PROPERTY obligation"))
        #expect(module.tla.contains("IF count = 0 THEN"))
        #expect(module.tla.contains("<>(count = 1) => <>(count = 0)"))
        #expect(module.tla.contains("<>[](count = 1)"))
    }

    @Test func emptyConjunctionIsTrue() throws {
        let result = Gate.check(source: source(".all([])"), file: "CountingSwitch.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let claim = try #require(model.temporals.first)
        #expect(claim.shape.conditions.isEmpty)
        let module = try model.exported()
        #expect(module.tla.contains("obligation == TRUE"))
        #expect(module.configuration.contains("PROPERTY obligation"))
    }

    @Test(arguments: [
        ".all(.eventually(true))",
        ".all(claims: [.always(true)])",
        ".all([.eventually(true), false])",
        ".all([.conditional(true, then: false, else: .always(true))])",
        ".all([.conditional(false, then: .eventually(true), else: .all([false]))])",
        ".eventuallyIfEver(true)",
        ".eventuallyIfEver(true, then: false)",
        ".eventuallyIfEver(count, true)",
        ".eventuallyIfEver(false, count)"
    ])
    func malformedClaimsAreRejected(_ expression: String) {
        let result = Gate.check(source: source(expression), file: "CountingSwitch.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }
}
