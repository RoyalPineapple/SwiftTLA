import SwiftDiagnostics
import SwiftParser
import SwiftSyntax
import SwiftTLACheckedModel
import TLAPlusParser

extension Gate {
    package struct HeaderError: Error, DiagnosticMessage {
        package let rule: GateRule
        package let message: String
        package let source: Syntax
        package var diagnosticID: MessageID { .init(domain: "SwiftTLA", id: rule.rawValue) }
        package var severity: DiagnosticSeverity { .error }

        init(_ reason: Refusal.Reason, source: some SyntaxProtocol) {
            rule = reason.rule
            message = reason.message
            self.source = Syntax(source)
        }

        /// A refusal whose rule has no case of its own yet.
        init(message: String, source: some SyntaxProtocol) {
            self.init(.unsorted(message), source: source)
        }
    }

    package struct ModelHeader: Sendable {
        package var name: Name
        package let output: OutputDeclaration?
        /// The model's processes in reading order.
        package let processes: [ProcessHeader]
        package let initializer: ModelInitializer?
        package let checks: [Int: CheckingDeclaration]
        package let refinements: [Int: RefinementDeclaration]
        let members: MemberDeclarations
        package var memberRoles: [Int: MemberRole] { members.roles }
        package var isSystem: Bool { members.isSystem }
        package func suppliedType(at index: Int) -> IdentifierTypeSyntax? { members.supplied[index] }
        let inputs: Inputs
        package let nextFairness: Model.Fairness
        package let parameters: TypeParameters
        package var modelParameters: [String] { parameters.models }

        package func storedReceiverAssociatedTypes(in model: StructDeclSyntax) -> [String] {
            projections(in: model, includingPayloads: false)
        }

        // Payload bounds belong to their nested declaration. A concrete
        // binding also needs witnesses for those held by a supplied child.
        func projections(in model: StructDeclSyntax, includingPayloads: Bool) -> [String] {
            guard !modelParameters.isEmpty else { return [] }
            var stored: Set<String> = []
            func read(_ type: TypeSyntax) {
                for token in type.tokens(viewMode: .sourceAccurate) {
                    if let member = token.parent?.as(MemberTypeSyntax.self), member.genericArgumentClause == nil {
                        stored.insert(member.baseType.trimmedDescription + "." + member.name.text)
                    }
                }
            }
            func fields(_ items: MemberBlockItemListSyntax) {
                for property in items.compactMap(Gate.StoredProperty.init) {
                    if let type = property.binding.typeAnnotation?.type { read(type) }
                }
            }
            fields(model.memberBlock.members)
            if includingPayloads {
                let supplied = Set(members.supplied.values.flatMap { child in
                    (child.genericArgumentClause?.arguments ?? []).compactMap {
                        $0.argument.as(IdentifierTypeSyntax.self)?.name.text
                    }
                })
                for item in model.memberBlock.members {
                    if let record = item.decl.as(StructDeclSyntax.self), supplied.contains(record.name.text) {
                        fields(record.memberBlock.members)
                    }
                    if let variant = item.decl.as(EnumDeclSyntax.self), supplied.contains(variant.name.text) {
                        for cases in variant.memberBlock.members.compactMap({ $0.decl.as(EnumCaseDeclSyntax.self) }) {
                            for element in cases.elements {
                                for parameter in element.parameterClause?.parameters ?? [] { read(parameter.type) }
                            }
                        }
                    }
                }
            }
            // Swift permits only the underlying associated types in a where clause.
            return modelParameters.flatMap { name in
                ["Input", "Reply", "Output"].compactMap { role in
                    guard stored.contains(name + "." + role) else { return nil }
                    return name + (role == "Output" ? "." : ".Step") + role
                }
            }
        }
        package var keyParameters: [String] { parameters.keys }
        package var valueParameters: [String] { parameters.values }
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

    /// Swift selects the last case for a switch pattern even if its labels name an earlier overload.
    /// The output observer must be able to recover the exact event from the enum value.
    package static func checkOutputNames(in enumeration: EnumDeclSyntax) throws(HeaderError) {
        var names: Set<String> = []
        for member in enumeration.memberBlock.members {
            guard let group = member.decl.as(EnumCaseDeclSyntax.self) else { continue }
            for element in group.elements {
                let name = Name.unescaped(element.name.text)
                guard names.insert(name).inserted else {
                    throw HeaderError(message: "Give each @Outputs case a distinct name. Swift cannot match overloaded "
                        + "cases named `\(name)` by argument label.", source: element.name)
                }
            }
        }
    }

    /// The one `@Outputs` enum declared directly inside `model`, if any.
    package static func outputDeclaration(
        in model: StructDeclSyntax
    ) throws(HeaderError) -> OutputDeclaration? {
        if let argument = modelAttribute(in: model)?.argumentList?.first(where: { $0.label?.text == "outputs" }) {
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
        try checkOutputNames(in: found)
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
        _ model: StructDeclSyntax
    ) throws(HeaderError) -> ModelHeader {
        let name = try moduleName(model)
        let output = try outputDeclaration(in: model)
        var inputs = Inputs()
        let processes = try processHeaders(in: model, inputs: &inputs)
        let parameters = try typeParameters(model)
        if !parameters.models.isEmpty, let output {
            throw HeaderError(message: "A generic holder cannot declare its own @Outputs enum until its output type is bound.",
                source: output.syntax)
        }
        let checking = try checks(in: model, inputs: inputs, parameters: parameters)
        try checkServices(in: model, processes: processes, holdsMembers: !checking.members.roles.isEmpty)
        return try ModelHeader(name: name, output: output, processes: processes, initializer: checking.initializer,
            checks: checking.checks, refinements: checking.refinements, members: checking.members, inputs: inputs,
            nextFairness: modelFairness(model), parameters: parameters)
    }

    private static func moduleName(_ model: StructDeclSyntax) throws(HeaderError) -> Name {
        if let argument = modelAttribute(in: model)?.argumentList?.first(where: { $0.label?.text == "named" }) {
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
