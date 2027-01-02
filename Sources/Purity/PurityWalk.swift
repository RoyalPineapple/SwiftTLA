import Foundation

/// One walk of the scan over the call graph: each function once, each refusal at the line that needs it.
struct Walk {
    let scan: PurityScan
    private(set) var refusals: [PurityScan.Refusal] = []
    private(set) var walked: Set<String> = []
    private var visiting: Set<String> = []
    /// Functions whose answer leans on the order or the hash of a type their caller chooses, and on which: judged at
    /// each call, by the types the caller gives.
    private var sensitive: [String: Set<PurityScan.Kind>] = [:]
    private var seen: Set<PurityScan.Refusal> = []

    init(scan: PurityScan) { self.scan = scan }

    mutating func refuse(_ line: Substring?, _ message: String) {
        let refusal = PurityScan.Refusal(location: line.flatMap(Self.location), message: message)
        if seen.insert(refusal).inserted { refusals.append(refusal) }
    }

    private static func location(_ line: Substring) -> String? {
        guard let match = line.firstMatch(of: /loc "([^"]+)":(\d+):(\d+)/) else { return nil }
        return "\(match.1):\(match.2):\(match.3)"
    }

    mutating func walk(_ symbol: String) {
        guard !walked.contains(symbol), !visiting.contains(symbol), let function = scan.sil.functions[symbol],
              function.isDefined else { return }
        visiting.insert(symbol)
        defer { visiting.remove(symbol); walked.insert(symbol) }
        let parameters = Self.genericParameters(function.head)
        for line in function.body {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text.hasPrefix("//") || text.hasPrefix("[") || text.wholeMatch(of: /bb\d+.*/) != nil { continue }
            let instruction = text.firstMatch(of: /^(?:\(?%[\w, %]+\)? = )?([a-z_]+)/).map { String($0.1) }
            guard let instruction, Self.knownInstructions.contains(instruction) else {
                refuse(line, "the scan doesn't know what the SIL instruction '\(instruction ?? String(text.prefix(30)))' does, so it refuses it")
                continue
            }
            switch instruction {
            case "builtin":
                let name = text.firstMatch(of: /builtin "([^"]+)"/).map { String($0.1) } ?? text
                if name.wholeMatch(of: Self.safeBuiltin) == nil { refuse(line, "builtin '\(name)' isn't on the scan's list") }
            case "witness_method":
                guard let match = text.firstMatch(of: /witness_method \$(.*), #(\w+)\.("?[^!: "]+"?)/) else {
                    refuse(line, "the scan can't read this witness_method: \(text.prefix(80))")
                    continue
                }
                let type = match.1.trimmingCharacters(in: .whitespaces), proto = String(match.2)
                let requirement = match.3.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                if let witness = scan.sil.tables[.init(type: type, proto: proto)]?[requirement] {
                    judge(witness, at: line, substitutions: "", in: symbol)
                } else if !(type.contains("@opened(") || parameters.contains(String(type.split(separator: ".")[0]))
                            || type.hasPrefix("τ_") || type == "Self") {
                    refuse(line, "the scan can't find which function implements \(proto).\(requirement) for \(type)")
                }
            case "init_existential_addr", "alloc_existential_box":
                // `any Collection` holding a Set: whatever walks it later sees only the existential.
                let stored = text.components(separatedBy: ", $").dropFirst().joined(separator: " ")
                if Self.words(stored).contains(where: Self.unordered.contains) {
                    refuse(line, Self.hides("an existential (`any ...`)"))
                }
                walkConformances(of: stored, at: line, in: symbol)
            case "keypath":
                for match in text.matches(of: PurityScan.keyPathSymbol) {
                    judge(String(match.1), at: line, substitutions: "", in: symbol)
                }
            default:
                for match in text.matches(of: PurityScan.symbolInstruction) {
                    let target = String(match.2)
                    let given = match.1 == "function_ref" ? substitutions(in: symbol, calling: text) : ""
                    judge(target, at: line, substitutions: given, in: symbol)
                }
                if ["apply", "try_apply", "partial_apply", "begin_apply"].contains(instruction),
                   let given = text.firstMatch(of: /%\w+<(.*?)>\(/) {
                    let unknown = unplaced(String(given.1), parameters: parameters)
                    if !unknown.isEmpty { refuse(line, "this call is given \(unknown.joined(separator: ", ")), a type the scan can't place") }
                }
            }
        }
    }

    /// What the calls through the register that `line` defines are given.
    private func substitutions(in symbol: String, calling line: String) -> String {
        guard let register = line.split(separator: " = ").first.map(String.init) else { return "" }
        var given = ""
        for other in scan.sil.functions[symbol]?.body ?? [] {
            guard other.contains(register + "<"), other.firstMatch(of: /\b(apply|try_apply|partial_apply|begin_apply)\b/) != nil,
                  let range = other.range(of: register + "<") else { continue }
            let rest = other[range.upperBound...]
            if let end = rest.range(of: ">(") { given += " " + rest[..<end.lowerBound] }
        }
        return given
    }

    mutating func judge(_ target: String, at line: Substring?, substitutions: String, in caller: String?) {
        walkConformances(of: substitutions, at: line, in: caller)
        if let isConstant = scan.sil.globals[target] {
            if !isConstant { refuse(line, "'\(scan.signature(target))' is a global or static variable, which the check cannot see") }
            return
        }
        // A standard function on the approved list is judged by its row, whether or not its body is in this module:
        // the row says whether it walks, sorts or hashes.
        if scan.isSwiftSymbol(target) {
            let (name, given) = approvedName(target, substitutions)
            if name.firstMatch(of: Self.standardName) != nil, let kind = scan.approved[name] {
                lean(kind, given, name, at: line, caller: caller)
                return
            }
        }
        if scan.sil.functions[target]?.isDefined == true {
            walk(target)
            // The closed list: a Set or Dictionary is used only by the standard functions on the approved list, which
            // say what each leans on. Given to a generic parameter of the author's own code, it would be used through
            // the parameter's requirements, where nothing says whether order matters.
            let words = Self.words(substitutions)
            if words.contains(where: Self.unordered.contains) || Self.hidden(substitutions) {
                refuse(line, Self.hides("a generic parameter of '\(String(scan.signature(target).prefix(60)))'"))
                return
            }
            let parameters = caller.map { Self.genericParameters(scan.sil.functions[$0]?.head ?? "") } ?? []
            let named = words.filter { !Self.typeWords.contains($0) && !parameters.contains($0) && $0 != scan.module && $0 != "Swift" }
            let short = String(scan.signature(target).prefix(60))
            if sensitive[target]?.contains(.sorts) == true, let unlawful = named.first(where: { !lawful($0, .order) }) {
                refuse(line, "'\(short)' sorts a Set or Dictionary of \(unlawful), whose < the compiler didn't write")
            }
            if sensitive[target]?.contains(.hashes) == true, let unlawful = named.first(where: { !lawful($0, .hash) }) {
                refuse(line, "'\(short)' hashes \(unlawful), whose == or hash the compiler didn't write through all its fields")
            }
            // A caller that gives its own generic parameter passes the question up.
            if let caller, words.contains(where: { parameters.contains($0) || $0.hasPrefix("τ_") }) {
                sensitive[caller, default: []].formUnion(sensitive[target] ?? [])
            }
            return
        }
        guard scan.isSwiftSymbol(target) else {
            refuse(line, "'\(target)' is not a Swift function (a C name from @_silgen_name, @_cdecl or an import)")
            return
        }
        let (name, given) = approvedName(target, substitutions)
        guard let kind = scan.approved[name] else {
            let standard = name.firstMatch(of: Self.standardName) != nil
            if name.contains(".random") || name.contains(".shuffled") {
                refuse(line, "'\(name)' picks at random; the check does not yet try every result of a pick, so it "
                    + "refuses random words for now. Use #oneOf to try every value")
            } else {
                refuse(line, standard ? "'\(name)' is not on the approved list" : "'\(name)' has no source the scan can read")
            }
            return
        }
        lean(kind, given, name, at: line, caller: caller)
    }

    /// `==`, `hash` and `<` are judged by the laws (the compiler wrote them, through every field), and a hash is
    /// what the runs with fresh seeds sample; walking them here would refuse every own Hashable type.
    static let lawProtocols: Set<String> = ["Equatable", "Hashable", "Comparable"]

    /// Walks every witness of the author's own types that a call gives to generic code, or that an existential holds.
    /// Generic code uses a type only through its conformances, so whatever it could call is walked here, whichever
    /// requirement it picks: a witness that walks a Set is refused like any other function that does.
    private mutating func walkConformances(of types: String, at line: Substring?, in caller: String?) {
        let own = Set(Self.words(types)).intersection(scan.ownTypes)
        guard !own.isEmpty else { return }
        for (conformance, requirements) in scan.sil.tables.sorted(by: { "\($0.key)" < "\($1.key)" })
        where own.contains(PurityScan.lastWord(String(conformance.type.prefix { $0 != "<" })))
            && !Self.lawProtocols.contains(conformance.proto) {
            for witness in requirements.values.sorted() { judge(witness, at: line, substitutions: "", in: caller) }
        }
    }

    /// The signature a row of the approved list names, and the types a specialization gives.
    private func approvedName(_ target: String, _ substitutions: String) -> (name: String, given: String) {
        var name = scan.signature(target)
        var given = substitutions
        if let match = name.wholeMatch(of: /generic specialization <(.*?)> of (.*)/) {
            given += " " + match.1
            name = String(match.2)
        }
        name = name.replacing(/\.subscript\.(?:getter|read|_read|modify|unsafeAddressor) : \((.*)\) -> (.*)$/) {
            "." + "subscript(\($0.1)) -> \($0.2)"
        }
        name = name.replacing(/\.(\w+)\.(?:getter|read|_read|unsafeAddressor) : (.*)$/) { ".\($0.1) : \($0.2)" }
        return (name, given)
    }

    nonisolated(unsafe) static let standardName = /^(static )?(\(extension in Swift\):)?Swift\./

    /// Refuses a call whose answer leans on an order or a hash the check cannot fix.
    private mutating func lean(_ kind: PurityScan.Kind, _ given: String, _ name: String, at line: Substring?, caller: String?) {
        let parameters = caller.map { Self.genericParameters(scan.sil.functions[$0]?.head ?? "") } ?? []
        let unknown = unplaced(given, parameters: parameters)
        let short = String(name.split(separator: "(").first ?? Substring(name)).suffix(60)
        if !unknown.isEmpty {
            refuse(line, "'\(short)' is given \(unknown.joined(separator: ", ")), a type the scan can't place")
            return
        }
        let words = Self.words(given)
        let hidden = Self.hidden(given)
        let unordered = hidden || words.contains { Self.unordered.contains($0) }
        let named = words.filter { !Self.typeWords.contains($0) && !parameters.contains($0) && $0 != scan.module && $0 != "Swift" }
        let generic = words.contains { parameters.contains($0) || $0.hasPrefix("τ_") }
        switch kind {
        case .walks where unordered:
            let what = hidden ? "a value whose type is hidden (any, some)" : "a Set or Dictionary"
            refuse(line, "'\(short)' walks \(what), whose order the check can't know. Walk `sorted()`, or keep an "
                + "Array where the order matters")
        case .sorts where unordered && !named.allSatisfy({ lawful($0, .order) }):
            let unlawful = named.filter { !lawful($0, .order) }.joined(separator: ", ")
            refuse(line, "'\(short)' sorts an unordered source by a < the compiler didn't write (\(unlawful))")
        case .hashes where !named.allSatisfy({ lawful($0, .hash) }):
            let unlawful = named.filter { !lawful($0, .hash) }.joined(separator: ", ")
            refuse(line, "'\(short)' hashes \(unlawful), whose == or hash the compiler didn't write through all its fields")
        default: break
        }
        if generic, let caller, kind == .hashes || (kind == .sorts && unordered) { sensitive[caller, default: []].insert(kind) }
    }

    private static func hidden(_ given: String) -> Bool {
        given.contains("@opened(") || given.contains("@_opaqueReturnTypeOf(") || words(given).contains("any")
    }

    private static func hides(_ place: String) -> String {
        "this passes a Set or Dictionary (or a value whose type is hidden) to \(place), which could walk it in hash "
            + "order. Pass `sorted()` of it, or keep an Array where the order matters"
    }

    private enum Law { case hash, order }

    /// Whether the compiler wrote `==` and the hash (or `<`) of `type`, through every field and payload.
    private func lawful(_ type: String, _ law: Law, seen: Set<String> = []) -> Bool {
        let own = scan.ownTypes
        if !own.contains(type) {
            if Self.floats.contains(type) { return law == .hash }
            if Self.standard.contains(type) { return true }
            return false
        }
        if seen.contains(type) { return true }
        guard let fields = scan.sil.declarations[type] else { return false }
        let tables = scan.sil.tables.filter { PurityScan.lastWord($0.key.type) == type }
        func witness(_ proto: String, _ requirement: String) -> String? {
            tables.first { $0.key.proto == proto }?.value[requirement]
        }
        func firstCall(_ symbol: String) -> String? {
            for line in scan.sil.functions[symbol]?.body ?? [] {
                if let match = line.firstMatch(of: /function_ref @(\S+)/) { return String(match.1) }
            }
            return nil
        }
        func compilerWritten(_ symbol: String) -> Bool {
            guard let function = scan.sil.functions[symbol], function.isDefined else { return false }
            return !function.body.contains { $0.contains("loc \"") && !$0.contains("<compiler-generated>") }
        }
        // SwiftTLA's own enum macro writes `==` and the hash of a model's plain enum by the case's index.
        func enumMacroWritten(_ symbol: String) -> Bool {
            guard let function = scan.sil.functions[symbol], function.isDefined else { return false }
            return function.body.allSatisfy { line in
                !line.contains("loc \"") || line.contains("_TLAFiniteEnumfMm_.swift\"") || line.contains("<compiler-generated>")
            }
        }
        if law == .hash, let equal = witness("Equatable", "=="), let hash = witness("Hashable", "hash"),
           enumMacroWritten(firstCall(equal) ?? equal), enumMacroWritten(firstCall(hash) ?? hash),
           fields.isEmpty {
            return true
        }
        guard let equal = witness("Equatable", "=="), let equalBody = firstCall(equal),
              scan.signature(equalBody).contains("__derived_") else { return false }
        switch law {
        case .hash:
            guard let hash = witness("Hashable", "hash"), compilerWritten(firstCall(hash) ?? hash) else { return false }
            if let value = witness("Hashable", "hashValue"), !compilerWritten(firstCall(value) ?? value) { return false }
        case .order:
            guard let less = witness("Comparable", "<"), scan.signature(firstCall(less) ?? "").contains("__derived_") else { return false }
        }
        let inner = seen.union([type])
        return fields.flatMap(Self.words).filter { !Self.typeWords.contains($0) }.allSatisfy { lawful($0, law, seen: inner) }
    }

    /// The words of a substitution that are not a standard type, a type of this module or a generic parameter.
    private func unplaced(_ given: String, parameters: [String]) -> [String] {
        let clean = given.replacing(/@(?:opened|_opaqueReturnTypeOf)\([^)]*\)/, with: " ")
        let own = scan.ownTypes
        return Self.words(clean).filter { word in
            !(own.contains(word) || (Self.standard.contains(word) && !own.contains(word)) || Self.floats.contains(word)
              || Self.typeWords.contains(word) || word == scan.module || parameters.contains(word) || word.hasPrefix("τ_")
              || word == "Builtin")
        }
    }

    /// The type names in a substitution. A nested type's path counts as its last name: in `M.Model.Member` only
    /// `Member` is a value; `Model` names where it is declared.
    static func words(_ text: String) -> [String] {
        text.matches(of: /[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*/).map { PurityScan.lastWord(String($0.0)) }
    }

    static func genericParameters(_ head: String) -> [String] {
        guard let match = head.firstMatch(of: /\$@convention\([^)]*\) (?:@\w+ )*<([^>]*)>/) else { return [] }
        let list = match.1.components(separatedBy: " where ")[0]
        return list.split(separator: ",").map { $0.split(separator: ":")[0].trimmingCharacters(in: .whitespaces) }
    }

    static let standard: Set<String> = [
        "Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16", "UInt32", "UInt64", "Bool", "String", "Character",
        "Substring", "Array", "ArraySlice", "ContiguousArray", "Optional", "Range", "ClosedRange", "Set", "Dictionary", "Never",
        "Void", "IndexingIterator", "StaticString"]
    static let floats: Set<String> = ["Double", "Float", "Float16", "Float80", "CGFloat"]
    static let unordered: Set<String> = ["Set", "Dictionary"]
    static let typeWords: Set<String> = [
        "__", "Swift", "any", "some", "inout", "where", "Self", "Element", "Index", "Iterator", "SubSequence", "Indices", "Keys",
        "Values", "Wrapped", "Bound", "Key", "Value"]
    static let knownInstructions: Set<String> = Set("""
        alloc_existential_box project_existential_box
        integer_literal float_literal string_literal struct struct_extract struct_element_addr tuple tuple_extract
        tuple_element_addr destructure_tuple destructure_struct enum select_enum select_enum_addr switch_enum switch_enum_addr
        unchecked_enum_data unchecked_take_enum_data_addr unchecked_inplace_enum_data_addr init_enum_data_addr inject_enum_addr
        apply try_apply begin_apply end_apply abort_apply partial_apply function_ref witness_method builtin
        alloc_stack dealloc_stack load store copy_addr destroy_addr begin_access end_access load_borrow end_borrow begin_borrow
        copy_value destroy_value move_value retain_value release_value strong_retain strong_release mark_dependence
        br cond_br return throw throw_addr unreachable cond_fail yield unwind debug_value debug_step metatype
        thin_to_thick_function convert_function convert_escape_to_noescape init_existential_addr open_existential_addr
        keypath global_addr alloc_global end_cow_mutation ref_tail_addr index_addr pointer_to_address mark_uninitialized assign
        alloc_box project_box dealloc_box
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    // swiftlint:disable:next line_length
    nonisolated(unsafe) static let safeBuiltin = /(?:(?:s|u)?(?:add|sub|mul|sdiv|udiv|srem|urem|and|or|xor|shl|lshr|ashr)_(?:Int\d+|Word)|(?:s|u)(?:add|sub|mul)_with_overflow_Int\d+|cmp_(?:eq|ne|slt|sle|sgt|sge|ult|ule|ugt|uge)_(?:Int\d+|Word)|fcmp_\w+_FPIEEE\d+|f(?:add|sub|mul|div|rem|neg)_FPIEEE\d+|(?:fptosi|fptoui|sitofp|uitofp)_\w+|bitcast_FPIEEE64_Int64|(?:trunc|zext|sext)(?:OrBitCast)?_\w+|int_expect_Int1|(?:s|u)_to_(?:s|u)_checked_(?:trunc|conversion)_\w+|itofp_with_overflow_\w+|ptrtoint_Word|once|int_trap|getEnumTag|condfail_message|assumeTrue|assert_configuration)/
}
