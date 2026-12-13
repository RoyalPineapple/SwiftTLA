# Compiler entry points

The attached macro and `CompiledModel` both pass a model declaration through
`TLASpecVerifier.verifiedModel` and use the resulting `CompiledProgram`.
Give them the same declaration, linked Swift metatypes, and configuration
when comparing their output. The runtime result-builder value has its own
consumers and can carry different information about Swift syntax and links.

| Entry point | Inputs and consumers | Comparison boundary |
|---|---|---|
| `@TLAModel` and plugins declared with `@TLAModelPlugin` | `ModelExpansion` reads the attached declaration. The plugin supplies linked metatypes. `SwiftNativeCompiler.members` generates the action visitor, machine, dispatch and checking entry points. | Use the generated configuration's compilation identity and run the installed machine. Source locations come from the macro context. |
| `CompiledModel(declaration:)`, `source:declarationNamed:` and `contentsOf:declarationNamed:` | Source tools, corpus exports, validation programs and formal test probes use these initializers. The caller supplies linked metatypes, and `CompiledModel` selects a declaration within the source it receives. | Typed configurations and validation scenarios are bound to their compilation. Passing a `TLAStateProjection` is explicit rebinding. File names and source text are inputs to source attribution. |
| `swifttla-generate` | Uses `MacroExpansionHost` and the model expansion code for the checked-in engine Swift. | Generated member tokens agree across hosts given the same source and file identity. The driver also writes members from the additional macro roles. |
| `#spec` expression expansion and runtime `TLASpec` construction | `SpecExpressionExpansion` returns a builder value. Its paired form evaluates both child models' `spec` values for the pair builder. Standalone formal fixtures also compile manually built `TLASpec` values. | The runtime result is a model value, with no reconstruction of the enclosing Swift declaration, source offsets or plugin links. Tests compare common behavior on matched inputs, including the paired builder's actions and wires. |

| Behavior | Contract and checked cases |
|---|---|
| Linked declarations and ownership | `LibraryDeclarationTests` and `SharedDeclarationTests` cover selected links, repeated links, ambiguous links and local shadowing. The configured library fixture compares the typed macro client with the source compiler and refuses a configuration from a different compilation of the model. |
| Names and captured values | `NativeTypeDiagnosticTests` checks cyclic aliases and captured bindings in mutually recursive local operators. `OrderedStepTests` checks that an ordinary `let` retains its value across a later write and local shadowing. `LocalOperatorTests` follows a captured definition through compilation, formal rendering and the generated machine. |
| Authored callbacks | A helper can take a closure from values to a value. The resolver specializes the call and identifies each capture by its declaration and its path through forwarded callbacks. `OperatorParameterExportTests` checks the forwarded call, a state-reading capture and its overflow operands, and a linked library's formal operator parameters. Formal output keeps the authored operator parameter when it can represent the matched calls and captures. Other supported cases use specialized definitions. Operator-valued callback parameters and recursion through a callback are outside the supported forms. `RecursiveHelperContractTests` exercises the recursion diagnostic. |
| Source attribution and runtime builders | `GeneratorDriverAgreementTests` and `SourceLayoutIndependentOutputTests` cover input file attribution and output stability. `PairedSpecificationTests` exercises the runtime builder used by the paired form. The runtime builder cannot supply the source or linkage evidence for an authored callback. |
