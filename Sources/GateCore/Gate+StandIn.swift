import SwiftParser
import SwiftSyntax

extension Gate {
    /// `@Service(standIn: GraphAuthor.self) var model: any AuthorModel`: a service whose requests a check and the TLA+
    /// export answer with a model of the outside, the stand-in. They read the property as the member
    /// `@Owned(standIn) var model = GraphAuthor()`, and each request as a call of the stand-in's action, whose value is the
    /// reply. Swift has no such spelling, so only this reading writes it.
    /// The app's own calls still go to its gateway.
    package enum StandIn {
        /// The stand-in a `@Service` property names: `GraphAuthor` in `@Service(standIn: GraphAuthor.self)`.
        package static func type(of variable: VariableDeclSyntax) -> String? {
            guard let mark = variable.attributes.attribute(Vocabulary.service), let arguments = mark.argumentList,
                  arguments.count == 1, let argument = arguments.first, argument.label?.text == "standIn",
                  let metatype = argument.expression.as(MemberAccessExprSyntax.self),
                  metatype.declName.baseName.text == "self", let base = metatype.base?.as(DeclReferenceExprSyntax.self)
            else { return nil }
            return base.baseName.text
        }

        /// Whether an owned member is a stand-in, as this reading wrote it.
        package static func isStandIn(_ variable: VariableDeclSyntax) -> Bool {
            variable.attributes.attribute(Vocabulary.owned)?.argumentList?.first?.expression.trimmedDescription == "standIn"
        }

        /// A file with each stand-in property read as an owned member. The text keeps its length and its line breaks, so
        /// every place the gate points at is where the author wrote it.
        package static func lowered(_ source: String, _ tree: SourceFileSyntax) -> String {
            let edits = self.edits(in: tree, from: tree.position)
            return edits.isEmpty ? source : apply(edits, to: tree.description)
        }

        /// One model declaration read the same way, for the macro, which sees only the declaration.
        package static func lowered<Node: DeclSyntaxProtocol>(_ declaration: Node) -> Node {
            let edits = self.edits(in: declaration, from: declaration.position)
            guard !edits.isEmpty else { return declaration }
            var parser = Parser(apply(edits, to: declaration.description))
            return DeclSyntax.parse(from: &parser).as(Node.self) ?? declaration
        }

        private struct Edit {
            let start: Int
            let end: Int
            let text: String
        }

        private static func edits(in node: some SyntaxProtocol, from origin: AbsolutePosition) -> [Edit] {
            node.tokens(viewMode: .sourceAccurate).compactMap { token -> Edit? in
                guard token.text == "standIn", let variable = token.parent?.ancestor(VariableDeclSyntax.self),
                      variable.bindings.count == 1, let binding = variable.bindings.first,
                      let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                      let type = type(of: variable) else { return nil }
                let start = variable.positionAfterSkippingLeadingTrivia.utf8Offset - origin.utf8Offset
                let end = variable.endPositionBeforeTrailingTrivia.utf8Offset - origin.utf8Offset
                return Edit(start: start, end: end, text: "@Owned(standIn) var \(name) = \(type)()")
            }
        }

        /// Each edit's text, then spaces up to the end of what it replaces, keeping each line break.
        private static func apply(_ edits: [Edit], to text: String) -> String {
            var bytes = Array(text.utf8)
            for edit in edits.reversed() {
                let replaced = bytes[edit.start..<edit.end]
                // `@Service(standIn:G.self)var p:P` is longer than `@Owned(standIn) var p = G()`, however it is spaced.
                let written = Array(edit.text.utf8)
                let rest = replaced.dropFirst(written.count).map { $0 == UInt8(ascii: "\n") ? $0 : UInt8(ascii: " ") }
                bytes.replaceSubrange(edit.start..<edit.end, with: written + rest)
            }
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}

private extension SyntaxProtocol {
    func ancestor<T: SyntaxProtocol>(_ type: T.Type) -> T? {
        var node = Syntax(self).parent
        while let current = node {
            if let found = current.as(T.self) { return found }
            node = current.parent
        }
        return nil
    }
}
