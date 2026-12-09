import SwiftParser
import SwiftSyntax
import SwiftTLA

package func nativeSourceIdentifier(_ name: String) throws -> String {
    let tokens = Parser.parse(source: name).tokens(viewMode: .sourceAccurate).filter {
        $0.tokenKind != .endOfFile
    }
    guard tokens.count == 1, let token = tokens.first, token.text == name, name != "_" else {
        throw invalidSourceIdentifier(name)
    }
    switch token.tokenKind {
    case .identifier: return name
    case .keyword: return "`\(name)`"
    default: throw invalidSourceIdentifier(name)
    }
}

private func invalidSourceIdentifier(_ name: String) -> CompilationDiagnostic {
    CompilationDiagnostic(
        code: .unsupportedGeneratedValueShape,
        stage: .validation,
        path: "generatedMachineAPI.identifiers.\(name)",
        expected: "one named Swift identifier for a generated state field or action parameter",
        actual: name,
        nextSafeAction: "Choose a named Swift identifier; formal action labels may use arbitrary names."
    )
}
