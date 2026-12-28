import Testing

struct ModelPropertyDiagnosticTests {
    @Test("Swift rejects invalid property identities, temporal predicates, missing getters and malformed labels")
    func invalidDeclarations() throws {
        let setup = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel struct First {
            private(set) var count = 0
            @Action mutating func step() { count += 1 }
            @TLAName("Safe") @Invariant var safe: Bool { count >= 0 }
        }
        @TLAModel struct Second {
            private(set) var count = 0
            @Action mutating func step() { count += 1 }
            @TLAName("Safe") @Invariant var safe: Bool { count >= 0 }
        }
        @TLAModel(refinementTarget: true) struct AbstractLabelTarget {
            private(set) var value = 0
            @Action mutating func stay() {}
        }
        """
        let label = "A property label requires one nonempty string literal without interpolation"
        let boolean = "cannot be used as a boolean"
        let expressions = [
            ("let foreign: First.Machine.Property = Second.Machine.Property.Safe",
             "cannot convert value of type 'Second.Machine.Property'"),
            (#"let string: First.Machine.Property = "Safe""#, "cannot convert value of type 'String'"),
            ("let missing: First.Machine.Property = .Missing", "has no member 'Missing'"),
            ("let excess: TemporalProperty = .eventually(true, false)", "extra argument"),
            ("let absent: TemporalProperty = .leadsTo(true)", "missing argument"),
            ("let predicate: TemporalProperty = .eventually(1)", boolean),
            ("let guardType: TemporalProperty = .conditional(1, then: .always(true), else: .always(false))", boolean),
            ("let branch: TemporalProperty = .conditional(true, then: .eventually(1), else: .always(false))", boolean),
            ("let arity: TemporalProperty = .conditional(true, then: .always(true), else: .always(false), .always(true))",
             "extra argument"),
            ("let raw: TemporalProperty = TemporalCondition<StateExpr>.always(.bool(true))",
             "cannot assign value of type 'TemporalCondition<StateExpr>'")
        ]
        let members = [
            (#"@TLAName("Undefined") @Temporal private(set) var temporal: TemporalProperty"#,
             "@Temporal requires an instance"),
            (#"@TLAName("WrongType") @Reachable var reachable: Bool { 1 }"#, "Incompatible shapes Bool and Int"),
            (#"@TLAName("Undefined") @Reachable private(set) var reachable: Bool"#, "@Reachable requires an instance"),
            (#"@TLAName(label: "") @TLAName("Empty") @Invariant var empty: Bool { true }"#, label),
            (#"@TLAName(label: "Goal \(1)") @TLAName("Interpolated") @Reachable var interpolated: Bool { true }"#, label),
            (#"@TLAName(label: "") @TLAName("Empty") @Refinement var abstract: AbstractLabelTarget { AbstractLabelTarget(value: count) }"#, label),
            (#"@TLAName(label: "Claim \(1)") @TLAName("Interpolated") @Refinement var abstract: AbstractLabelTarget { AbstractLabelTarget(value: count) }"#, label),
            (#"@TLAName("Undefined") @Temporal var temporal: TemporalProperty { .conditional(true, then: .always(true)) }"#,
             "missing argument for parameter 'else'")
        ]
        var lines = setup.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var cases: [Int: String] = [:]
        for (expression, reason) in expressions {
            lines.append(expression)
            cases[lines.count] = reason
        }
        for (index, member) in members.enumerated() {
            lines.append("@TLAModel struct InvalidClaim\(index) {")
            lines.append("    private(set) var count = 0")
            lines.append("    @Action mutating func step() { count += 1 }")
            lines.append("    " + member.0)
            cases[lines.count] = member.1
            lines.append("}")
        }
        let build = try runExternalGeneratedConsumer(files: [("Claims.swift", lines.joined(separator: "\n"))], run: false)
        try #require(build.status != 0)
        let errors = build.output.split(separator: "\n").filter { $0.contains(": error:") }
        for (i, line) in lines.enumerated() {
            let atSite = errors.filter { $0.contains("Claims.swift:\(i + 1):") }
            if let reason = cases[i + 1] {
                #expect(atSite.contains { $0.contains(reason) }, "\(line) expected \(reason), got \(atSite)")
            } else {
                #expect(atSite.isEmpty, "Invalid setup \(line): \(atSite)")
            }
        }
    }
}
