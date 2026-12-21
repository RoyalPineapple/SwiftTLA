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

    /// The module name and placement of transition marks are knowable even
    /// when a sibling type prevents the macro from reading the body.
    package static func modelHeader(
        _ model: StructDeclSyntax, names: Set<String> = builtInModels
    ) throws(HeaderError) -> Name {
        if let argument = modelAttribute(in: model, names: names)?.argumentList?.first(where: { $0.label?.text == "named" }) {
            throw HeaderError(message: "Write `@TLAName(\"Name\") @TLAModel` to give the module another TLA+ name.", source: Syntax(argument))
        }
        let nonMethods = model.memberBlock.members.compactMap { member -> AttributeListSyntax? in
            guard !member.decl.is(FunctionDeclSyntax.self) else { return nil }
            return member.decl.asProtocol(WithAttributesSyntax.self)?.attributes
        }
        for attributes in [model.attributes] + nonMethods {
            for entry in attributes {
                guard let attribute = entry.as(AttributeSyntax.self), let name = attributeName(attribute),
                      [Vocabulary.action, Vocabulary.process, Vocabulary.step].contains(name) else { continue }
                throw HeaderError(message: "Put @\(name) on an instance method of a @TLAModel struct.", source: Syntax(attribute))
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
}
