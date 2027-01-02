import SwiftParser
import SwiftSyntax
import SwiftTLACheckedModel

extension Gate {
    package enum CheckingRole: String, Sendable {
        case assumption = "Assumption"
        case constraint = "Constraint"
        case actionConstraint = "ActionConstraint"
        case stateView = "StateView"
        case symmetry = "Symmetry"
        case invariant = "Invariant"
        case reachable = "Reachable"
        /// Claims about whole runs, each written as the plain Bool it is about: `@Eventually var finishes: Bool { ... }`
        /// is `<>finishes`, `@AlwaysEventually` is `[]<>`, `@EventuallyAlways` is `<>[]`, and
        /// `@LeadsTo(from: \Self.waiting) var served: Bool` is `waiting ~> served`.
        case eventually = "Eventually"
        case alwaysEventually = "AlwaysEventually"
        case eventuallyAlways = "EventuallyAlways"
        case leadsTo = "LeadsTo"
        case temporal = "Temporal"
        case fairness = "Fairness"

        package var claimRole: Model.Claim.Role? {
            switch self {
            case .invariant: .invariant
            case .reachable: .reachable
            case .assumption: .assumption
            case .constraint: .constraint
            case .actionConstraint: .actionConstraint
            case .eventually, .alwaysEventually, .eventuallyAlways, .leadsTo, .temporal, .stateView, .symmetry, .fairness: nil
            }
        }

        /// The temporal word of a claim written as a Bool property, as `TemporalCondition` spells it: `eventually`,
        /// `alwaysEventually`, `eventuallyAlways` or `leadsTo`. `nil` for every other role.
        package var temporalWord: String? {
            switch self {
            case .eventually: "eventually"
            case .alwaysEventually: "alwaysEventually"
            case .eventuallyAlways: "eventuallyAlways"
            case .leadsTo: "leadsTo"
            default: nil
            }
        }

        private var result: String {
            switch self {
            case .temporal: "TemporalProperty"
            case .stateView: "Value"
            case .symmetry: "Set<Element>"
            case .fairness: "FairnessRule<Action>"
            default: "Bool"
            }
        }

        package var propertyForm: String {
            self == .leadsTo
                ? "@LeadsTo requires the Bool it starts from and an instance `var name: Bool { ... }` with only a getter: "
                    + "`@LeadsTo(from: \\Self.waiting) var served: Bool { ... }`."
                : "@\(rawValue) requires an instance `var name: \(result) { ... }` with only a getter."
        }
        package var methodForm: String {
            switch self {
            case .actionConstraint:
                "Write an action constraint as a nonmutating method that takes the state after the "
                    + "step and returns Bool: `@ActionConstraint func allowed(next: Self) -> Bool { next.sent <= sent + 1 }`. "
                    + "`self` is the state before the step."
            case .temporal: "Use @Temporal on a nonmutating method with finite parameters and result TemporalProperty."
            case .fairness: "Use @Fairness on a nonmutating method with one parameter and result \(result)."
            default: propertyForm
            }
        }

        fileprivate func accepts(_ type: TypeSyntax) -> Bool {
            // The Swift facade resolves the model's aliases for FairnessRule<Action>.
            self == .fairness || self == .stateView || self == .symmetry || type.trimmedDescription == result
                || (temporalWord != nil && self != .leadsTo && PerIdClaim.Result(type) != nil)
        }
    }

    /// The module gate resolves the generic child itself. Here we only
    /// identify values which must be supplied at the owner's specialization.
    private static func suppliedType(_ type: IdentifierTypeSyntax, receivers: [String], localTypes: Set<String>) -> Bool {
        guard !receivers.isEmpty else { return false }
        guard let arguments = type.genericArgumentClause else {
            return receivers.contains(Name.unescaped(type.name.text))
        }
        func dependsOnReceiver(_ element: GenericArgumentSyntax) -> Bool {
            guard let argument = element.argument.as(TypeSyntax.self) else { return false }
            if let nested = argument.as(IdentifierTypeSyntax.self) {
                let name = Name.unescaped(nested.name.text)
                if localTypes.contains(name) || receivers.contains(name) { return true }
                return nested.genericArgumentClause?.arguments.contains(where: dependsOnReceiver) == true
            }
            guard let projection = argument.as(MemberTypeSyntax.self), projection.genericArgumentClause == nil,
                  ["Input", "Reply", "Output"].contains(projection.name.text),
                  let base = projection.baseType.as(IdentifierTypeSyntax.self), base.genericArgumentClause == nil else { return false }
            return receivers.contains(Name.unescaped(base.name.text))
        }
        return arguments.arguments.contains(where: dependsOnReceiver)
    }

