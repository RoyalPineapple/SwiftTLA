import Testing
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

/// `#spec` builds a runtime `TLASpec` with result builders, and `@TLAModel` parses the same
/// closure from syntax. The run-time drift check covers only all-`Int` ordered shapes, so this
/// suite compares the two paths for models with Bool, enum, set, and record fields.
///
/// The two paths disagree on every fixture today. The canonical encodings differ in three ways
/// (measured in CI, see Documentation/FrontEndUnification.md, "Measured disagreement"):
/// a literal set is one constant on one path and a set of element expressions on the other;
/// a non-`Int` initial value is a constant on the runtime path and an expression on the syntax
/// path; and only the syntax path tags a record with its nominal Swift type.
/// The expectation stays and is recorded as a known issue. It fails again as soon as a fixture
/// agrees, so this marking cannot outlive the disagreement.
struct FrontEndAgreementTests {
    enum Fixture: String, CaseIterable, Sendable {
        case booleanField = "BooleanSelection"
        case enumField = "EnumSelection"
        case setField = "SetStepMachine"
        case recordField = "ProjectedProgress"
        case recordAlternative = "CheckedViewInvariantMachine"
    }

    @Test("the runtime #spec value and the syntax compiler reach the same compilation identity",
          arguments: Fixture.allCases)
    func runtimeBuilderAndSyntaxParserAgree(_ fixture: Fixture) throws {
        let (runtime, syntax) = try identities(of: fixture)
        withKnownIssue("the runtime builders and the syntax parser build different specifications") {
            #expect(runtime == syntax, "\(fixture.rawValue): runtime builder and syntax parser disagree")
        }
    }

    private func identities(of fixture: Fixture) throws -> (runtime: CompilationIdentity, syntax: CompilationIdentity) {
        switch fixture {
        case .booleanField:
            return try identities(BooleanSelection.self, BooleanSelection.spec, in: "TypedSelectionFixtures.swift")
        case .enumField:
            return try identities(EnumSelection.self, EnumSelection.spec, in: "TypedSelectionFixtures.swift")
        case .setField:
            return try identities(SetStepMachine.self, SetStepMachine.spec, in: "CollectionCheckingFixtures.swift")
        case .recordField:
            return try identities(ProjectedProgress.self, ProjectedProgress.spec, in: "ProjectedFairnessFixtures.swift")
        case .recordAlternative:
            return try identities(CheckedViewInvariantMachine.self, CheckedViewInvariantMachine.spec,
                in: "CheckedViewInvariantFixtures.swift")
        }
    }

    /// The runtime path compiles the expanded `#spec` value; the syntax path compiles the fixture source.
    private func identities<Model>(_ model: Model.Type, _ spec: TLASpec, in file: String) throws
        -> (runtime: CompilationIdentity, syntax: CompilationIdentity) {
        (try spec.compile().identity, try compiledFixture(model, in: file).program.identity)
    }
}
