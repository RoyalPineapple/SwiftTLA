import SwiftDiagnostics
import SwiftParser
import SwiftSyntax
import SwiftTLACheckedModel
import TLAPlusParser

extension Gate {
    package struct HeaderError: Error, DiagnosticMessage {
        package let message: String
        package let source: Syntax
        package var diagnosticID: MessageID { .init(domain: "SwiftTLA", id: "model-header") }
        package var severity: DiagnosticSeverity { .error }

        init(message: String, source: some SyntaxProtocol) {
            self.message = message
            self.source = Syntax(source)
        }
    }

    package struct ModelHeader: Sendable {
        package let name: Name
        package let output: OutputDeclaration?
        /// The model's processes in reading order.
        package let processes: [ProcessHeader]
        package let initializer: ModelInitializer?
        package let checks: [Int: CheckingDeclaration]
        package let refinements: [Int: RefinementDeclaration]
        let members: MemberDeclarations
        package var memberRoles: [Int: MemberRole] { members.roles }
        package var isSystem: Bool { members.isSystem }
        let inputs: Inputs
        package let nextFairness: Model.Fairness
        /// Action-only fairness is fixed by the header, even when a linked
        /// receiver is declared in another file. Groups and projections need
        /// the complete checked behavior.
        package var inputFairness: [ActionHeader]? {
            guard processes.isEmpty, checks.values.allSatisfy({ $0.fairness == nil }),
                  inputs.actions.values.allSatisfy({ $0.projection == nil }) else { return nil }
            return inputs.actions.keys.sorted().compactMap { inputs.actions[$0] }
        }
        /// A detached expansion can prove the holder contributes no fairness
        /// conditions even when it cannot read the bodies of its members.
        package var hasNoLocalFairness: Bool {
            nextFairness == .none && processes.isEmpty
                && inputs.actions.values.allSatisfy { $0.fairness == .none }
                && checks.values.allSatisfy { $0.fairness == nil }
        }
        package let keyParameters: [String]
    }

    /// The model's `@Outputs` enum, declared inside the model's struct.
    package struct OutputDeclaration: Sendable {
        package let name: String
        package let syntax: Syntax
        private let offset: Int

        fileprivate init(_ enumeration: EnumDeclSyntax, model: StructDeclSyntax) {
            name = enumeration.name.text
            syntax = Syntax(enumeration.name)
            offset = enumeration.name.positionAfterSkippingLeadingTrivia.utf8Offset - model.position.utf8Offset
        }

        // The macro folds a detached declaration. The module reader keeps file positions.
        func span(in declaration: StructDeclSyntax, file: String) -> SourceSpan {
            let start = declaration.position.utf8Offset + offset
            return SourceSpan(file: file, utf8: start..<(start + syntax.trimmedLength.utf8Length))
        }
    }

    /// The one `@Outputs` enum declared directly inside `model`, if any.
    package static func outputDeclaration(
        in model: StructDeclSyntax, names: Set<String> = builtInModels
    ) throws(HeaderError) -> OutputDeclaration? {
        if let argument = modelAttribute(in: model, names: names)?.argumentList?.first(where: { $0.label?.text == "outputs" }) {
            throw HeaderError(message: "Move the @Outputs enum inside the @TLAModel struct and remove outputs:.", source: argument)
        }
        var found: EnumDeclSyntax?
        for member in model.memberBlock.members {
            guard let enumeration = member.decl.as(EnumDeclSyntax.self),
                  let attribute = enumeration.attributes.attribute(Vocabulary.outputs), attribute.arguments == nil else { continue }
            if let first = found {
                throw HeaderError(message: "A model declares one @Outputs enum; `\(first.name.text)` already holds the outputs of "
                    + "`\(model.name.text)`.", source: enumeration.name)
            }
            found = enumeration
        }
        guard let found else { return nil }
        for member in model.memberBlock.members {
            let named = member.decl.asProtocol(NamedDeclSyntax.self)?.name.identifier?.name
            let bindings = member.decl.as(VariableDeclSyntax.self)?.bindings
            if named == "outputs" || bindings?.contains(where: {
                $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.identifier?.name == "outputs"
            }) == true {
                throw HeaderError(message: "A model with outputs cannot declare a member named outputs.", source: found.name)
            }
        }
        return OutputDeclaration(found, model: model)
    }

