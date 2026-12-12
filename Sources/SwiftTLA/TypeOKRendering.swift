import TLAPlusSyntax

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
    /// The formal value of a member of an enumeration, or nil when it cannot be written.
    let literal: (CompiledValue) -> TLAValue?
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
        predicate(.reference(value), type, depth: depth, needs: &needs)
    }

    private func predicate(_ value: Operand, _ type: CompiledValueType, depth: Int, needs: inout Needs) -> String? {
        let bound = "\(prefix)\(depth)"
        switch type {
        case .int:
            guard !configuredIntegers else { return nil }
            needs.insert(.integers)
            return value.membership(in: .reference("Int"))
        case .bool:
            return value.membership(in: .syntax(BuiltinSetExprSyntax(.boolean).expression))
        case .string, .controlLocation:
            return value.membership(in: .syntax(BuiltinSetExprSyntax(.string).expression))
        case .parameter(let name):
            // The key type's configured set.
            return value.membership(in: .reference(name))
        case .finite(let members):
            return membership(value, members)
        case .named(let name) where variants[name] != nil:
            return Operand.reference(variantPredicateName(name)).applied(to: value).description
        case .named(let name):
            return enumerations[name].flatMap { membership(value, $0.sorted()) }
        case .set(let element):
            return predicate(.reference(bound), element, depth: depth + 1, needs: &needs)
                .map { universally(bound, in: value, body: $0) }
        case .array(let element):
            needs.formUnion([.integers, .sequences])
            let domain = value.domain
            let length = Operand.reference("Len").applied(to: value)
            let shape = domain.equal(to: length.rangeFromOne)
            guard let item = predicate(value[.reference(bound)], element, depth: depth + 1, needs: &needs) else { return shape }
            return "\(shape) /\\ \(universally(bound, in: domain, body: "(\(item))"))"
        case .dictionary(let key, let element):
            let index = Operand.reference(bound)
            let parts = [predicate(index, key, depth: depth + 1, needs: &needs),
                         predicate(value[index], element, depth: depth + 1, needs: &needs)].compactMap { $0 }
            guard !parts.isEmpty else { return nil }
            return universally(bound, in: value.domain, body: parts.map { "(\($0))" }.joined(separator: " /\\ "))
        case .record(let fields), .nominalRecord(_, let fields):
            let names = fields.map { Operand.literal(.string($0.name)) }
            let shape = value.domain.equal(to: .set(ordered(names)))
            let parts = zip(names, fields).compactMap { name, field in
                predicate(value[name], field.type, depth: depth, needs: &needs)
            }
            return ([shape] + parts.map { "(\($0))" }).joined(separator: " /\\ ")
        case .tuple(let elements):
            let indices = elements.indices.map { Operand.syntax(.integer(UInt($0 + 1))) }
            let shape = value.domain.equal(to: .set(indices))
            let parts = zip(indices, elements).compactMap { index, element in
                predicate(value[index], element, depth: depth, needs: &needs)
            }
            return ([shape] + parts.map { "(\($0))" }).joined(separator: " /\\ ")
        case .unknown, .modelValue, .union, .oneOf:
            // The rendered form of these depends on more than the type; no conjunct.
            return nil
        }
    }

    private func membership(_ value: Operand, _ members: [CompiledValue]) -> String? {
        guard !members.isEmpty else { return nil }
        if configuredIntegers, members.contains(where: { if case .integer = $0 { true } else { false } }) { return nil }
        var written: [Operand] = []
        for member in members {
            guard let formalValue = literal(member) else { return nil }
            written.append(.literal(formalValue))
        }
        return value.membership(in: .set(ordered(written)))
    }

    private func ordered(_ operands: [Operand]) -> [Operand] {
        // Enumeration literals sort by their rendered spelling, including encoded strings and wide integers.
        operands.map { ($0.description, $0) }.sorted { $0.0 < $1.0 }.map { $0.1 }
    }

    private func universally(_ bound: String, in domain: Operand, body: String) -> String {
        let binding: String
        if let domain = domain.expression, let name = try? IdentifierSyntax(validating: bound),
           let syntax = try? QuantifierBindingSyntax(names: [name], domain: domain) {
            binding = syntax.description
        } else {
            binding = "\(bound) \\in \(domain)"
        }
        // The quantifier constructor prints no space before the colon.
        return "\\A \(binding) : \(body)"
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
        let declarations = names.isEmpty ? [] : [recursiveDeclaration(names.map(variantPredicateName))]
        let variantDefinitions = names.compactMap { variantDefinition($0, needs: &needs) }
        let typeOK = "\(name) ==\n" + conjuncts.map { "    /\\ \($0)" }.joined(separator: "\n")
        return ((declarations + variantDefinitions + [typeOK]).joined(separator: "\n"), needs.modules)
    }

    func variantPredicateName(_ name: String) -> String {
        prefix + "Is" + name.split(separator: ".").joined(separator: "_")
    }

    private func recursiveDeclaration(_ names: [String]) -> String {
        let identifiers = names.compactMap { try? IdentifierSyntax(validating: $0) }
        if identifiers.count == names.count,
           let declaration = try? RecursiveDeclSyntax(identifiers.map { .init(name: $0, arity: 1) }) {
            return DeclListSyntax([.recursive(declaration)]).description
        }
        return "RECURSIVE " + names.map { "\($0)(_)" }.joined(separator: ", ")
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
        let argument = Operand.reference(value)
        let tag = Operand.literal(.string(CompiledVariantCase.tagField))
        let disjuncts = variant.cases.map { item -> String in
            let caseName = TLAValue.string(item.name)
            guard !item.payload.isEmpty else {
                let record = TLAValue.record(.init([.init(CompiledVariantCase.tagField, caseName)]))
                return argument.equal(to: .literal(record))
            }
            let fields = item.recordFieldNames.map { Operand.literal(.string($0)) }
            var conjuncts = [argument.domain.equal(to: .set(fields)), argument[tag].equal(to: .literal(caseName))]
            let reads: [Operand]
            if let labels = item.labels {
                reads = labels.map { argument[.literal(.string($0))] }
            } else {
                let values = argument[.literal(.string(CompiledVariantCase.valuesField))]
                let indices = item.payload.indices.map { Operand.syntax(.integer(UInt($0 + 1))) }
                conjuncts.append(values.domain.equal(to: .set(indices)))
                reads = indices.map { values[$0] }
            }
            conjuncts += zip(reads, item.payload).compactMap { read, type in
                predicate(read, type, depth: 0, needs: &needs).map { "(\($0))" }
            }
            return "/\\ " + conjuncts.joined(separator: "\n       /\\ ")
        }
        return "\(predicateName)(\(value)) ==\n" + disjuncts.map { "    \\/ \($0)" }.joined(separator: "\n")
    }

    // The pinned syntax library cannot construct every valid identifier or literal.
    private enum Operand: CustomStringConvertible {
        case syntax(ExprSyntax)
        case text(String)

        var expression: ExprSyntax? {
            if case .syntax(let expression) = self { return expression }
            return nil
        }

        var description: String {
            switch self {
            case .syntax(let expression): return expression.description
            case .text(let text): return text
            }
        }

        static func reference(_ name: String) -> Self {
            guard let identifier = try? IdentifierSyntax(validating: name) else { return .text(name) }
            return .syntax(.reference(identifier))
        }

        static func literal(_ value: TLAValue) -> Self {
            if let syntax = value.expressionSyntax { return .syntax(syntax) }
            return .text(value.description)
        }

        static func set(_ elements: [Self]) -> Self {
            let typed = elements.compactMap(\.expression)
            guard typed.count == elements.count else {
                return .text("{\(elements.map(\.description).joined(separator: ", "))}")
            }
            return .syntax(SetEnumerationExprSyntax(elements: typed).expression)
        }

        var domain: Self {
            guard let expression else { return .text("DOMAIN \(self)") }
            return .syntax(PrefixOperatorExprSyntax(operator: .domain, operand: expression).expression)
        }

        var rangeFromOne: Self {
            guard let expression else { return .text("1..\(self)") }
            return .syntax(.range(.integer(1), expression))
        }

        subscript(index: Self) -> Self {
            if let expression, let argument = index.expression,
               let evaluation = try? FunctionEvaluationExprSyntax(base: expression, arguments: [argument]) {
                return .syntax(evaluation.expression)
            }
            return .text("\(self)[\(index)]")
        }

        func applied(to argument: Self) -> Self {
            if let expression, let operand = argument.expression,
               let application = try? OperatorApplicationExprSyntax(base: expression, arguments: [operand]) {
                return .syntax(application.expression)
            }
            return .text("\(self)(\(argument))")
        }

        func membership(in set: Self) -> String {
            if let expression, let domain = set.expression {
                return ExprSyntax.member(expression, domain).description
            }
            return "\(self) \\in \(set)"
        }

        func equal(to other: Self) -> String {
            // The infix builder adds parentheses to a DOMAIN operand.
            if let expression, expression.expressionKind != .prefix(.domain), let rhs = other.expression {
                return ExprSyntax.equal(expression, rhs).description
            }
            return "\(self) = \(other)"
        }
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
            (try? member.rendered(using: layout)).map { RenderedSpecification.renamingModelValues($0, names: symbols) }
        }
        predicate.variants = enums.variants
        let variables = layout.variables.filter { $0.declaration.origin == .source }.compactMap { slot in
            variableTypes[slot.id].map { (name: slot.formalName, type: $0) }
        }
        return predicate.definition(named: name, over: variables).map { (name, $0.text, $0.modules) }
    }
}