    /// The member ordinal survives both operator folding and removal of plain `try`.
    /// It is independent of offsets, trivia and the name used in a report.
    package struct CheckingDeclaration: Sendable {
        package let member: Int
        package let role: CheckingRole
        package let readsPrevious: Bool
        package let name: Name
        package let fairness: FairnessSelection?
        /// `@LeadsTo(from: \Self.name)`: the name of the Bool property of the same model the claim starts from, where
        /// the author wrote it.
        package var source: DeclReferenceExprSyntax?
    }

    static func checks(in model: StructDeclSyntax, inputs: Inputs, parameters: TypeParameters) throws(HeaderError) -> (
        checks: [Int: CheckingDeclaration], refinements: [Int: RefinementDeclaration], members: MemberDeclarations, initializer: ModelInitializer?
    ) {
        let receivers = parameters.models
        // A payload-only holder has no abstract receiver. Its concrete
        // member and payload child still have to be resolved by the module.
        let injected = receivers.isEmpty && !parameters.values.isEmpty
            && !model.memberBlock.members.contains { $0.decl.is(InitializerDeclSyntax.self) }
        var members = MemberDeclarations()
        let localTypes = Set(model.memberBlock.members.compactMap { member in
            (member.decl.as(StructDeclSyntax.self)?.name ?? member.decl.as(EnumDeclSyntax.self)?.name).map {
                Name.unescaped($0.text)
            }
        })
        var pending: [(Int, FunctionDeclSyntax, AttributeSyntax)] = []
        var refinements: [Int: RefinementDeclaration] = [:]
        var result: [Int: CheckingDeclaration] = [:]
        let readsPrevious = checksReadPrevious(model.memberBlock)
        for (index, member) in model.memberBlock.members.enumerated() {
            if readsPrevious { try refusePreviousMember(member.decl) }
            guard let attributes = member.decl.asProtocol(WithAttributesSyntax.self)?.attributes else { continue }
            if let variable = member.decl.as(VariableDeclSyntax.self), let mark = try MemberRole(variable) {
                members.roles[index] = mark
                if let field = StoredProperty(member) {
                    var receiver: String?
                    if !mark.isLinked, field.binding.initializer == nil,
                       let type = field.binding.typeAnnotation?.type.as(IdentifierTypeSyntax.self),
                       injected || suppliedType(type, receivers: receivers, localTypes: localTypes) {
                        members.supplied[index] = type
                        if !injected, type.genericArgumentClause == nil { receiver = Name.unescaped(type.name.text) }
                    }
                    members.targets[field.name] = HandlerTarget(role: mark, identifier: field.identifier,
                        copies: try field.checkedCopies(), constructed: field.binding.initializer != nil,
                        receiver: receiver)
                }
                if mark.isLinked, let name = variable.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.text {
                    members.linkedNames.insert(name)
                }
            } else if let method = member.decl.as(FunctionDeclSyntax.self), let mark = handlerMark(method) {
                pending.append((index, method, mark))
            }
            var role: CheckingRole?
            var source: DeclReferenceExprSyntax?
            var refinement: AttributeSyntax?
            for entry in attributes {
                guard let mark = entry.as(AttributeSyntax.self), let kind = attributeName(mark) else { continue }
                if kind == Vocabulary.refinement {
                    guard refinement == nil else {
                        throw HeaderError(message: "Give a refinement property only one checking role.", source: mark)
                    }
                    refinement = mark
                }
                guard let checking = CheckingRole(rawValue: kind) else { continue }
                guard role == nil else { throw HeaderError(message: "Give each checking property only one role.", source: mark) }
                if checking == .leadsTo {
                    guard let arguments = mark.argumentList, arguments.count == 1, let only = arguments.first,
                          only.label?.text == "from", modelPropertyName(in: only.expression, model: model.name.text) != nil,
                          let name = only.expression.as(KeyPathExprSyntax.self)?.components.first?.component
                            .as(KeyPathPropertyComponentSyntax.self)?.declName else {
                        throw HeaderError(.checkingShape(checking.propertyForm), source: mark)
                    }
                    source = name
                    role = checking
                    continue
                }
                if let argument = mark.argumentList?.first {
                    if checking == .actionConstraint { throw HeaderError(.checkingShape(checking.methodForm), source: mark) }
                    if checking != .assumption, checking != .constraint, argument.label == nil,
                       let literal = argument.expression.as(StringLiteralExprSyntax.self) {
                        let written = String(reflecting: literal.representedLiteralValue ?? "X")
                        throw HeaderError(message: "Name the claim by its property. Write `@TLAName(\(written))` to give it "
                            + "another name in TLA+.", source: mark)
                    }
                    throw HeaderError(message: "@\(kind) takes no arguments.", source: mark)
                }
                role = checking
            }
            if let refinement {
                guard role == nil else { throw HeaderError(message: "Give a refinement property only one checking role.", source: refinement) }
                refinements[index] = try RefinementDeclaration(member.decl, mark: refinement)
                continue
            }
            guard let role else { continue }
            let identifier = try checkingIdentifier(member.decl, role: role)
            let names = try spellings(attributes, acceptsLabel: member.decl.is(VariableDeclSyntax.self) || role == .temporal)
            result[index] = CheckingDeclaration(member: index, role: role,
                readsPrevious: Gate.readsPrevious(member.decl),
                name: Name(identifier.text, tla: names.formal, displayLabel: names.label),
                fairness: role == .fairness ? try FairnessSelection(member.decl, in: model, inputs: inputs) : nil, source: source)
        }
        try refuseSharedFormalNames(result, refinements, in: model)
        let initializer = try ModelInitializer(model, wiring: members)
        var handled: Set<String> = []
        for (index, method, mark) in pending {
            let handler = try OutputHandler(method, mark: mark, model: Name.unescaped(model.name.text),
                targets: members.targets, initializer: initializer)
            guard handled.insert(handler.handle).inserted else {
                throw HeaderError(message: "'\(handler.handle)' already has an @Outputs method. One method takes every "
                    + "output of a member: switch over it.", source: method.name)
            }
            members.handlers[index] = handler
        }
        if members.isSystem {
            for index in refinements.keys.sorted() {
                if let node = refinements[index]?.systemProjection {
                    throw HeaderError(message: "A refinement on a model with members must pass Swift values directly. "
                        + "Remove `formalProjection`.", source: node)
                }
            }
        }
        return (result, refinements, members, initializer)
    }

