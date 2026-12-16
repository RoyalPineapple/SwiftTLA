import SwiftTLA
/// Enum declarations own both Swift case encodings and their formal domains.
package struct CompiledEnums: Sendable {
    package let cases: [String: [(name: String, value: CompiledValue)]]
    package let domains: [String: Set<CompiledValue>]

    /// A finite enum can register a canonical subset and still expose Swift cases with the same formal encoding.
    func hasAliasedCases(_ type: CompiledValueType) -> Bool {
        guard case .named(let name) = type, let members = cases[name], let values = domains[name] else { return false }
        return members.count != values.count
    }

    /// The TLA value of a projected read is determined by the declared integer cases.
    func integerProjectionInput(_ rhs: IRExpr) -> IRExpr? {
        guard rhs.operation == .convert, rhs.resultType == .int, rhs.children.count == 1 else { return nil }
        let read = rhs.children[0]
        guard read.children.isEmpty else { return nil }
        switch read.operation {
        case .stateVariable, .boundValue: break
        default: return nil
        }
        guard let members = integerMembers(of: read.resultType) else { return nil }
        for member in members {
            var stack = [member]
            guard (try? rhs.operation.apply(to: &stack, operandCount: 1)) != nil, stack == [member] else { return nil }
        }
        return read
    }

    private func integerMembers(of type: CompiledValueType) -> [CompiledValue]? {
        let members: [CompiledValue]
        switch type {
        case .named(let name): members = cases[name]?.map(\.value) ?? []
        case .finite(let values): members = values
        default: return nil
        }
        guard !members.isEmpty, members.allSatisfy({ if case .integer = $0 { true } else { false } })
        else { return nil }
        return members
    }

    /// A straight-line capture spine with a represented integer and a terminal write frame.
    package func projectedAssignmentBinders(in action: IRAction) -> [BinderID]? {
        integerAssignmentBinders(in: action, requiresProjection: true)
    }

    func integerAssignmentBinders(in action: IRAction, requiresProjection: Bool) -> [BinderID]? {
        var body = action
        if case .and(.guard_, let continuation) = body { body = continuation }
        var binders: [BinderID] = []
        var usesRepresentation = false
        while case .define(let binder, let value, let continuation) = body {
            var pending = [value]
            while let node = pending.popLast() {
                switch node.operation {
                case .add where node.resultType == .int && node.children.count == 2:
                    pending.append(contentsOf: node.children)
                case .subtract, .multiply, .swiftQuotient, .swiftRemainder, .negate:
                    // A later operand can fail without changing the types of earlier captures.
                    // The separate numeric-enum projection contract still only admits addition.
                    guard !requiresProjection, node.resultType == .int,
                          node.children.count == (node.operation == .negate ? 1 : 2) else { return nil }
                    pending.append(contentsOf: node.children)
                case .convert where integerProjectionInput(node) != nil:
                    usesRepresentation = true
                case .value(.integer), .stateVariable, .boundValue:
                    guard node.children.isEmpty else { return nil }
                    if node.resultType != .int {
                        guard integerMembers(of: node.resultType) != nil else { return nil }
                        usesRepresentation = true
                    }
                default: return nil
                }
            }
            binders.append(binder)
            body = continuation
        }
        guard !requiresProjection || usesRepresentation else { return nil }
        // A rejecting frame still evaluates its preceding definitions. A failure there
        // observes the ordered prefix even though no state assignment can commit.
        if !requiresProjection, !binders.isEmpty, case .guard_(let test) = body, test.booleanConstant == false {
            return binders
        }
        let captured = Set(binders)
        var frame = [body]
        var writesCapture = false
        while let part = frame.popLast() {
            switch part {
            case .and(let left, let right): frame.append(contentsOf: [left, right])
            case .assign(_, let rhs):
                guard rhs.children.isEmpty else { return nil }
                switch rhs.operation {
                case .boundValue(let id) where captured.contains(id): writesCapture = true
                case .controlLocation: break
                default: return nil
                }
            case .unchanged: break
            case .guard_(let test) where test.booleanConstant == true: break
            default: return nil
            }
        }
        return writesCapture ? binders : nil
    }

    /// The enums whose cases carry payloads, by name. A value type names one as `.named(name)`.
    package let variants: [String: CompiledVariantType]

    package init(cases: [String: [(name: String, value: CompiledValue)]] = [:],
                 variants: [String: CompiledVariantType] = [:]) {
        self.cases = cases.mapValues { $0.sorted { $0.value < $1.value } }
        domains = self.cases.mapValues { Set($0.map(\.value)) }
        self.variants = variants
    }
}

