/// The `TypeOK` invariant the export writes from the resolved type of each state variable: the types the
/// generated Swift holds, which Swift's type checker has proved the generated machine keeps. TLC then checks
/// that the rendered `Init` and `Next` keep them too, in every run, whatever invariants the author wrote.
/// It catches a translation that changes a value's shape or range: a sequence written as a set, a missing
/// record field, a value outside an enumeration.
///
/// The invariant is a predicate, never a set to enumerate: `Seq(Int)` and `SUBSET Int` are infinite, but
/// checking that one value belongs to them is linear in its size. A type whose rendered form this function
/// does not know exactly gives no conjunct, so the invariant never rejects a value the type admits.
struct TypeOKPredicate {
    /// The prefix of the bound-variable names the predicate declares.
    let prefix: String
    /// Integers are written as configured Int64 words, not TLA+ integers.
    let configuredIntegers: Bool
    /// The members of each named enumeration.
    let enumerations: [String: Set<CompiledValue>]
    /// The TLA+ text of a member of an enumeration, or nil when it cannot be written.
    let literal: (CompiledValue) -> String?
    /// The enums whose cases carry payloads. Each has a `RECURSIVE` predicate, `<prefix>Is<name>(_)`, because the set
    /// of its values may be infinite (every tree), so membership cannot be written as a set.
    var variants: [String: CompiledVariantType] = [:]

    /// The standard modules a predicate reads; the module that holds it extends them.
    struct Needs: OptionSet {
        let rawValue: Int
        static let integers = Needs(rawValue: 1)
        static let sequences = Needs(rawValue: 2)

        var modules: Set<StandardModule> {
            var modules: Set<StandardModule> = []
            if contains(.integers) { modules.insert(.integers) }
            if contains(.sequences) { modules.insert(.sequences) }
            return modules
        }
    }

    /// The predicate that `value`, a TLA+ expression, has type `type`, or nil when the type gives none.
    /// Conjuncts that check shape come first, so TLC's left-to-right `/\` reads no field that is not there.
    func predicate(_ value: String, _ type: CompiledValueType, depth: Int = 0, needs: inout Needs) -> String? {
        let bound = "\(prefix)\(depth)"
        switch type {
        case .int:
            guard !configuredIntegers else { return nil }
            needs.insert(.integers)
            return "\(value) \\in Int"
        case .bool:
            return "\(value) \\in BOOLEAN"
        case .string, .controlLocation:
            return "\(value) \\in STRING"
        case .parameter(let name):
            // The key type's configured set.
            return "\(value) \\in \(name)"
        case .finite(let members):
            return membership(value, members)
        case .named(let name) where variants[name] != nil:
            return "\(variantPredicateName(name))(\(value))"
        case .named(let name):
            return enumerations[name].flatMap { membership(value, $0.sorted()) }
        case .set(let element):
            return predicate(bound, element, depth: depth + 1, needs: &needs).map { "\\A \(bound) \\in \(value) : \($0)" }
        case .array(let element):
            needs.formUnion([.integers, .sequences])
            let shape = "DOMAIN \(value) = 1..Len(\(value))"
            guard let item = predicate("\(value)[\(bound)]", element, depth: depth + 1, needs: &needs) else { return shape }
            return "\(shape) /\\ \\A \(bound) \\in DOMAIN \(value) : (\(item))"
        case .dictionary(let key, let element):
            let parts = [predicate(bound, key, depth: depth + 1, needs: &needs),
                         predicate("\(value)[\(bound)]", element, depth: depth + 1, needs: &needs)].compactMap { $0 }
            guard !parts.isEmpty else { return nil }
            return "\\A \(bound) \\in DOMAIN \(value) : " + parts.map { "(\($0))" }.joined(separator: " /\\ ")
        case .record(let fields), .nominalRecord(_, let fields):
            let names = fields.map { TLAValue.string($0.name).description }
            let shape = "DOMAIN \(value) = {\(names.sorted().joined(separator: ", "))}"
            let parts = zip(names, fields).compactMap { name, field in
                predicate("\(value)[\(name)]", field.type, depth: depth, needs: &needs)
            }
            return ([shape] + parts.map { "(\($0))" }).joined(separator: " /\\ ")
        case .tuple(let elements):
            let shape = "DOMAIN \(value) = {\(elements.indices.map { "\($0 + 1)" }.joined(separator: ", "))}"
            let parts = elements.enumerated().compactMap { index, element in
                predicate("\(value)[\(index + 1)]", element, depth: depth, needs: &needs)
            }
            return ([shape] + parts.map { "(\($0))" }).joined(separator: " /\\ ")
        case .unknown, .modelValue, .union, .oneOf:
            // The rendered form of these depends on more than the type; no conjunct.
            return nil
        }
    }

    private func membership(_ value: String, _ members: [CompiledValue]) -> String? {
        guard !members.isEmpty else { return nil }
        if configuredIntegers, members.contains(where: { if case .integer = $0 { true } else { false } }) { return nil }
        var written: [String] = []
        for member in members {
            guard let text = literal(member) else { return nil }
            written.append(text)
        }
        return "\(value) \\in {\(written.sorted().joined(separator: ", "))}"
    }

