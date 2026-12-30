import SwiftSyntax
import SwiftTLACheckedModel

extension Gate {
    /// The target and the member macro must agree on which constructors
    /// need a typed projection, including scalar expressions such as limit + 1.
    package enum ConfigurationValue {
        case field(String)
        case literal(String)
        case projected(ExprSyntax)

        package init(_ expression: ExprSyntax) {
            if let name = expression.as(DeclReferenceExprSyntax.self), name.argumentNames == nil {
                self = .field(Name.unescaped(name.baseName.text))
            } else if let access = expression.as(MemberAccessExprSyntax.self),
                      access.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
                self = .field(Name.unescaped(access.declName.baseName.text))
            } else if Self.isLiteral(expression) {
                self = .literal(expression.trimmedDescription)
            } else {
                self = .projected(expression)
            }
        }

        package var needsProjection: Bool {
            if case .projected = self { return true }
            return false
        }

        private static func isLiteral(_ expression: ExprSyntax) -> Bool {
            if expression.is(IntegerLiteralExprSyntax.self) || expression.is(BooleanLiteralExprSyntax.self) { return true }
            if let text = expression.as(StringLiteralExprSyntax.self) {
                return text.segments.allSatisfy { $0.is(StringSegmentSyntax.self) }
            }
            if let negative = expression.as(PrefixOperatorExprSyntax.self), negative.operator.text == "-" {
                return negative.expression.is(IntegerLiteralExprSyntax.self)
            }
            if let array = expression.as(ArrayExprSyntax.self) {
                return array.elements.allSatisfy { isLiteral($0.expression) }
            }
            return false
        }
    }

    /// Each leaf comes from the same argument that supplied this setting during the bound read.
    struct MemberSettings: Sendable {
        let role: String
        let type: String
        let fields: Set<String>
        var leaves: [(path: [String], value: String)] = []

        private func arguments(under prefix: [String]) -> String {
            var groups: [String] = []
            var direct: [String] = []
            for (path, value) in leaves where path.starts(with: prefix) && path.count > prefix.count {
                let name = path[prefix.count]
                if path.count == prefix.count + 1 {
                    direct.append("\(name): \(value)")
                } else if !groups.contains(name) {
                    groups.append(name)
                }
            }
            return (direct + groups.map { "\($0): .init(\(arguments(under: prefix + [$0])))" }).joined(separator: ", ")
        }

        func function(_ name: String, owner: String) -> String {
            let input = fields.isEmpty ? "SwiftTLA.EmptyModelConfiguration" : owner + ".Configuration"
            return "nonisolated func \(name)(_ _configuration: \(input)) throws -> \(type).Configuration { "
                + ".init(\(arguments(under: []))) }"
        }
    }

    /// Keep Swift's argument labels and contextual type inference. Bind only references to the selected receiver.
    package static func boundValue(_ expression: ExprSyntax, fields: Set<String>, reading configuration: String) -> String {
        ReceiverReads(fields, configuration).rewrite(expression).trimmedDescription
    }
}

private final class ReceiverReads: SyntaxRewriter {
    private var fields: Set<String>
    let configuration: String

    init(_ fields: Set<String>, _ configuration: String) {
        self.fields = fields
        self.configuration = configuration
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClosureExprSyntax) -> ExprSyntax {
        let outer = fields
        defer { fields = outer }
        switch node.signature?.parameterClause {
        case .simpleInput(let parameters)?: fields.subtract(parameters.map { Name.unescaped($0.name.text) })
        case .parameterClause(let clause)?:
            fields.subtract(clause.parameters.map { Name.unescaped(($0.secondName ?? $0.firstName).text) })
        default: break
        }
        return super.visit(node)
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> ExprSyntax {
        let field = Name.unescaped(node.baseName.text)
        if let access = node.parent?.as(MemberAccessExprSyntax.self), access.declName.id == node.id {
            return ExprSyntax(node)
        }
        if node.baseName.tokenKind == .keyword(.self) {
            return ExprSyntax(node.with(\.baseName, .identifier(configuration)).with(\.trailingTrivia, node.trailingTrivia))
        }
        guard fields.contains(field) else { return ExprSyntax(node) }
        return ExprSyntax(MemberAccessExprSyntax(
            base: DeclReferenceExprSyntax(baseName: .identifier(configuration, leadingTrivia: node.leadingTrivia)),
            declName: DeclReferenceExprSyntax(baseName: .identifier("`\(field)`", trailingTrivia: node.trailingTrivia))))
    }
}

extension Gate.Result {
    package func settingDeclarations(module: String) -> String {
        memberRecords.filter(\.canNameMachine).flatMap { record in
            (memberSettings[record.key] ?? []).map { settings in
                settings.function(record.settingName(module: module, member: settings.role), owner: record.name)
            }
        }.joined(separator: "\n")
    }
}
