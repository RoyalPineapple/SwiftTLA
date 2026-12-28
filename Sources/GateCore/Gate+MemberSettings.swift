import SwiftSyntax
import SwiftTLACheckedModel

extension Gate {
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
            return "nonisolated static func \(name)(_ _configuration: \(input)) throws -> \(type).Configuration { "
                + ".init(\(arguments(under: []))) }"
        }
    }

    /// Keep Swift's argument labels and contextual type inference. Rebind only reads of the parent's settings.
    package static func settingValue(_ expression: ExprSyntax, fields: Set<String>, reading configuration: String) -> String {
        SettingReads(fields, configuration).rewrite(expression).trimmedDescription
    }
}

private final class SettingReads: SyntaxRewriter {
    let fields: Set<String>
    let configuration: String

    init(_ fields: Set<String>, _ configuration: String) {
        self.fields = fields
        self.configuration = configuration
        super.init(viewMode: .sourceAccurate)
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
