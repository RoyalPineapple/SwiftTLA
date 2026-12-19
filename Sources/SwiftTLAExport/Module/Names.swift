import SwiftTLACheckedModel

/// The TLA+ identifier of every declaration in one module. This is the only place a name for
/// the output is decided, and the only source of `TLAName` values in the export.
struct Names {
    let module: TLAName
    let constants: [TLAName]
    let fields: [TLAName]
    let locals: [TLAName]
    let actions: [TLAName]
    let parameters: [[TLAName]]
    let claims: [TLAName]
    /// `<action>_defined` and `<claim>_defined`: the invariant that the action or claim runs
    /// without a Swift trap. Used only where a trap is possible.
    let actionsDefined: [TLAName]
    let claimsDefined: [TLAName]

    // Names the export defines itself. An authored name always survives unchanged; when one
    // of these is taken by the author (a port's own `TypeOK`, say), the export's moves aside.
    let initial: TLAName
    let next: TLAName
    let specification: TLAName
    let variables: TLAName
    let typeInvariant: TLAName
    /// The position variable in `{xs[i] : i \in DOMAIN xs}`.
    let position: TLAName

    init(_ model: Model) throws(ExportDefect) {
        func name(_ name: Name) throws(ExportDefect) -> TLAName {
            let text = name.tla ?? name.swift
            guard let checked = TLAName(text) else { throw ExportDefect("`\(text)` is not a TLA+ identifier") }
            return checked
        }
        func names(_ list: [Name]) throws(ExportDefect) -> [TLAName] {
            var result: [TLAName] = []
            for item in list { result.append(try name(item)) }
            return result
        }
        module = try name(model.name)
        constants = try names(model.constants.map(\.name))
        fields = try names(model.fields.map(\.name))
        locals = try names(model.locals.map(\.name))
        actions = try names(model.actions.map(\.name))
        var perAction: [[TLAName]] = []
        for action in model.actions { perAction.append(try names(action.parameters.map(\.name))) }
        parameters = perAction
        claims = try names(model.claims.map(\.name))
        actionsDefined = actions.map { TLAName($0.text + "_defined")! }
        claimsDefined = claims.map { TLAName($0.text + "_defined")! }
        var authored: [TLAName] = []
        for list in [Prelude.names, constants, fields, actions, claims, actionsDefined, claimsDefined] { authored += list }
        guard Set(authored).count == authored.count else { throw ExportDefect("two declarations share a TLA+ name") }
        var taken = Set((authored + locals + perAction.flatMap { $0 }).map(\.text))
        func own(_ wanted: String) -> TLAName {
            var name = wanted
            var suffix = 2
            while taken.contains(name) {
                name = "\(wanted)\(suffix)"
                suffix += 1
            }
            taken.insert(name)
            return TLAName(name)!
        }
        initial = own("Init")
        next = own("Next")
        specification = own("Spec")
        variables = own("vars")
        typeInvariant = own("TypeOK")
        position = own("i")
    }
}

/// The export met a model it cannot write. The gate accepts only what the export writes, so this
/// is a defect in the gate or the export, never a message for an author.
public struct ExportDefect: Error, Equatable, CustomStringConvertible {
    public let description: String
    init(_ description: String) { self.description = description }
}