/// Resolved declaration types and domains shared by compiler checking scopes.
package final class CompiledTypeInputs: Sendable {
    let refinements: [CompiledRefinementProgram]
    let generatedRefinements: [CompiledGeneratedModelRefinement]
    let identity: CompilationIdentity
    let moduleMetadata: CompiledModuleMetadata
    let moduleImports: CompiledModuleImports
    let requiredStandardModules: Set<StandardModule>
    let layout: DeclTable
    let semantics: CompiledSemantics
    let bindings: CompiledBindingTable
    let authoredAlgorithm: CompiledAuthoredPlusCalAlgorithmPlan?
    let plusCalDefineOperators: Set<OperatorID>
    package let variableTypes: [VariableID: CompiledValueType]
    package let checkingRegisterTypes: [CheckingRegisterID: CompiledValueType]
    package let bindingTypes: [BinderID: CompiledValueType]
    package let types: CompiledTypeContext

    package init(
        compilation: LoweredModule,
        types: CompiledTypeContext,
        resolveSourceType: (String) throws -> CompiledValueType
    ) throws {
        refinements = try compilation.refinements.map { refinement in
            let abstractInputs = try CompiledTypeInputs(compilation: refinement.abstract,
                types: types, resolveSourceType: resolveSourceType)
            return .init(id: refinement.id, name: refinement.name, instance: refinement.instance, operator: refinement.operator,
                abstract: try Pipeline.typedIR(abstractInputs),
                variableMappings: refinement.variableMappings)
        }
        generatedRefinements = compilation.generatedRefinements
        identity = compilation.identity
        moduleMetadata = compilation.moduleMetadata
        moduleImports = compilation.moduleImports
        requiredStandardModules = compilation.requiredStandardModules
        layout = compilation.layout
        semantics = compilation.semantics
        bindings = compilation.bindings
        authoredAlgorithm = compilation.authoredAlgorithm
        plusCalDefineOperators = compilation.plusCalDefineOperators
        self.types = types
        checkingRegisterTypes = try Dictionary(uniqueKeysWithValues: layout.checkingRegisters.map {
            ($0.id, try resolveSourceType($0.swiftType))
        })

        variableTypes = try Dictionary(uniqueKeysWithValues: layout.variables.map { variable in
            (variable.id, try variable.resolvedValueType
                ?? variable.generatedSwiftType.map(resolveSourceType) ?? .unknown)
        })
        var bindingTypes: [BinderID: CompiledValueType] = [:]
        for parameter in layout.parameters {
            bindingTypes[parameter.binder] = try resolveSourceType(parameter.swiftType)
        }
        for action in semantics.behavior.actions {
            for binding in action.bindings {
                bindingTypes[binding.binder] = try binding.generatedSwiftType.map(resolveSourceType) ?? .unknown
            }
        }
        for property in semantics.behavior.temporalProperties {
            for binding in property.bindings {
                bindingTypes[binding.binder] = try binding.generatedSwiftType.map(resolveSourceType) ?? .unknown
            }
        }
        for process in authoredAlgorithm?.processes ?? [] {
            bindingTypes[process.binder] = try resolveSourceType(process.swiftType)
        }
        for definition in semantics.operators.definitions.values {
            for parameter in definition.parameters {
                if case .value(let binder, let typeName?) = parameter {
                    bindingTypes[binder] = try resolveSourceType(typeName)
                }
            }
        }
        self.bindingTypes = bindingTypes
    }
}

