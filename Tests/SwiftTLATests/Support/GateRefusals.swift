import SwiftDiagnostics
import SwiftParser
import SwiftSyntax
import SwiftTLAGateCore
import Testing

/// A refusal the gate reports for a model: which rule, at which authored line. Tests compare these, not the words.
struct GateRefusal: Equatable, CustomStringConvertible {
    let rule: GateRule
    let line: Int

    init(_ rule: GateRule, line: Int) {
        self.rule = rule
        self.line = line
    }

    var description: String { "\(rule) at line \(line)" }
}

/// The refusals the gate reports for the first `@TLAModel` struct in `source`, in the order it reports them.
/// Lines count from 1 at the first line of `source`. `shared` holds other files of the same target.
func gateRefusals(in source: String, shared: [String] = []) throws -> [GateRefusal] {
    let file = Parser.parse(source: source)
    let model = try #require(file.statements.lazy.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
    let checked = Gate.check(declaration: model, shared: Gate.declarations(shared))
    let lines = SourceLocationConverter(fileName: "Model.swift", tree: file)
    return try checked.diagnostics.map { diagnostic in
        let id = diagnostic.diagMessage.diagnosticID.id
        let rule = try #require(GateRule(rawValue: id), "The gate reported an id no rule has: \(id)")
        return GateRefusal(rule, line: diagnostic.location(converter: lines).line)
    }
}
