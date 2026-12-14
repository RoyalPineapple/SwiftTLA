import SwiftTLA

/// The compiler's passes, in the order they run. `Documentation/Compiler.md` draws the same pipeline.
///
///     Pass          Function                                  From                       To
///     1 Parse       ModelParser.parse                         Swift syntax               TLASpec (the AST)
///     2 Desugar     TLASpec.loweredSourceModel                TLASpec                    TLASpec, algorithms as actions
///     3 Link        ModuleLinker.resolve                      TLASpec and its imports    the module closure
///     4 Lower       DeclTable, Lowerer.lower                  linked AST                 LoweredModule (untyped IR)
///     5 TypeCheck   TypeChecker.checkProgram                  LoweredModule, Swift types IR with result types
///     6 Specialize  Specializer.resolve                       checked IR                 IRProgram (typed IR)
///     7 Emit        SwiftEmitter, TLAEmitter, PlusCalEmitter  IRProgram                  Swift, TLA+, PlusCal, TLC .cfg
///
/// Every pass is a pure function of its input. `ModelSourceCompiler` runs pass 1 and then the two steps below;
/// `MacroCompilation` and `LoweredModule`'s rendering run pass 7.
package enum Pipeline {
    /// Passes 2 to 4: from the parsed AST to untyped IR.
    package static func lower(_ ast: TLASpec) throws -> LoweredModule {
        try ast.compile()
    }

    /// Passes 5 and 6: from untyped IR and the Swift types the author declared to typed IR.
    package static func typedIR(_ lowered: LoweredModule, types: SourceTypeResolver) throws -> IRProgram {
        try IRProgram(inputs: types.resolve(in: lowered))
    }
}