    /// The `TypeOK` definition over `variables` (formal name and type), preceded by the `RECURSIVE` predicates of
    /// the enums with payloads it reads, and the standard modules it reads, or nil when no variable's type gives a
    /// conjunct.
    func definition(named name: String, over variables: [(name: String, type: CompiledValueType)])
        -> (text: String, modules: Set<StandardModule>)? {
        var needs: Needs = []
        let conjuncts = variables.compactMap { predicate($0.name, $0.type, needs: &needs) }
        guard !conjuncts.isEmpty else { return nil }
        let names = variantNames(in: variables.map(\.type))
        // A payload predicate may be used before its body appears.
        let signatures = names.map { "\(variantPredicateName($0))(_)" }
        let declarations = signatures.isEmpty ? [] : ["RECURSIVE \(signatures.joined(separator: ", "))"]
        let variantDefinitions = names.compactMap { variantDefinition($0, needs: &needs) }
        let typeOK = "\(name) ==\n" + conjuncts.map { "    /\\ \($0)" }.joined(separator: "\n")
        return ((declarations + variantDefinitions + [typeOK]).joined(separator: "\n"), needs.modules)
    }

    func variantPredicateName(_ name: String) -> String {
        prefix + "Is" + name.split(separator: ".").joined(separator: "_")
    }

    /// The variants `types` hold, directly or through a payload, in the order they are first met.
    private func variantNames(in types: [CompiledValueType]) -> [String] {
        var names: [String] = []
        var pending = Array(types.reversed())
        var visited: Set<CompiledValueType> = []
        while let type = pending.popLast() {
            guard visited.insert(type).inserted else { continue }
            if case .named(let name) = type, let variant = variants[name] {
                names.append(name)
                pending.append(contentsOf: variant.cases.flatMap(\.payload).reversed())
            }
            pending.append(contentsOf: type.components.reversed())
        }
        return names
    }

    /// One disjunct per variant case checks fields, tag, then each payload. Shape comes before field reads.
    private func variantDefinition(_ name: String, needs: inout Needs) -> String? {
        guard let variant = variants[name] else { return nil }
        let predicateName = variantPredicateName(name)
        let value = prefix + "Value"
        let tag = TLAValue.string(CompiledVariantCase.tagField).description
        let disjuncts = variant.cases.map { item -> String in
            let caseName = TLAValue.string(item.name).description
            guard !item.payload.isEmpty else { return "\(value) = [\(CompiledVariantCase.tagField) |-> \(caseName)]" }
            let fields = item.recordFieldNames.map { TLAValue.string($0).description }
            var conjuncts = ["DOMAIN \(value) = {\(fields.joined(separator: ", "))}", "\(value)[\(tag)] = \(caseName)"]
            let reads: [String]
            if let labels = item.labels {
                reads = labels.map { "\(value)[\(TLAValue.string($0).description)]" }
            } else {
                let values = "\(value)[\(TLAValue.string(CompiledVariantCase.valuesField).description)]"
                conjuncts.append("DOMAIN \(values) = {\(item.payload.indices.map { "\($0 + 1)" }.joined(separator: ", "))}")
                reads = item.payload.indices.map { "\(values)[\($0 + 1)]" }
            }
            conjuncts += zip(reads, item.payload).compactMap { read, type in
                predicate(read, type, needs: &needs).map { "(\($0))" }
            }
            return "/\\ " + conjuncts.joined(separator: "\n       /\\ ")
        }
        return "\(predicateName)(\(value)) ==\n" + disjuncts.map { "    \\/ \($0)" }.joined(separator: "\n")
    }
}

extension CompiledProgram {
    /// The name of the `TypeOK` invariant, its definition for the root module and the standard modules the
    /// module must extend for it, or nil when no state variable's type gives a conjunct. The direct module and
    /// the PlusCal module write the same names.
    func typeOK(configuredIntegers: Bool) -> (name: String, definition: String, modules: Set<StandardModule>)? {
        let reserved = declaredNames.union(exportedModelValueNames).union(moduleMetadata.modelValueSymbols.values)
            .union(binderNames.values).union(layout.actions.map(\.renderedName)).union(exportedFunctions.names.values)
        var name = "TypeOK"
        while reserved.contains(name) { name += "_" }
        var prefix = "__SwiftTLATypeOK"
        while reserved.contains(where: { $0.hasPrefix(prefix) }) { prefix += "_" }
        let symbols = moduleMetadata.modelValueSymbols
        var predicate = TypeOKPredicate(prefix: prefix, configuredIntegers: configuredIntegers,
            enumerations: enums.domains) { [layout] member in
            (try? member.rendered(using: layout)).map { RenderedSpecification.renamingModelValues($0, names: symbols).description }
        }
        predicate.variants = enums.variants
        let variables = layout.variables.filter { $0.declaration.origin == .source }.compactMap { slot in
            variableTypes[slot.id].map { (name: slot.formalName, type: $0) }
        }
        return predicate.definition(named: name, over: variables).map { (name, $0.text, $0.modules) }
    }
}
