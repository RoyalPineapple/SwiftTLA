import SwiftSyntax
import SwiftTLACompilerSupport

/// An `@Action` may be written as a throwing method that marks `require` and `oneOf` with `try`:
///
///     @Action("begin") mutating func begin() throws {
///         try require(seats > 0)
///         let buyer = try oneOf(buyers)
///     }
///
/// `try` and `throws` say how Swift leaves the method. They add nothing to the step's formal meaning, so the model
/// is read without them. Each removed word leaves blank space of its own length, which keeps every source offset,
/// and `original(of:)` gives the authored node for a location that the compiler reports.
struct ThrowingActionSyntax<Declaration: DeclGroupSyntax> {
    /// The declaration with every plain `try` and `throws` of its actions blanked.
    let declaration: Declaration
    private let authored: Declaration

    /// `nil` when no action of `authored` is written with `throws` or `try`.
    init?(_ authored: Declaration) {
        let actions = Set(authored.memberBlock.members.compactMap { member -> SyntaxIdentifier? in
            guard let function = member.decl.as(FunctionDeclSyntax.self), Self.isAction(function) else { return nil }
            return function.id
        })
        let blanking = Blanking(actions: actions)
        let root = blanking.rewrite(authored.root)
        guard blanking.changed, let declaration = Self.node(in: root, matching: Syntax(authored))?.as(Declaration.self) else { return nil }
        self.declaration = declaration
        self.authored = authored
    }

    /// The authored node that `node` of `declaration` was read from.
    func original(of node: Syntax) -> Syntax {
        Self.node(in: authored.root, matching: node) ?? node
    }

    static func isAction(_ function: FunctionDeclSyntax) -> Bool {
        function.attributes.contains { $0.as(AttributeSyntax.self).map(SourceDeclarationTypes.attributeName) == "Action" }
    }

    /// Whether `function` has no effects or is exactly `throws`: no `async`, no thrown type and no `rethrows`.
    static func hasPlainEffects(_ function: FunctionDeclSyntax) -> Bool {
        guard let effects = function.signature.effectSpecifiers else { return true }
        return effects.tokens(viewMode: .sourceAccurate).map(\.text) == ["throws"]
    }

    /// The node of `root` with the kind and the trimmed source range of `target`, which belongs to another tree
    /// with the same offsets.
    private static func node(in root: Syntax, matching target: Syntax) -> Syntax? {
        let start = target.positionAfterSkippingLeadingTrivia, end = target.endPositionBeforeTrailingTrivia
        var candidate = root.token(at: start).map(Syntax.init)
        while let current = candidate, current.positionAfterSkippingLeadingTrivia == start {
            if current.kind == target.kind, current.endPositionBeforeTrailingTrivia == end { return current }
            candidate = current.parent
        }
        return nil
    }

    private final class Blanking: SyntaxRewriter {
        private let actions: Set<SyntaxIdentifier>
        private var insideAction = false
        private(set) var changed = false

        init(actions: Set<SyntaxIdentifier>) {
            self.actions = actions
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: FunctionDeclSyntax) -> DeclSyntax {
            guard actions.contains(node.id), ThrowingActionSyntax.hasPlainEffects(node) else { return DeclSyntax(node) }
            insideAction = true
            defer { insideAction = false }
            guard var function = super.visit(node).as(FunctionDeclSyntax.self) else { return DeclSyntax(node) }
            if let effects = function.signature.effectSpecifiers, var body = function.body {
                body.leadingTrivia = Self.blank(effects.description) + body.leadingTrivia
                function.signature.effectSpecifiers = nil
                function.body = body
                changed = true
            }
            return DeclSyntax(function)
        }

        override func visit(_ node: TryExprSyntax) -> ExprSyntax {
            guard insideAction, node.questionOrExclamationMark == nil else { return super.visit(node) }
            var expression = visit(node.expression)
            expression.leadingTrivia = Self.blank(node.tryKeyword.description) + expression.leadingTrivia
            changed = true
            return expression
        }

        /// Blank space that takes the same bytes and the same lines as `text`.
        private static func blank(_ text: String) -> Trivia {
            Trivia(pieces: text.utf8.map { byte in
                switch byte {
                case UInt8(ascii: "\n"): .newlines(1)
                case UInt8(ascii: "\r"): .carriageReturns(1)
                default: .spaces(1)
                }
            })
        }
    }
}
