import SwiftTLA
import typealias SwiftTLACheckedModel.FieldID
import struct SwiftTLACheckedModel.Model
import struct SwiftTLACheckedModel.Name
import struct SwiftTLAExport.FormalNames

/// The TLA+ names the machine writes: projection tokens, configuration tokens, action calls and claim names. Each comes
/// from the export's naming (`FormalNames`), so the machine and the exported module that TLC checks agree. The lowered
/// program's own renaming (`DeclTable`, `Lowerer.bindings`, `SourceActionDeclarations`) is not read for any name that
/// has an exported declaration.
extension MacroCompilation {
    /// The exported name of a layout variable. An authored stored property and the outputs field have an exported field.
    /// The process slots the lowered program adds (`pc`, the procedure stack, kept locals and parameters) are stored
    /// differently from the export's `position` and `saved` fields, and keep the lowered name until the machine stores
    /// the author's `Position` (D5).
    package func formalName(of variable: VariableID) -> String {
        let layout = program.layout.variables[variable.ordinal]
        let declaration = layout.declaration
        let field: Int?
        if declaration.origin == .source {
            field = checked.fields.firstIndex { $0.storage == .state && $0.name.unescapedSwift == declaration.name }
        } else if declaration.name == TransitionEffectCall.root {
            field = checked.fields.firstIndex { $0.storage == .effects }
        } else {
            field = nil
        }
        return field.map { formalNames.fields[$0].text } ?? layout.formalName
    }

    /// The exported name of checked field `field`.
    package func formalName(of field: FieldID) -> String { formalNames.fields[field.index].text }

    /// The exported name of a configuration parameter: the checked setting with the same Swift name.
    package func formalName(of parameter: CompiledParameterLayout) throws -> String {
        guard let index = checked.settings.firstIndex(where: { $0.name.unescapedSwift == parameter.reference.name }) else {
            throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .validation,
                path: "configuration.\(parameter.reference.name)", expected: "a setting the gate checked",
                actual: "a configuration parameter without a checked setting",
                nextSafeAction: "Report this compiler defect; no generated output is safe to use.")
        }
        return formalNames.settings[index].text
    }

    /// The exported operator of a lowered action: a process turn by its place in its process, an `@Action` by its name,
    /// and the generated end step as the export's `Terminating`.
    package func formalName(of action: CompiledAction) throws -> String {
        if action.isTermination, let terminating = formalNames.terminating { return terminating.text }
        let name = action.declaration.name
        var turns: Set<Int> = []
        for process in checked.processes {
            guard let plan = process.plan else { continue }
            for (step, turn) in zip(process.steps, plan.turns) where turn.action == name { return formalNames.actions[step].text }
            turns.formUnion(process.steps)
        }
        let actions = checked.actions
        guard let index = actions.indices.first(where: { !turns.contains($0) && authored(actions[$0].name) == name }) else {
            throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .validation, path: "actions.\(name)",
                expected: "an action the gate checked", actual: "a lowered action without a checked action",
                nextSafeAction: "Report this compiler defect; no generated output is safe to use.")
        }
        return formalNames.actions[index].text
    }

    /// The exported name of a lowered property: the checked claim, temporal claim or refinement with the same authored
    /// name. A step assertion (`__step_assert_*`, `__pcal_assert_*`) is a property only of the lowered program; the export
    /// checks it inside its action's `_defined` invariant. It keeps the lowered name until assertions leave the IR.
    package func formalName(of property: CompiledPropertyLayout) -> String {
        let name = property.declaration.name
        switch property.declaration.kind {
        case .invariant, .reachability, .temporalProperty:
            if let index = checked.temporals.firstIndex(where: { authored($0.name) == name }) { return formalNames.temporals[index].text }
            if let claim = formalName(ofClaim: name) { return claim }
        case .refinement:
            if let index = checked.refinements.firstIndex(where: { authored($0.name) == name }) { return formalNames.refinements[index].text }
        case .variable, .action:
            break
        }
        return property.formalName
    }

    /// The exported name of the checked claim (an invariant, reachability claim, constraint, action constraint or
    /// assumption) the author named `name`: its `@TLAName`, or else its Swift name.
    package func formalName(ofClaim name: String) -> String? {
        checked.claims.firstIndex { authored($0.name) == name }.map { formalNames.claims[$0].text }
    }

    private func authored(_ name: Name) -> String { name.tla ?? name.unescapedSwift }
}

extension MacroCompilation {
    /// The exported operator of one of the machine's steps: its checked action's, or `Terminating` for the end step.
    package func formalName(of action: GeneratedMachineAPI.Action) throws -> String {
        switch action.step {
        case .checked(let index): return formalNames.actions[index].text
        case .terminating:
            guard let terminating = formalNames.terminating else {
                throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .validation, path: "actions.\(action.name)",
                    expected: "a Terminating step in the export", actual: "an end step the export does not write",
                    nextSafeAction: "Report this compiler defect; no generated output is safe to use.")
            }
            return terminating.text
        }
    }
}