/// Type relationships and nominal domains, independent of expressions and compiler stages.
package struct CompiledTypeContext: Sendable {
    package let enums: CompiledEnums
    package var namedDomains: [String: Set<CompiledValue>] { enums.domains }
    package let namedRepresentations: [String: CompiledValueType]
    package let formalNames: [String: String]

    package init(enums: CompiledEnums, formalNames: [String: String]) throws {
        self.enums = enums
        self.namedRepresentations = enums.cases.reduce(into: [:]) { result, declaration in
            let representations = Set(declaration.value.map { member -> CompiledValueType in
                switch member.value {
                case .integer: .int
                case .boolean: .bool
                case .string: .string
                case .constant: .modelValue
                default: .unknown
                }
            })
            if representations.count == 1, let representation = representations.first, representation != .unknown {
                result[declaration.key] = representation
            }
        }
        self.formalNames = formalNames
    }

    package func canProjectRead(_ source: CompiledValueType, to expected: CompiledValueType) -> Bool {
        var checks: [ResolvedProjectionPair: Bool] = [:]
        return canProjectRead(source, to: expected, checks: &checks)
    }

    /// Record component results during checking so conversion planning does not walk them again.
    package func canProjectRead(
        _ source: CompiledValueType, to expected: CompiledValueType,
        checks: inout [ResolvedProjectionPair: Bool]
    ) -> Bool {
        if source == expected { return true }
        let pair = ResolvedProjectionPair(source: source, target: expected)
        if let allowed = checks[pair] { return allowed }
        let allowed = checkProjection(source, to: expected, checks: &checks)
        checks[pair] = allowed
        return allowed
    }

    private func checkProjection(
        _ source: CompiledValueType, to expected: CompiledValueType,
        checks: inout [ResolvedProjectionPair: Bool]
    ) -> Bool {
        if let sources = source.unionAlternatives {
            return sources.map { canProjectRead($0, to: expected, checks: &checks) }.allSatisfy { $0 }
        }
        if let targets = expected.unionAlternatives {
            let members: [CompiledValue]?
            switch source {
            case .finite(let values): members = values
            case .named(let name): members = namedDomains[name].map(Array.init)
            default: members = nil
            }
            if let members, !members.isEmpty {
                return members.allSatisfy { member in
                    targets.filter { canProjectRead(.finite([member]), to: $0, checks: &checks) }.count == 1
                }
            }
            return targets.filter { canProjectRead(source, to: $0, checks: &checks) }.count == 1
        }
        switch (source, expected) {
        case (.dictionary(let a, let b), .dictionary(let c, let d)):
            let key = canProjectRead(a, to: c, checks: &checks)
            let value = canProjectRead(b, to: d, checks: &checks)
            return key && value
        case (.array(let a), .array(let b)), (.set(let a), .set(let b)):
            return canProjectRead(a, to: b, checks: &checks)
        case (.tuple(let a), .tuple(let b)) where a.count == b.count:
            return zip(a, b).map { canProjectRead($0, to: $1, checks: &checks) }.allSatisfy { $0 }
        case (.record(let a), .record(let b)) where a.map(\.name) == b.map(\.name):
            return zip(a, b).map { canProjectRead($0.type, to: $1.type, checks: &checks) }.allSatisfy { $0 }
        default: break
        }
        switch source {
        case .named(let name):
            if case .named(let optional) = expected, optional == name + "?",
               let source = namedDomains[name], let target = namedDomains[optional] {
                return source.isSubset(of: target) && !source.contains(.string("none"))
            }
            if expected != .unknown, namedRepresentations[name] == expected { return true }
            if case .finite(let members) = expected, let domain = namedDomains[name] {
                return domain.isSubset(of: Set(members))
            }
        case .finite(let members):
            if case .named(let name) = expected, let domain = namedDomains[name] {
                return !members.isEmpty && Set(members).isSubset(of: domain)
            }
            if case .finite(let destination) = expected {
                return Set(members).isSubset(of: Set(destination))
            }
            guard !members.isEmpty else { return false }
            return members.allSatisfy { member in
                switch (member, expected) {
                case (.integer, .int), (.boolean, .bool), (.string, .string), (.constant, .modelValue): true
                default: false
                }
            }
        default: break
        }
        return false
    }

    /// A checked view of a declared union member retains that member's Swift representation.
    package func declaredView(_ shape: FormalValueShape, in source: CompiledValueType) throws -> CompiledValueType? {
        func matches(_ type: CompiledValueType, _ view: FormalValueShape) throws -> Bool {
            if case .record(let fields) = view, let declared = type.recordFields {
                guard fields.count == declared.count else { return false }
                return try fields.allSatisfy { field in
                    guard let member = declared.first(where: { $0.name == field.name }) else { return false }
                    return try matches(member.type, field.shape)
                }
            }
            switch (type, view) {
            case (.set(let element), .set(let shape)), (.array(let element), .sequence(let shape)):
                return try matches(element, shape)
            case (.dictionary(let key, let value), .function(let keyShape, let valueShape)):
                return try matches(key, keyShape) && matches(value, valueShape)
            default: break
            }
            if case .tuple(let types) = type, case .tuple(let shapes) = view {
                guard types.count == shapes.count else { return false }
                return try zip(types, shapes).allSatisfy { try matches($0, $1) }
            }
            if case .oneOf(let left, let right) = type, case .union(let first, let second) = view {
                return try matches(left, first) && matches(right, second)
            }
            return try resolve(view) == type
        }
        if try matches(source, shape) { return source }
        guard let alternatives = source.unionAlternatives else { return nil }
        let members = try alternatives.compactMap { try declaredView(shape, in: $0) }
        return members.count == 1 ? members[0] : nil
    }

    /// Resolve structural type information using this program's nominal domains.
    package func resolve(_ shape: FormalValueShape) throws -> CompiledValueType {
        switch shape {
        case .integer: return .int
        case .boolean: return .bool
        case .string: return .string
        case .finite(let name, let values):
            let members = Set(values.map(CompiledValue.init(formal:)))
            if let key = namedDomains.keys.first(where: {
                formalNames[$0] == name && namedDomains[$0] == members
            }) { return .named(key) }
            return .finite(members.sorted())
        case .set(let item): return .set(try resolve(item))
        case .sequence(let item): return .array(try resolve(item))
        case .tuple(let items): return .tuple(try items.map(resolve))
        case .function(let key, let value): return .dictionary(try resolve(key), try resolve(value))
        case .record(let fields): return .record(try fields.map { .init(name: $0.name, type: try resolve($0.shape)) }.sorted { $0.name < $1.name })
        case .union(let first, let second): return try CompiledValueType.normalizedUnion([resolve(first), resolve(second)], namedDomains: namedDomains)
        case .unsupported(let name): throw CompiledValueType.diagnostic("view", "unsupported formal shape " + name)
        }
    }
}

/// Type-checked operands can still refer to unspecialized calls. Only specialization consumes them.
package struct CheckedIR: Sendable {
    let behavior: CompiledBehavior
    let formalModuleReplacements: [CompiledFormalModuleReplacement]
    let authoredAlgorithm: CompiledAuthoredPlusCalAlgorithmPlan?
    let refinements: [CompiledRefinementProgram]
    let generatedRefinements: [CompiledGeneratedModelRefinement]
    let variableTypes: [VariableID: CompiledValueType]
    let bindingTypes: [BinderID: CompiledValueType]
}
