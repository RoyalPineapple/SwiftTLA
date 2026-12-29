import SwiftTLA
import SwiftTLACompilerSupport

/// The compiler's passes, in the order they run. `Documentation/Compiler.md` draws the same pipeline.
///
///     Pass          Function                                  From                       To
///     1 Parse       ModelParser.parse                         Swift syntax               TLASpec (the AST)
///     2 Desugar     TLASpec.loweredSourceModel                TLASpec                    TLASpec, algorithms as actions
///     3 Link        ModuleLinker.resolve                      TLASpec and its imports    the module closure
///     4 Lower       DeclTable, Lowerer.lower                  linked AST                 LoweredModule (untyped IR)
///     5 TypeCheck   TypeChecker.checkProgram                  LoweredModule, Swift types CheckedIR
///     6 Specialize  Specializer.resolve                       CheckedIR                  specialized storage
///     7 Emit        SwiftEmitter                              IRProgram                  Swift
///
/// Every pass is a pure function of its input. `ModelSourceCompiler` runs pass 1 and then the two steps below;
/// `MacroCompilation` runs pass 7.
package enum Pipeline {
    /// Passes 2 to 4: from the parsed AST to untyped IR.
    package static func lower(_ ast: TLASpec) throws -> LoweredModule {
        try ast.compile()
    }

    /// Passes 5 and 6, followed by sealing the specialized result for Swift generation.
    package static func typedIR(_ lowered: LoweredModule, types: SourceTypeResolver) throws -> IRProgram {
        try typedIR(types.resolve(in: lowered))
    }

    static func typedIR(_ inputs: CompiledTypeInputs) throws -> IRProgram {
        try AuthoredSwiftSource.withCompilerStack {
            var checker = try TypeChecker(inputs: inputs)
            let checked = try checker.checkProgram()
            return try IRProgram(sealing: specialize(checked, inputs: inputs))
        }
    }
}

extension IRProgram {
    /// Existing clients that already resolved source types use the same publication boundary.
    package init(inputs: CompiledTypeInputs) throws {
        self = try Pipeline.typedIR(inputs)
    }
}
