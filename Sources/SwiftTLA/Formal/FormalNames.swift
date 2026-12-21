import Foundation
import Crypto
import SwiftTLAFormalStrings

package func isFormalIdentifier(_ name: String) -> Bool { DeclarationNames.isFormalIdentifier(name) }

package let tlaPredefinedIdentifierNames = DeclarationNames.tlaPredefinedIdentifierNames
package let tlcDirectiveNames = DeclarationNames.tlcDirectives

package func isTLADeclarationName(_ name: String) -> Bool { DeclarationNames.isTLADeclarationName(name) }

package func exactNameDiagnostic(_ declaration: String, _ request: String) -> CompilationDiagnostic {
    CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .binding,
        path: "declarations.\(declaration).tlaName", expected: "an unreserved, unique TLA+ identifier",
        actual: "Swift declaration '\(declaration)' requested '\(request)'",
        nextSafeAction: "Choose an available TLA+ identifier or omit tlaName for automatic allocation.")
}

// Record fields allow keywords, unlike declarations; lexer restrictions still apply.
package func isTLARecordFieldName(_ name: String) -> Bool { DeclarationNames.isTLARecordFieldName(name) }

package func tlaDeclarationStem(_ name: String) -> String { DeclarationNames.tlaDeclarationStem(name) }

package func behaviorOperatorName(
    preservingRefinementSpec: Bool, reserving names: Set<String>, avoiding declarations: Set<String>
) -> String {
    DeclarationNames.behaviorOperatorName(preservingRefinementSpec: preservingRefinementSpec, reserving: names, avoiding: declarations)
}

/// Names of the invariants the compiler generates for authored assertions. An algorithm assertion
/// and an atomic step assertion (`Do { ... }`) are both checked by TLC as invariants of the generated module.
package enum CompilerAssertionName {
    package static func algorithm(ordinal: Int) -> String { "__pcal_assert_\(ordinal)" }
    package static func step(label: String, ordinal: Int) -> String { "__step_assert_\(label)_\(ordinal)" }
    package static func contains(_ name: String) -> Bool {
        name.hasPrefix("__pcal_assert_") || name.hasPrefix("__step_assert_")
    }
}