    /// The module name and placement of transition marks are knowable even
    /// when a sibling type prevents the macro from reading the body.
    package static func modelHeader(
        _ model: StructDeclSyntax, names: Set<String> = builtInModels
    ) throws(HeaderError) -> ModelHeader {
        let name = try moduleName(model, names: names)
        let output = try outputDeclaration(in: model, names: names)
        var inputs = Inputs()
        let processes = try processHeaders(in: model, inputs: &inputs)
        let checking = try checks(in: model, inputs: inputs)
        try checkServices(in: model, processes: processes, holdsMembers: !checking.members.roles.isEmpty)
        return try ModelHeader(name: name, output: output, processes: processes, initializer: checking.initializer,
            checks: checking.checks, refinements: checking.refinements, members: checking.members, inputs: inputs,
            nextFairness: modelFairness(model), keyParameters: keyParameters(model))
    }

    private static func moduleName(_ model: StructDeclSyntax, names: Set<String>) throws(HeaderError) -> Name {
        if let argument = modelAttribute(in: model, names: names)?.argumentList?.first(where: { $0.label?.text == "named" }) {
            throw HeaderError(message: "Write `@TLAName(\"Name\") @TLAModel` to give the module another TLA+ name.", source: Syntax(argument))
        }
        var nonMethods = [model.attributes]
        for member in model.memberBlock.members {
            guard let attributes = member.decl.asProtocol(WithAttributesSyntax.self)?.attributes else { continue }
            for entry in attributes {
                guard let attribute = entry.as(AttributeSyntax.self), attributeName(attribute) == nil,
                      let name = attribute.attributeName.as(MemberTypeSyntax.self)?.name.identifier?.name,
                      CheckingRole(rawValue: name) != nil else { continue }
                throw HeaderError(message: "Use @\(name) or @SwiftTLAMacros.\(name).", source: attribute)
            }
            if !member.decl.is(FunctionDeclSyntax.self) { nonMethods.append(attributes) }
        }
        for attributes in nonMethods {
            for entry in attributes {
                guard let attribute = entry.as(AttributeSyntax.self), let name = attributeName(attribute),
                      [Vocabulary.action, Vocabulary.process, Vocabulary.step].contains(name) else { continue }
                let kind = name == Vocabulary.process ? "async" : "instance"
                throw HeaderError(message: "Put @\(name) on an \(kind) method of a @TLAModel struct.", source: attribute)
            }
        }
        let marks = model.attributes.compactMap { $0.as(AttributeSyntax.self) }.filter { attributeName($0) == Vocabulary.rename }
        guard let mark = marks.first else { return Name(model.name.text) }
        guard marks.count == 1, let arguments = mark.argumentList, arguments.count == 1,
              let argument = arguments.first, argument.label == nil,
              let name = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              validModuleName(name) else {
            throw HeaderError(message: "Give the model one TLA+ module name with one `@TLAName(\"Name\")`: "
                + "a string literal that is a valid TLA+ module name.", source: Syntax(mark))
        }
        return Name(model.name.text, tla: name)
    }

    package static func validModuleName(_ name: String) -> Bool {
        let header = TLAPlusParser.Parser.parse(source: "---- MODULE \(name) ----\n====\n")
        return !header.hasError && header.module.header.name.text == name
    }

    /// A report label may appear alongside a formal name in either order. Only
    /// the formal name participates in TLA+ declarations and check selection.
    package static func spellings(
        _ attributes: AttributeListSyntax, acceptsLabel: Bool
    ) throws(HeaderError) -> (formal: String?, label: String?) {
        var formal: String?
        var label: String?
        for attribute in attributes {
            guard let mark = attribute.as(AttributeSyntax.self), attributeName(mark) == Vocabulary.rename else { continue }
            let argument = mark.argumentList?.first
            let text = argument?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
            if argument?.label?.text == "label" {
                guard acceptsLabel else { throw HeaderError(message: "A display label belongs on a property.", source: mark) }
                guard label == nil, mark.argumentList?.count == 1, let text, !text.isEmpty else {
                    throw HeaderError(message: "A property label requires one nonempty string literal without interpolation.", source: mark)
                }
                label = text
            } else {
                guard formal == nil, argument?.label == nil, mark.argumentList?.count == 1, let text, !text.isEmpty else {
                    throw HeaderError(message: "Give one formal name with one @TLAName(\"Name\").", source: mark)
                }
                formal = text
            }
        }
        return (formal, label)
    }
}
