import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLA

struct SwiftStorageAssumption: Sendable {
    enum Role: Equatable, Sendable { case state, control, configuration }

    struct Source: Sendable {
        let name: String
        let spelling: String
        let emittedType: String
        let offset: Int
        let length: Int
        let role: Role

        init(field: AuthoredStateField, role: Role) {
            name = field.name
            spelling = field.identifier.trimmedDescription
            emittedType = field.emittedType
            offset = field.identifier.positionAfterSkippingLeadingTrivia.utf8Offset
            length = field.identifier.trimmedLength.utf8Length
            self.role = role
        }
    }

    enum Slot: Sendable {
        case variable(VariableID)
        case parameter(BinderID)
    }

    let source: Source
    let slot: Slot
    let type: CompiledValueType
}

/// The field and step identities of the IR returned by the same compilation that emits the machine.
struct ResolvedSwiftAssumptions: Sendable {
    struct Step: Sendable {
        let id: ActionID
        let uses: [SwiftOperationAssumption]
    }

    let fields: [SwiftStorageAssumption]
    let steps: [Step]

    init(program: IRProgram, surface: GeneratedSurface) throws {
        fields = try surface.swiftStorageAssumptions.map { field in
            if field.role == .configuration {
                guard let parameter = program.layout.parameters.first(where: { $0.reference.name == field.name }),
                      let type = program.bindingTypes[parameter.binder] else { throw Self.missing(field.name, offset: field.offset) }
                return .init(source: field, slot: .parameter(parameter.binder), type: type)
            }
            guard let variable = program.layout.variables.first(where: { $0.declaration.name == field.name }),
                  let type = program.variableTypes[variable.id] else { throw Self.missing(field.name, offset: field.offset) }
            return .init(source: field, slot: .variable(variable.id), type: type)
        }
        let uses = Dictionary(grouping: surface.swiftOperationAssumptions, by: \.action)
        var retained: [Step] = []
        for action in program.layout.actions {
            guard let actionUses = uses[action.declaration.name] else { continue }
            retained.append(.init(id: action.id, uses: actionUses))
        }
        let found = Set(retained.flatMap { $0.uses.map(\.action) })
        if let missing = surface.swiftOperationAssumptions.first(where: { !found.contains($0.action) }) {
            throw Self.missing(missing.action, offset: missing.offset)
        }
        steps = retained
    }

    static func missing(_ name: String, offset: Int? = nil) -> CompilationDiagnostic {
        var diagnostic = CompilationDiagnostic(code: .unknownReference, stage: .binding, path: "swiftAssumptions.\(name)",
            expected: "the resolved declaration used by the generated machine", actual: "no matching declaration",
            nextSafeAction: "Report a model compiler inconsistency.")
        diagnostic.sourceOffset = offset
        return diagnostic
    }
}

extension SwiftBackend {
    /// A macro emits these beside the machine, in the authored type's scope. Their bodies are never called.
    static func assumptionWitnessMembers(for compilation: MacroCompilation) throws -> [DeclSyntax] {
        var members: [DeclSyntax] = []
        // Swift checks these bodies in the author’s scope. Deleting an uncalled witness can let a wrong field type compile.
        // [Counterexample](../../../Documentation/CompilerSafeguards.md#these-generated-functions-have-no-callers)
        let assumptions = compilation.swiftAssumptions
        let prefix = compilation.surface.swiftAssumptionPrefix
        var storage = [String]()
        let names = Dictionary(uniqueKeysWithValues: assumptions.fields.map { ($0.source.name, $0.source.spelling) })
        func path(_ field: String) throws -> String {
            guard let spelling = names[field] else { throw ResolvedSwiftAssumptions.missing(field) }
            return "\\Self.\(spelling)"
        }
        for field in assumptions.fields {
            let spelling = field.source.spelling
            let authored = "\\Self.\(spelling)"
            switch field.source.role {
            case .state: storage.append("SwiftTLA._checkModelFieldTypes(\(authored), \\State.\(spelling))")
            case .configuration: storage.append("SwiftTLA._checkModelReadTypes(\(authored), \\Configuration.\(spelling))")
            case .control: break
            }
            let type: String
            switch field.type {
            case .int: type = nativeIntType
            case .bool: type = nativeBoolType
            default: continue
            }
            let check = field.source.role == .configuration ? "_checkModelReadType" : "_checkModelWritableFieldType"
            storage.append("SwiftTLA.\(check)(\(authored), \(type).self)")
        }
        if !storage.isEmpty { members.append(witness(prefix + "Storage", checks: storage)) }

        func operand(_ value: SwiftOperationAssumption.Operand) throws -> String {
            switch value {
            case .field(let name): return try path(name)
            case .integer(let value): return String(value)
            }
        }
        for step in assumptions.steps {
            let checks = try step.uses.map { use in
                switch use.operation {
                case .guardField(let field):
                    return "SwiftTLA._checkModelReadType(\(try path(field)), \(nativeBoolType).self)"
                case .addition(let target, let value):
                    return "SwiftTLA._checkModelIntegerAddition(\(try path(target)), \(try operand(value)))"
                case .copy(let target, let source):
                    return "SwiftTLA._checkModelCopy(\(try path(target)), \(try path(source)))"
                case .lessThan(let target, let left, let right):
                    return "SwiftTLA._checkModelIntegerComparison(\(try path(target)), \(try path(left)), \(try operand(right)))"
                case .setInsertion(let target, let element):
                    return "SwiftTLA._checkModelSetInsertion(\(try path(target)), \(try path(element)))"
                }
            }
            members.append(witness(prefix + "Action\(step.id.ordinal)", checks: checks))
        }
        return members
    }

    private static func witness(_ name: String, checks: [String]) -> DeclSyntax {
        "private static func \(raw: name)() {\n\(raw: checks.joined(separator: "\n"))\n}"
    }
}
