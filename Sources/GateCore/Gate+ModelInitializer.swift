import SwiftSyntax
import struct SwiftTLACheckedModel.Name

extension Gate {
    package struct Initialization {
        package var initializer: InitializerDeclSyntax?
        package var members: [String: FunctionCallExprSyntax] = [:]
        package var state: [ModelInitializer.Start] = []
    }

    /// Resolve stores once, before the attached macro and the module reader
    /// take their differently folded views of the initializer body.
    package struct ModelInitializer: Sendable {
        package struct Start {
            package let name: String
            let target: ExprSyntax
            package let value: ExprSyntax
        }

        private let starts: [Int: String]

        init?(_ model: StructDeclSyntax, wiring: MemberDeclarations) throws(HeaderError) {
            let members = model.memberBlock.members
            let initializers = members.compactMap { $0.decl.as(InitializerDeclSyntax.self) }
            guard let initializer = initializers.first else {
                // Injected holders get a generated initializer for their supplied members and settings.
                if wiring.isSystem, wiring.supplied.count != wiring.roles.count,
                   let missing = members.compactMap(StoredProperty.init).filter(\.setting).map(\.name).sorted().first {
                    throw HeaderError(message: "Set the configuration field '\(missing)' in an init of '\(model.name.text)'.", source: model.name)
                }
                return nil
            }
            guard initializers.count == 1 else {
                throw HeaderError(message: "A model has one `init` in the subset.", source: initializers[1])
            }
            let properties = members.compactMap(StoredProperty.init)
            let settings = Set(properties.filter(\.setting).map(\.name))
            var remaining = settings
            for parameter in initializer.signature.parameterClause.parameters {
                let name = Name.unescaped((parameter.secondName ?? parameter.firstName).text)
                guard parameter.secondName == nil, remaining.remove(name) != nil else {
                    throw HeaderError(message: "A parameter of `init` is a `let \(name)` of the model, with the same name and type.",
                        source: parameter)
                }
            }
            if let missing = remaining.sorted().first {
                throw HeaderError(message: "Give `init` a parameter named `\(missing)` for this setting.", source: initializer.signature)
            }
            var stores: [Int: String] = [:]
            var assigned: Set<String> = []
            for (index, item) in (initializer.body?.statements ?? []).enumerated() {
                let assignment = try Self.assignment(item)
                let target = assignment.target
                let name: String
                if let reference = target.as(DeclReferenceExprSyntax.self) {
                    name = reference.baseName.text
                } else if let member = target.as(MemberAccessExprSyntax.self),
                          member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
                    name = member.declName.baseName.text
                } else {
                    throw HeaderError(message: Self.form, source: target)
                }
                let key = Name.unescaped(name)
                guard assigned.insert(key).inserted else {
                    throw HeaderError(message: "Set `\(key)` once in `init`.", source: target)
                }
                if settings.contains(key) {
                    guard let input = assignment.value.as(DeclReferenceExprSyntax.self), Name.unescaped(input.baseName.text) == key else {
                        throw HeaderError(message: "`\(key)` takes the parameter of the same name, unchanged.", source: assignment.value)
                    }
                } else {
                    if wiring.isSystem, wiring.targets[key] == nil || !assignment.value.is(FunctionCallExprSyntax.self) {
                        throw HeaderError(message: "The init of a model with members sets each configuration field from the parameter "
                            + "of its name (`self.count = count`) and builds members (`scc = SCC(count: count)`), and does nothing else.",
                            source: item)
                    }
                    stores[index] = name
                }
            }
            if let missing = settings.subtracting(assigned).sorted().first {
                throw HeaderError(message: "Store the setting with `self.\(missing) = \(missing)`.", source: initializer.signature)
            }
            starts = stores
        }

        func constructs(_ name: String) -> Bool {
            starts.values.contains { Name.unescaped($0) == name }
        }

        package func stateStarts(in initializer: InitializerDeclSyntax) throws(HeaderError) -> [Start] {
            var result: [Start] = []
            for (index, item) in (initializer.body?.statements ?? []).enumerated() {
                guard let name = starts[index] else { continue }
                let assignment = try Self.assignment(item)
                result.append(Start(name: name, target: assignment.target, value: assignment.value))
            }
            return result
        }

        private static let form = "A line of `init` is `property = value` in the subset."

        private static func assignment(_ item: CodeBlockItemSyntax) throws(HeaderError) -> (target: ExprSyntax, value: ExprSyntax) {
            let expression: ExprSyntax? = switch item.item {
            case .expr(let expression): expression
            case .stmt(let statement): statement.as(ExpressionStmtSyntax.self)?.expression
            default: nil
            }
            guard let expression, let assignment = Gate.splitAssignment(expression) else {
                throw HeaderError(message: form, source: item)
            }
            return assignment
        }
    }

    /// The parser can return either a folded assignment or a flat sequence of operators.
    package static func splitAssignment(_ expression: ExprSyntax) -> (target: ExprSyntax, value: ExprSyntax)? {
        if let infix = expression.as(InfixOperatorExprSyntax.self), infix.operator.is(AssignmentExprSyntax.self) {
            return (infix.leftOperand, infix.rightOperand)
        }
        guard let sequence = expression.as(SequenceExprSyntax.self), sequence.elements.count >= 3 else { return nil }
        let elements = Array(sequence.elements)
        guard elements[1].is(AssignmentExprSyntax.self) else { return nil }
        let value = elements.count == 3 ? elements[2] : ExprSyntax(sequence.with(\.elements, ExprListSyntax(elements.dropFirst(2))))
        return (elements[0], value)
    }
}

extension Gate.ModelHeader {
    /// Bind the checked stores to this consumer's syntax. A system builds its
    /// members in init. Its own stored state has inline starting values.
    package func initialization(in model: StructDeclSyntax) throws(Gate.HeaderError) -> Gate.Initialization {
        guard let initializer, let syntax = model.memberBlock.members.lazy.compactMap({ $0.decl.as(InitializerDeclSyntax.self) }).first
        else { return .init() }
        var result = Gate.Initialization(initializer: syntax)
        let starts = try initializer.stateStarts(in: syntax)
        if isSystem {
            for start in starts {
                guard let call = start.value.as(FunctionCallExprSyntax.self) else {
                    throw Gate.HeaderError(message: "Construct a member with its initializer.", source: start.value)
                }
                result.members[Name.unescaped(start.name)] = call
            }
        } else {
            result.state = starts
        }
        return result
    }
}
