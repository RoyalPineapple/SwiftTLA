import SwiftTLACheckedModel
import SwiftTLAFormalStrings

extension Names {
    enum Role { case field, setting, property, action, helper, binder }

    /// Keep the native machine's formal names in the exported variables,
    /// parameters and checks. Action names can keep Next and Spec, since the
    /// generated operators are allocated after the authored names.
    static func declarations(
        _ names: [Name], role: Role, reserving explicit: Set<String> = [], specification: String = "Spec"
    ) throws(ExportDefect) -> [TLAName] {
        let standard = DeclarationNames.integers.union(DeclarationNames.sequences)
            .union(DeclarationNames.finiteSets).union(DeclarationNames.tlaPredefinedIdentifierNames)
        var reserved = standard.union(explicit)
        if role == .setting || role == .property { reserved.formUnion(DeclarationNames.tlcDirectives) }
        if role != .action {
            reserved.formUnion(["Init", "Next", specification])
            if role != .field { reserved.insert("vars") }
        }
        let originals = names.map { $0.tla ?? Name.unescaped($0.swift) }
        // Fields are allocated together with the other operators in Names.init.
        // An implicit position field must yield to an explicitly named state field.
        guard role == .field || Set(originals).count == originals.count else {
            throw ExportDefect("two declarations share a TLA+ name")
        }
        var used = reserved.union(originals)
        var result: [TLAName] = []
        for (declaration, original) in zip(names, originals) {
            let stem = DeclarationNames.tlaDeclarationStem(original)
            // An explicit helper name may move generated Init, Next, Spec or vars aside.
            let exactHelper = role == .helper && declaration.tla != nil
            let unavailable = exactHelper ? standard : reserved
            if declaration.tla != nil && role != .binder {
                let exact = role != .property
                guard DeclarationNames.isTLADeclarationName(original),
                    !exact || (stem == original && !unavailable.contains(original) && (role == .action || exactHelper || original != "vars")) else {
                    throw ExportDefect("Cannot honor the TLA+ name `\(original)` for `\(declaration.swift)`")
                }
            }
            var spelling = stem
            if unavailable.contains(stem) || stem != original {
                var suffix = role == .setting ? 1 : 2
                while !used.insert(spelling).inserted {
                    spelling = stem + (role == .setting ? "_" : "__") + String(suffix)
                    suffix += 1
                }
            }
            guard let name = TLAName(spelling) else { throw ExportDefect("`\(original)` is not a TLA+ identifier") }
            result.append(name)
        }
        return result
    }
}