    /// The export defines every claim, temporal property and refinement as an operator of one module, by its formal name.
    private static func refuseSharedFormalNames(
        _ checks: [Int: CheckingDeclaration], _ refinements: [Int: RefinementDeclaration], in model: StructDeclSyntax
    ) throws(HeaderError) {
        let named = checks.mapValues(\.name).merging(refinements.mapValues(\.name)) { first, _ in first }
        var seen: Set<String> = []
        for index in named.keys.sorted() {
            guard let name = named[index] else { continue }
            let formal = name.tla ?? name.unescapedSwift
            guard seen.insert(formal).inserted else {
                let member = model.memberBlock.members[model.memberBlock.members.index(model.memberBlock.members.startIndex, offsetBy: index)]
                throw HeaderError(.sharedFormalName(formal, kind: "claim"), source: member.decl)
            }
        }
    }

    private static func checkingIdentifier(_ declaration: DeclSyntax, role: CheckingRole) throws(HeaderError) -> TokenSyntax {
        if let method = declaration.as(FunctionDeclSyntax.self) {
            let parameters = method.signature.parameterClause.parameters
            guard [.temporal, .fairness, .actionConstraint].contains(role), !method.attributes.has(Vocabulary.action),
                  !method.modifiers.contains(where: { ["static", "mutating"].contains($0.name.text) }),
                  method.genericParameterClause == nil, method.signature.effectSpecifiers == nil,
                  role == .temporal ? !parameters.isEmpty : parameters.count == 1,
                  let type = method.signature.returnClause?.type, role.accepts(type), method.body != nil else {
                throw HeaderError(.checkingShape(role.methodForm), source: method.signature)
            }
            if role == .actionConstraint {
                guard let next = parameters.first, next.firstName.text == "next", next.secondName == nil, next.attributes.isEmpty,
                      next.defaultValue == nil, next.ellipsis == nil, next.type.trimmedDescription == "Self" else {
                    throw HeaderError(.checkingShape(role.methodForm), source: method.signature)
                }
            }
            return method.name
        }
        guard role != .actionConstraint else { throw HeaderError(.checkingShape(role.methodForm), source: declaration) }
        guard let variable = declaration.as(VariableDeclSyntax.self),
              !variable.modifiers.contains(where: { $0.name.text == "static" }),
              variable.bindingSpecifier.text == "var", variable.bindings.count == 1, let binding = variable.bindings.first,
              let token = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let type = binding.typeAnnotation?.type, role.accepts(type), binding.accessorBlock != nil else {
            throw HeaderError(.checkingShape(role.propertyForm), source: declaration)
        }
        return token
    }
}
