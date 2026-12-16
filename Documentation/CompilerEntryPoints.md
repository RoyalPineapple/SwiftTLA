# Compiler entry points

The attached macro and `CompiledModel` both pass a model declaration through
`ModelSourceCompiler.verifiedModel` and use the resulting `IRProgram`.
Give them the same declaration, linked Swift metatypes, and configuration
when comparing their output. The declaration supplies typed state, configuration,
actions or process turns, and checking properties.

| Entry point | Inputs and consumers | Comparison boundary |
|---|---|---|
| `@TLAModel` and plugins declared with `@TLAModelPlugin` | `ModelExpansion` reads the attached declaration. The plugin supplies linked metatypes. `SwiftBackend.members` generates the action visitor, machine, dispatch and checking entry points. | Use the generated configuration's compilation identity and run the installed machine. Source locations come from the macro context. |
| `CompiledModel(declaration:)`, `source:declarationNamed:` and `contentsOf:declarationNamed:` | Source tools, corpus exports, validation programs and formal test probes use these initializers. The caller supplies linked metatypes, and `CompiledModel` selects a declaration within the source it receives. | Typed configurations and validation scenarios are bound to their compilation. Passing a `TLAStateProjection` is explicit rebinding. File names and source text are inputs to source attribution. |
| `swifttla-generate` | Uses `MacroExpansionHost` and the model expansion code for the checked-in engine Swift. | Generated member tokens agree across hosts given the same source and file identity. The driver also writes members from the additional macro roles. |
| Paired model declaration | `PairedModelSource` reads the nested model declarations and typed `@PairBuilder` method. The combining pass constructs the shared transition model before native and formal emission. | Both paths use the same receiver declaration, ordered payloads, combined state and queues. |

| Behavior | Contract and checked cases |
|---|---|
| Linked declarations and ownership | `LibraryDeclarationTests` and `SharedDeclarationTests` cover selected links, repeated links, ambiguous links and local shadowing. The configured library fixture compares the typed macro client with the source compiler and refuses a configuration from a different compilation of the model. |
| Names and captured values | `NativeTypeDiagnosticTests` checks cyclic aliases and captured bindings in mutually recursive local operators. `OrderedStepTests` checks that an ordinary `let` retains its value across a later write and local shadowing. `LocalOperatorTests` follows a captured definition through compilation, formal rendering and the generated machine. |
| Authored callbacks | A helper can take a closure from values to a value. The resolver specializes the call and identifies each capture by its declaration and its path through forwarded callbacks. `OperatorParameterExportTests` checks the forwarded call, a state-reading capture and its overflow operands, and a linked library's formal operator parameters. Formal output keeps the authored operator parameter when it can represent the matched calls and captures. Other supported cases use specialized definitions. Operator-valued callback parameters and recursion through a callback are outside the supported forms. `RecursiveHelperContractTests` exercises the recursion diagnostic. |
| Source attribution and pair ownership | `GeneratorDriverAgreementTests` and `SourceLayoutIndependentOutputTests` cover input file attribution and output stability. `PairedSpecificationTests` exercises the typed source wire and generated paired dispatch, including two distinct actions with the same description. |
