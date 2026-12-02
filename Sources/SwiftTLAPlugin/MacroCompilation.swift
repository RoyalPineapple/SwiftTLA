import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

package struct MacroCompilation {
    let branchLocations: [Int: String]
    let hasPublicActionDeclarations: Bool
    package let isParameterlessRefinementTarget: Bool
    let effectsType: String?
    let typeName: String
    let api: GeneratedMachineAPI
    package let program: CompiledProgram
    let directCopySource: DirectCopySource?
    let directCopyLexicalSource: DirectCopyLexicalSource?
    let stackSeedSource: OrderedIntStackSeedSource?
    let procedureLoopSources: [SequentialControlEvidence.ProcedureLoopSource]

    package init(typeName: String, program: CompiledProgram, hasPublicActionDeclarations: Bool = false, authoredActionNames: [String: String] = [:],
         isParameterlessRefinementTarget: Bool = false, branchLocations: [Int: String] = [:], effectsType: String? = nil, directCopySource: DirectCopySource? = nil,
         directCopyLexicalSource: DirectCopyLexicalSource? = nil,
         stackSeedSource: OrderedIntStackSeedSource? = nil,
         procedureLoopSources: [SequentialControlEvidence.ProcedureLoopSource] = []) throws {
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
        throws -> (tla: RenderedModule, swiftMembers: [DeclSyntax]) {
        let tla = try compilation.program.renderModule()
        var emitter = NativeSwiftEmitter(model: compilation, renderedExport: tla)
        return (tla, try emitter.members())
    }

    package static func members(for compilation: MacroCompilation)
        throws -> [DeclSyntax] {
        var emitter = NativeSwiftEmitter(model: compilation)
        return try emitter.members()
    }
}

private extension NativeSwiftEmitter {
    mutating func members() throws -> [DeclSyntax] {
        if program.layout.variables.isEmpty && program.behavior.actions.isEmpty {
            return try assumptionMembers()
        }
        var members = try machineMembers()
        if model.isParameterlessRefinementTarget {
            members += try parameterlessRefinementTarget()
        }
        return members
    }
}
