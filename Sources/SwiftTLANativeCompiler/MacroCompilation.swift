import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

package final class MacroCompilation: Sendable {
    let branchLocations: [Int: String]
    let hasPublicActionDeclarations: Bool
    package let isParameterlessRefinementTarget: Bool
    let authoredHeader: SpecTypeHeader?
    let effectsType: String?
    let typeName: String
    let api: GeneratedMachineAPI
    package let program: CompiledProgram
    let directCopySource: DirectCopySource?
    let directCopyLexicalSource: DirectCopyLexicalSource?
    let stackSeedSource: OrderedIntStackSeedSource?
    let procedureLoopSources: [SequentialControlEvidence.ProcedureLoopSource]

    package init(typeName: String, program: CompiledProgram, hasPublicActionDeclarations: Bool = false, authoredActionNames: [String: String] = [:],
         isParameterlessRefinementTarget: Bool = false, branchLocations: [Int: String] = [:], effectsType: String? = nil, authoredHeader: SpecTypeHeader? = nil, directCopySource: DirectCopySource? = nil,
         directCopyLexicalSource: DirectCopyLexicalSource? = nil,
         stackSeedSource: OrderedIntStackSeedSource? = nil,
         procedureLoopSources: [SequentialControlEvidence.ProcedureLoopSource] = []) throws {
        self.authoredHeader = authoredHeader
        self.effectsType = effectsType
        self.isParameterlessRefinementTarget = isParameterlessRefinementTarget
        self.branchLocations = branchLocations
        self.hasPublicActionDeclarations = hasPublicActionDeclarations
        self.typeName = typeName
        self.program = program
        self.directCopySource = directCopySource
        self.directCopyLexicalSource = directCopyLexicalSource
        self.stackSeedSource = stackSeedSource
        self.procedureLoopSources = procedureLoopSources
        api = try GeneratedMachineAPI(layout: program.layout, actions: program.behavior.actions, authoredActionNames: authoredActionNames)
    }
}

/// Emits Swift through the same resolved-program visitor used by the source macro.
package enum SwiftNativeCompiler {
    package static func artifacts(for compilation: MacroCompilation)
        throws -> (ir: CompiledProgram, tla: RenderedModule, swiftMembers: [DeclSyntax]) {
        let tla = try compilation.program.renderModule()
        return (compilation.program, tla, try members(for: compilation))
    }

    package static func members(for compilation: MacroCompilation, sharedTypes: NativeTypeDeclarations? = nil) throws -> [DeclSyntax] {
        var emitter = NativeSwiftEmitter(model: compilation, sharedTypes: sharedTypes)
        if compilation.program.layout.variables.isEmpty && compilation.program.behavior.actions.isEmpty {
            return try emitter.assumptionMembers()
        }
        var members = try emitter.machineMembers()
        if compilation.isParameterlessRefinementTarget { members += try emitter.parameterlessRefinementTarget() }
        return members
    }
}
