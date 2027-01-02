import SwiftSyntax
import struct SwiftTLACheckedModel.Name
import struct SwiftTLACheckedModel.Model

extension Gate {
    /// Member accessors, storage and request routing must agree on which
    /// properties hold copies, including qualified names and generic trivia.
    package static func copyModel(in binding: PatternBindingSyntax) -> TypeSyntax? {
        guard let dictionary = binding.typeAnnotation?.type.as(DictionaryTypeSyntax.self),
              let model = memberIDArgument(in: dictionary.key),
              model.trimmedDescription == dictionary.value.trimmedDescription else { return nil }
        return dictionary.value
    }

    /// The copy key and the action or output parameter must name the same member type.
    package static func memberIDArgument(in type: TypeSyntax) -> TypeSyntax? {
        let arguments: GenericArgumentClauseSyntax?
        if let named = type.as(IdentifierTypeSyntax.self), named.name.text == "MemberID" {
            arguments = named.genericArgumentClause
        } else if let qualified = type.as(MemberTypeSyntax.self), qualified.name.text == "MemberID",
                  let module = qualified.baseType.as(IdentifierTypeSyntax.self),
                  module.name.text == "SwiftTLA", module.genericArgumentClause == nil {
            arguments = qualified.genericArgumentClause
        } else {
            return nil
        }
        guard let arguments, arguments.arguments.count == 1,
              case .type(let model)? = arguments.arguments.first?.argument else { return nil }
        return model
    }

    /// The machine's action payload and the argument label at a Swift call
    /// are distinct. An unlabeled input still has a named payload.
    package struct InputParameter: Sendable {
        package let label: String
        package let name: String
        package let callLabel: String?
        package private(set) var syntax: FunctionParameterSyntax
        package var type: TypeSyntax { syntax.type }
        package var isMemberID: Bool { Gate.memberIDArgument(in: type) != nil }
        var mark: AttributeSyntax? { syntax.attributes.first?.as(AttributeSyntax.self) }
        package var domain: ExprSyntax? { mark?.argumentList?.first?.expression }

        static func payloadLabel(_ parameter: FunctionParameterSyntax) -> TokenSyntax {
            parameter.firstName.tokenKind == .wildcard ? parameter.secondName ?? parameter.firstName : parameter.firstName
        }

        init(_ parameter: FunctionParameterSyntax, process: Bool) throws(HeaderError) {
            syntax = parameter
            name = (parameter.secondName ?? parameter.firstName).text
            callLabel = parameter.firstName.tokenKind == .wildcard ? nil : parameter.firstName.text
            label = process ? "process" : Self.payloadLabel(parameter).text
            guard parameter.defaultValue == nil, parameter.ellipsis == nil, name != "_" else {
                throw HeaderError(message: "Name each parameter, with no default value.", source: parameter)
            }
            guard !parameter.attributes.isEmpty else { return }
            guard parameter.attributes.count == 1, let mark,
                  [Vocabulary.domain, "SwiftTLA.In"].contains(mark.attributeName.trimmedDescription),
                  let arguments = mark.argumentList, arguments.count == 1, arguments.first?.label == nil else {
                throw HeaderError(message: "A parameter takes one attribute: its domain, `@In(values)`.", source: parameter.attributes)
            }
        }

        func bound(to parameter: FunctionParameterSyntax) -> Self {
            var copy = self
            copy.syntax = parameter
            return copy
        }
    }

    /// The gate folds operators and the Swift writer blanks plain `try` and
    /// `throws`. Both retain the method's byte offset relative to its model.
    struct Inputs: Sendable {
        var actions: [Int: ActionHeader] = [:]
        var otherParameters: [Int: [InputParameter]] = [:]
        private var steps: Set<String> = []

        /// The process that awaits each step, by the step's name.
        private var owners: [String: Int] = [:]

        func declaresOperation(_ name: String) -> Bool {
            steps.contains(name) || actions.values.contains { $0.name.unescapedSwift == name }
        }

        /// A grouped step selects the process instance. Its method arguments
        /// are supplied by the process and are never external inputs.
        func participant(of name: String) -> InputParameter? {
            if steps.contains(name), let process = owners[name] { return otherParameters[process]?.first }
            return actions.values.first { $0.name.unescapedSwift == name }?.parameters.first
        }

        static func key(_ method: FunctionDeclSyntax, in model: StructDeclSyntax) -> Int {
            method.name.positionAfterSkippingLeadingTrivia.utf8Offset - model.position.utf8Offset
        }

