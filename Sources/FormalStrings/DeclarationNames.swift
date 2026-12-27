/// Lexical escaping and standard-module bindings shared by the Swift and TLA+ writers.
package enum DeclarationNames {
    /// TLA+ builds a name from letters, digits and `_`, and needs a letter somewhere in it, so `2avSent` is a name.
    /// A name may also start with `_` and hold no letter, as Swift-side names like `_1` do.
    package static func isFormalIdentifier(_ name: String) -> Bool {
        func isLetter(_ scalar: Unicode.Scalar) -> Bool {
            (65...90).contains(scalar.value) || (97...122).contains(scalar.value)
        }

        guard let first = name.unicodeScalars.first,
            name.unicodeScalars.allSatisfy({ $0 == "_" || isLetter($0) || (48...57).contains($0.value) }) else { return false }
        return first == "_" || isLetter(first) || name.unicodeScalars.contains(where: isLetter)
    }

    private static let tlaReservedWords: Set<String> = [
        "ACTION", "ACTIONS", "ASSUME", "ASSUMPTION", "AXIOM", "BY", "CASE", "CHOOSE",
        "CONSTANT", "CONSTANTS", "COROLLARY", "DEF", "DEFINE", "DEFS", "DOMAIN", "ELSE",
        "ENABLED", "EXCEPT", "EXTENDS", "HAVE", "HIDE", "IF", "IN", "INSTANCE", "LAMBDA",
        "LEMMA", "LET", "LOCAL", "MODULE", "NEW", "OBVIOUS", "OMITTED", "ONLY", "OTHER",
        "PICK", "PROOF", "PROPOSITION", "PROVE", "QED", "RECURSIVE", "SF_", "STATE",
        "SUBSET", "SUFFICES", "TAKE", "TEMPORAL", "TEMPORALS", "THEN", "THEOREM", "UNCHANGED",
        "UNION", "USE", "VARIABLE", "VARIABLES", "WF_", "WITH", "WITNESS"
    ]

    // A directive ends the preceding CFG list of names or constant bindings.
    // These words remain legal as model values on the right of a binding.
    // ConfigurationValueExportTests checks this set against TLAPlusParser.
    package static let tlcDirectives: Set<String> = [
        "CONSTANT", "CONSTANTS", "CONSTRAINT", "CONSTRAINTS", "ACTION_CONSTRAINT", "ACTION_CONSTRAINTS",
        "INVARIANT", "INVARIANTS", "INIT", "NEXT", "VIEW", "SYMMETRY", "SPECIFICATION", "PROPERTY", "PROPERTIES",
        "ALIAS", "POSTCONDITION", "POSTCONDITIONS", "_PERIODIC", "_RL_REWARD", "_POSSIBLE", "CHECK_DEADLOCK"
    ]

    // Reserve these in allocations without restricting source names or raw values.
    package static let tlaPredefinedIdentifierNames: Set<String> = ["TRUE", "FALSE", "BOOLEAN", "STRING"]

    package static func isTLADeclarationName(_ name: String) -> Bool {
        isFormalIdentifier(name) && tlaReservedWords.contains(name) == false
    }

    package static func isTLARecordFieldName(_ name: String) -> Bool {
        guard isFormalIdentifier(name) else { return false }
        if name == "_" || name == "WF_" || name == "SF_" { return true }
        return !name.hasPrefix("WF_") && !name.hasPrefix("SF_")
            && name.utf8.contains { (65...90).contains($0) || (97...122).contains($0) }
    }

    /// In a record literal only the first label can be a keyword or a lone underscore.
    /// Record sets require identifiers at every position. Selectors allow any field name.
    package static func canSpellRecord(_ names: [String], literal: Bool) -> Bool {
        guard !names.isEmpty else { return false }
        return names.enumerated().allSatisfy { index, name in
            isTLARecordFieldName(name) && ((literal && index == 0) || (name != "_" && !tlaReservedWords.contains(name)))
        }
    }

    // Escape lexer restrictions here without changing accepted source names.
    package static func tlaDeclarationStem(_ name: String) -> String {
        if tlaReservedWords.contains(name) || name.hasPrefix("WF_") || name.hasPrefix("SF_") {
            return "_\(name)"
        }
        if name.utf8.contains(where: { (65...90).contains($0) || (97...122).contains($0) }) { return name }
        return "v\(name)"
    }

    /// A direct refinement may export the target's behavior under the conventional
    /// `Spec` name. Move the enclosing generated behavior aside, not the claim.
    package static func behaviorOperatorName(
        preservingRefinementSpec: Bool, reserving names: Set<String>, avoiding declarations: Set<String>
    ) -> String {
        guard preservingRefinementSpec, !names.contains("Spec") else { return "Spec" }
        let taken = names.union(declarations)
        var name = "SwiftTLABehavior"
        while taken.contains(name) { name += "_" }
        return name
    }

    package static let tlc: Set<String> = ["Print", "PrintT", "Assert", "JavaTime", "TLCGet", "TLCSet",
                "Permutations", "SortSeq", "RandomElement", "Any", "ToString", "TLCEval"]
    package static let integers: Set<String> = ["Int", "Nat"]
    package static let finiteSets: Set<String> = ["IsFiniteSet", "Cardinality"]
    package static let sequences: Set<String> = ["Seq", "Len", "Append", "Head", "Tail", "SubSeq", "SelectSeq"]
}
