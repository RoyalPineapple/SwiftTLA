import SwiftTLA
import typealias SwiftTLACheckedModel.FieldID
import struct SwiftTLACheckedModel.Model
import struct SwiftTLACheckedModel.Name
import struct SwiftTLAExport.FormalNames

/// The TLA+ names the machine writes: projection tokens, configuration tokens, action calls and claim names. Each comes
/// from the export's naming (`FormalNames`), so the machine and the exported module that TLC checks agree.
extension MacroCompilation {
    /// The exported name of checked field `field`.
    package func formalName(of field: FieldID) -> String { formalNames.fields[field.index].text }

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