        mutating func assign(steps names: Set<String>, to process: FunctionDeclSyntax, in model: StructDeclSyntax) {
            let key = Self.key(process, in: model)
            for name in names { owners[Name.unescaped(name)] = key }
        }

        mutating func record(_ method: FunctionDeclSyntax, in model: StructDeclSyntax) throws(HeaderError) {
            if method.attributes.has(Vocabulary.step) { steps.insert(Name.unescaped(method.name.text)) }
            let process = method.attributes.has(Vocabulary.process)
            let mark = method.attributes.attribute(Vocabulary.action)
            guard process || mark != nil || method.attributes.has(Vocabulary.temporal)
                || method.attributes.has(Vocabulary.fairness) || method.attributes.has(Vocabulary.actionConstraint) else { return }
            let key = Self.key(method, in: model)
            var inputs: [InputParameter] = []
            for parameter in method.signature.parameterClause.parameters {
                inputs.append(try InputParameter(parameter, process: process))
            }
            if let mark {
                let header = try ActionHeader(method, mark: mark, parameters: inputs, in: model)
                let name = header.name.unescapedSwift
                guard !actions.values.contains(where: { $0.name.unescapedSwift == name }) else {
                    throw HeaderError(message: "Two actions are named `\(name)`. Give each action its own Swift name: "
                        + "enabledness, fairness and output reads select an action by it.", source: method.name)
                }
                let formal = header.name.tla ?? name
                guard !actions.values.contains(where: { ($0.name.tla ?? $0.name.unescapedSwift) == formal }) else {
                    throw HeaderError(.sharedFormalName(formal, kind: "action"), source: method.name)
                }
                actions[key] = header
            } else {
                otherParameters[key] = inputs
            }
        }
    }

    /// A property of this model, as written in a domain or fairness projection.
    package static func modelPropertyName(in expression: ExprSyntax, model: String?) -> TokenSyntax? {
        guard let path = expression.as(KeyPathExprSyntax.self), path.components.count == 1,
              path.root == nil || path.root?.trimmedDescription == "Self" || path.root?.trimmedDescription == model,
              let property = path.components.first?.component.as(KeyPathPropertyComponentSyntax.self) else { return nil }
        return property.declName.baseName.trimmed
    }
}

extension Gate.ModelHeader {
    /// An imported specialization may need access to these private methods.
    /// This is a declaration surface only. The client plan selects the calls.
    package func steps(in model: StructDeclSyntax) -> [FunctionDeclSyntax] {
        model.memberBlock.members.compactMap { item in
            guard let method = item.decl.as(FunctionDeclSyntax.self), method.attributes.has(Vocabulary.step) else { return nil }
            return method
        }
    }

    /// The open Swift declaration can issue a holder-only refusal only for
    /// an unmarked, bare payload parameter. The checked alias and its public
    /// root must agree on exactly which parameters have this restriction.
    package func payloadArgument(_ parameter: Gate.InputParameter) -> String? {
        guard modelParameters.isEmpty, parameter.domain == nil else { return nil }
        let name = parameter.type.trimmedDescription
        return valueParameters.contains(name) ? name : nil
    }

    /// Match each checked holder-only argument against the unbound input
    /// that carries the refusal into the client. A specialization must not
    /// silently omit an unbounded concrete input from a standalone check.
    func hasPayloadRefusal(for model: SwiftTLACheckedModel.Model) -> Bool {
        guard !valueParameters.isEmpty, modelParameters.isEmpty else { return false }
        for input in model.actions where input.parameters.contains(where: { $0.domain == .sentByHolder }) {
            guard let action = inputs.actions.values.first(where: { $0.name == input.name }),
                  action.parameters.count == input.parameters.count else { return false }
            for (argument, formal) in zip(input.parameters, action.parameters) where argument.domain == .sentByHolder {
                guard payloadArgument(formal) != nil else { return false }
            }
        }
        return true
    }

    package func action(of method: FunctionDeclSyntax, in model: StructDeclSyntax) -> Gate.ActionHeader? {
        inputs.actions[Gate.Inputs.key(method, in: model)]?.bound(to: method)
    }

    package func parameters(of method: FunctionDeclSyntax, in model: StructDeclSyntax) -> [Gate.InputParameter] {
        let key = Gate.Inputs.key(method, in: model)
        guard let inputs = inputs.otherParameters[key] ?? inputs.actions[key]?.parameters else { return [] }
        return zip(inputs, method.signature.parameterClause.parameters).map { $0.bound(to: $1) }
    }
}
