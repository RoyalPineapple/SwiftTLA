import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
@testable import UpstreamParity

/// Check additional mappings on the original source model. The same reader checks
/// the setting and field order, types and target ownership as for a written property.
func checkedMapping(
    _ model: String, in file: String, configuration: some GeneratedModelConfiguration,
    additional: [TLAStateProjection.Entry] = [], importing files: [String], properties: String
) throws -> TLAModuleBundle {
    func source(_ file: String) throws -> String {
        try String(contentsOf: testSourceFile(file), encoding: .utf8)
    }
    let text = try source(file)
    let parsed = Parser.parse(source: text)
    let original = try #require(parsed.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first { $0.name.text == model })
    let extra = Parser.parse(source: "struct Added {\n" + properties + "\n}")
    let members = try #require(extra.statements.first?.item.as(StructDeclSyntax.self)?.memberBlock.members)
    var declaration = original
    declaration.memberBlock.members.append(contentsOf: members)
    let changed = text.replacingOccurrences(of: original.description, with: declaration.description)
    let inputs = try [(file, changed)] + files.map { ($0, try source($0)) }
    let result = Gate.check(sources: inputs)
    try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
    let checked = try #require(result.declarations.first { $0.record.name == model }).model
    let parameters = try TLAStateProjection(validating: configuration.formalParameters().entries + additional)
    let exported = try checked.configured(with: parameters).exported()
    return try exported.comparisonBundle(checking: Set(exported.checks.claims.keys), checkDeadlock: false)
}
