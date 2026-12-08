import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

// Shared inputs for tests that compare the two DSL front ends: the runtime result
// builders that `#spec` expands to, and the syntax parser that `@TLAModel` runs.

/// Reads one specification closure through the syntax parser used by `@TLAModel`.
/// Each entry of `stringEnums` stands in for a nested Swift enum whose raw values equal its case names.
func syntaxFrontEndSpecification(
    named name: String, stringEnums: [String: [String]], _ source: String
) throws -> TLASpec {
    let enums = stringEnums.keys.sorted().map { typeName in
        SourceEnum(typeName: typeName,
            cases: stringEnums[typeName, default: []].map { (name: $0, value: TLAValue.string($0)) })
    }
    return SpecParser.parseSpecClosure(named: name, try parseSpecTestClosure(source),
        sourceTypes: SourceTypeMetadata(enums: enums))
}
