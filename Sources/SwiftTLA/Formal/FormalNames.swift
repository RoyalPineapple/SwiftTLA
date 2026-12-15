import Foundation
import Crypto

package func isFormalIdentifier(_ name: String) -> Bool {
    func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        (65...90).contains(scalar.value) || (97...122).contains(scalar.value)
    }

    guard let first = name.unicodeScalars.first, first == "_" || isLetter(first) else { return false }
    return name.unicodeScalars.dropFirst().allSatisfy {
        $0 == "_" || isLetter($0) || (48...57).contains($0.value)
    }
}

private let tlaReservedWords: Set<String> = [
    "ACTION", "ACTIONS", "ASSUME", "ASSUMPTION", "AXIOM", "BY", "CASE", "CHOOSE",
    "CONSTANT", "CONSTANTS", "COROLLARY", "DEF", "DEFINE", "DEFS", "DOMAIN", "ELSE",
    "ENABLED", "EXCEPT", "EXTENDS", "HAVE", "HIDE", "IF", "IN", "INSTANCE", "LAMBDA",
    "LEMMA", "LET", "LOCAL", "MODULE", "NEW", "OBVIOUS", "OMITTED", "ONLY", "OTHER",
    "PICK", "PROOF", "PROPOSITION", "PROVE", "QED", "RECURSIVE", "SF_", "STATE",
    "SUBSET", "SUFFICES", "TAKE", "TEMPORAL", "TEMPORALS", "THEN", "THEOREM", "UNCHANGED",
    "UNION", "USE", "VARIABLE", "VARIABLES", "WF_", "WITH", "WITNESS"
]

// Reserve these in allocations without restricting source names or raw values.
package let tlaPredefinedIdentifierNames: Set<String> = ["TRUE", "FALSE", "BOOLEAN", "STRING"]

private let plusCalReservedWords: Set<String> = [
    "algorithm", "assert", "await", "begin", "call", "define", "do", "either", "else",
    "elsif", "end", "fair", "goto", "if", "macro", "or", "print", "procedure", "process",
    "return", "skip", "then", "variable", "variables", "when", "while", "with"
]

package func isTLADeclarationName(_ name: String) -> Bool {
    isFormalIdentifier(name) && tlaReservedWords.contains(name) == false
}

package func exactNameDiagnostic(_ declaration: String, _ request: String) -> CompilationDiagnostic {
    CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .binding,
        path: "declarations.\(declaration).tlaName", expected: "an unreserved, unique TLA+ identifier",
        actual: "Swift declaration '\(declaration)' requested '\(request)'",
        nextSafeAction: "Choose an available TLA+ identifier or omit tlaName for automatic allocation.")
}

// Record fields allow keywords, unlike declarations; lexer restrictions still apply.
package func isTLARecordFieldName(_ name: String) -> Bool {
    guard isFormalIdentifier(name) else { return false }
    if name == "_" || name == "WF_" || name == "SF_" { return true }
    return !name.hasPrefix("WF_") && !name.hasPrefix("SF_")
        && name.utf8.contains { (65...90).contains($0) || (97...122).contains($0) }
}

// Escape lexer restrictions here without changing accepted source names.
package func tlaDeclarationStem(_ name: String) -> String {
    if tlaReservedWords.contains(name) || name.hasPrefix("WF_") || name.hasPrefix("SF_") {
        return "_\(name)"
    }
    if name.utf8.contains(where: { (65...90).contains($0) || (97...122).contains($0) }) { return name }
    return "v\(name)"
}

package func isPlusCalDeclarationName(_ name: String) -> Bool {
    isTLADeclarationName(name) && plusCalReservedWords.contains(name) == false
}

/// Names of the invariants the compiler generates for authored assertions. An algorithm assertion
/// (`Assert` in a PlusCal step) and an atomic step assertion (`Do { ... }`) are both checked by TLC
/// as invariants of the generated module, where a published PlusCal model checks them as `Assert`
/// inside its transitions.
package enum CompilerAssertionName {
    package static func algorithm(ordinal: Int) -> String { "__pcal_assert_\(ordinal)" }
    package static func step(label: String, ordinal: Int) -> String { "__step_assert_\(label)_\(ordinal)" }
    package static func contains(_ name: String) -> Bool {
        name.hasPrefix("__pcal_assert_") || name.hasPrefix("__step_assert_")
    }
}
