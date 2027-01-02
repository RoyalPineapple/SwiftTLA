import SwiftDiagnostics
import SwiftParser
import SwiftSyntax
import SwiftTLAGateCore
import Testing

/// A refusal the gate reports for a model: which rule, at which authored line. Tests compare these, not the words.
struct GateRefusal: Equatable, Sendable, CustomStringConvertible {
    let rule: GateRule
    let line: Int

    init(_ rule: GateRule, line: Int) {
        self.rule = rule
        self.line = line
    }

    var description: String { "\(rule) at line \(line)" }
}

/// The refusals the gate reports for the first `@TLAModel` struct in `source`, in the order it reports them.
/// Lines count from 1 at the first line of `source`. `shared` holds other files of the same target. Refusals a sibling
/// file could resolve come last.
func gateRefusals(in source: String, shared: [String] = []) throws -> [GateRefusal] {
    let file = Parser.parse(source: source)
    let model = try #require(file.statements.lazy.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
    let checked = Gate.check(declaration: model, shared: Gate.declarations(shared))
    let lines = SourceLocationConverter(fileName: "Model.swift", tree: file)
    // A refusal a sibling file might resolve is still a refusal when the model is read alone.
    // `unresolved` lists every refusal of the read, the definite ones too.
    let rest = checked.unresolved.filter { issue in
        !checked.diagnostics.contains { $0.position == issue.position && $0.message == issue.message }
    }
    return try (checked.diagnostics + rest).map { diagnostic in
        let id = diagnostic.diagMessage.diagnosticID
        let rule = try #require(GateRule.allCases.first { $0.messageID == id }, "The gate reported an id no rule has: \(id)")
        return GateRefusal(rule, line: diagnostic.location(converter: lines).line)
    }
}

extension GateRule {
    /// The id the macro reports this rule under.
    var messageID: MessageID { MessageID(domain: "SwiftTLA", id: rawValue) }
}

/// The refusals the whole-target gate reports for `source` read as one file, the check the build plugin runs.
func targetRefusals(in source: String) -> [GateRefusal] {
    Gate.check(source: source, file: "Model.swift").diagnostics.map { GateRefusal($0.rule, line: $0.line) }
}
