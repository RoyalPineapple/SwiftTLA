import SwiftSyntax
import SwiftTLACompilerSupport
import SwiftTLAGateCore

/// An `@Action` may be written as a throwing method that marks `#when` and `#oneOf` with `try`:
///
///     @Action mutating func begin() throws {
///         try #when(seats > 0)
///         let buyer = try #oneOf(buyers)
///     }
///
/// The same holds for every other method of the model: a turn, a helper, or a process function written
/// `async throws` that awaits its turns with `try await`.
///
/// `try` and `throws` say how Swift leaves the method. They add nothing to the step's formal meaning, so the model
/// is read without them. Each removed word leaves blank space of its own length, which keeps every source offset,
/// and `original(of:)` gives the authored node for a location that the compiler reports.
///
/// The model words are macros: `#when(c)`, `#oneOf(s)`, `#anyOf(s)` and `#choose(from: s) { test }`. The model is
/// read with each word as a call whose callee is named `#when`, `#oneOf`, `#anyOf` or `#choose`, with the same text
/// at the same offsets. No Swift declaration can take such a name, so a word cannot be mistaken for the author's own.
struct ThrowingActionSyntax<Declaration: DeclGroupSyntax> {
    /// The declaration with every plain `try` and `throws` of its methods blanked.
    let declaration: Declaration
    /// The names of the methods written with `throws` or awaited with `try`.
    let throwingMethods: Set<String>
    private let authored: Declaration

    /// `nil` when no method of `authored` is written with `throws` or `try`.
    init?(_ authored: Declaration) {
        // A model may hold other models as nested types, so the methods of every nested type count.
        let collector = Methods(viewMode: .sourceAccurate)
        collector.walk(authored.memberBlock)
        let methods = collector.found
        let blanking = Blanking(methods: methods)
        let words = ModelWordCalls(viewMode: .sourceAccurate)
        let root = words.rewrite(blanking.rewrite(authored.root))
        guard blanking.changed || words.changed,
              let declaration = Self.node(in: root, matching: Syntax(authored))?.as(Declaration.self) else { return nil }
        self.declaration = declaration
        self.authored = authored
        throwingMethods = blanking.throwing
    }

    /// The authored node that `node` of `declaration` was read from.
    func original(of node: Syntax) -> Syntax {
        Self.node(in: authored.root, matching: node) ?? node
    }

    /// Whether `function` has no effects or is exactly `throws`: no `async`, no thrown type and no `rethrows`.
    static func hasPlainEffects(_ function: FunctionDeclSyntax) -> Bool {
        guard let effects = function.signature.effectSpecifiers else { return true }
        return effects.tokens(viewMode: .sourceAccurate).map(\.text) == ["throws"]
    }

    /// Apply the same lexical normalization to a synchronous region supplied by Gate.
    static func normalizedRegion(_ method: FunctionDeclSyntax) -> FunctionDeclSyntax {
        let blanking = Blanking(methods: [method.id])
        let words = ModelWordCalls(viewMode: .sourceAccurate)
        return words.rewrite(blanking.rewrite(method)).as(FunctionDeclSyntax.self) ?? method
    }

    /// The node of `root` with the kind and the trimmed source range of `target`, which belongs to another tree
    /// with the same offsets. A node that began with `try` in one tree begins after it in the other, so words
    /// `try` before the start of `target` are part of the match.
    private static func node(in root: Syntax, matching target: Syntax) -> Syntax? {
        let start = target.positionAfterSkippingLeadingTrivia, end = target.endPositionBeforeTrailingTrivia
        var candidate = root.token(at: start).map(Syntax.init)
        while let current = candidate, current.endPositionBeforeTrailingTrivia <= end {
            // A model word is read as a call of the same text.
            let sameKind = current.kind == target.kind || current.kind == .macroExpansionExpr && target.kind == .functionCallExpr
            if sameKind, current.endPositionBeforeTrailingTrivia == end,
               current.tokens(viewMode: .sourceAccurate).prefix(while: { $0.positionAfterSkippingLeadingTrivia < start })
                   .allSatisfy({ $0.tokenKind == .keyword(.try) }) {
                return current
            }
            candidate = current.parent
        }
        return nil
    }

    /// The methods that are members of the declaration or of a type nested in it. A function inside a method is not one.
    private final class Methods: SyntaxVisitor {
        private(set) var found: Set<SyntaxIdentifier> = []

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
            if node.parent?.is(MemberBlockItemSyntax.self) == true { found.insert(node.id) }
            return .skipChildren
        }
    }

    private final class Blanking: SyntaxRewriter {
        private let methods: Set<SyntaxIdentifier>
        private var insideMethod = false
        private(set) var changed = false
        private(set) var throwing: Set<String> = []

        init(methods: Set<SyntaxIdentifier>) {
            self.methods = methods
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: FunctionDeclSyntax) -> DeclSyntax {
            guard methods.contains(node.id) else { return DeclSyntax(node) }
            insideMethod = true
            defer { insideMethod = false }
            guard var function = super.visit(node).as(FunctionDeclSyntax.self) else { return DeclSyntax(node) }
            // A thrown type or `rethrows` is not the plain word, so it stays for the reader to refuse. An action
            // constraint is a predicate and must not throw, so its `throws` also stays for the reader to refuse.
            let isActionConstraint = node.attributes.contains {
                $0.as(AttributeSyntax.self).flatMap(SourceDeclarationTypes.attributeName) == "ActionConstraint"
            }
            guard !isActionConstraint, var effects = function.signature.effectSpecifiers, let thrown = effects.throwsClause, thrown.type == nil,
                  thrown.throwsSpecifier.tokenKind == .keyword(.throws) else { return DeclSyntax(function) }
            throwing.insert(node.name.text)
            let space = Self.blank(thrown.description)
            effects.throwsClause = nil
            if var asynchronous = effects.asyncSpecifier {
                asynchronous.trailingTrivia += space
                effects.asyncSpecifier = asynchronous
                function.signature.effectSpecifiers = effects
            } else if var result = function.signature.returnClause {
                result.leadingTrivia = space + result.leadingTrivia
                function.signature.effectSpecifiers = nil
                function.signature.returnClause = result
            } else if var body = function.body {
                body.leadingTrivia = space + body.leadingTrivia
                function.signature.effectSpecifiers = nil
                function.body = body
            } else {
                return DeclSyntax(function)
            }
            changed = true
            return DeclSyntax(function)
        }

        override func visit(_ node: TryExprSyntax) -> ExprSyntax {
            guard insideMethod, node.questionOrExclamationMark == nil else { return super.visit(node) }
            // The async overload a procedure awaits must accept the author's
            // `try await` even if the underlying synchronous method cannot throw.
            if let invocation = Gate.AwaitedCall(node.expression) {
                throwing.insert(invocation.reference.baseName.text)
            }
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
