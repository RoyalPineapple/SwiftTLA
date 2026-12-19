# The compiler

SwiftTLA's compiler reads a `@TLAModel` struct and produces two outputs from one typed IR:

- **Swift**: the generated machine that apps run and `#check` explores. Its steps call the author's own methods.
- **TLA+**: a module and its configuration, for a separate comparison tool.

This page is the map. It names each phase, its input and output types and the folder that holds it.

See [Compiler invariants](../Sources/SwiftTLACompiler/README.md) for validation responsibilities, failure cases and criteria for removing checks.

## Pipeline

```mermaid
flowchart TD
    SRC["Swift struct model (@TLAModel)"] --> P["Parse<br/>ModelParser"]
    P --> AST["AST: TLASpec, StateExpr, ActionExpr"]
    AST --> DS["Desugar<br/>a process to actions, AST to AST"]
    DS --> LNK["Link<br/>ModuleLinker"]
    LNK --> LOW["Lower<br/>DeclTable, Lowerer (binds names)"]
    LOW --> UIR["Untyped IR: LoweredModule"]
    SRC --> STR["Swift type facts<br/>SourceTypeResolver"]
    UIR --> TC["TypeCheck<br/>TypeChecker, on the IR"]
    STR --> TC
    TC --> CK["CheckedIR"] --> SP["Specialize<br/>Specializer"]
    SP --> ST["IRProgram.Storage"] --> V["Validate and seal"]
    V --> IR["IRProgram"]
    IR --> SL["SwiftLowering"] --> SE["SwiftEmitter"] --> SWIFT["generated Swift"]
    SRC --> SURF["GeneratedSurface<br/>names, locations and authored operations"]
    SURF --> SE
    IR --> TE["TLAEmitter"] --> TLA[".tla and .cfg"]
```

| # | Phase | Input | Output | Where |
|---|---|---|---|---|
| 1 | Parse | Swift syntax of the model declaration | `TLASpec` (the AST) | `SwiftTLACompiler/Frontend` |
| 2 | Desugar | `TLASpec` | `TLASpec` with the process expanded to actions | `SwiftTLACompiler/Desugar` |
| 3 | Link | root `TLASpec` and its imports | `ModuleLinker` (module closure) | `SwiftTLACompiler/Link` |
| 4 | Lower | linked AST | `LoweredModule` (untyped IR, names bound to IDs, `DeclTable`) | `SwiftTLACompiler/Lower` |
| 5 | TypeCheck | `LoweredModule` + Swift type facts | `CheckedIR` with result types filled in | `SwiftTLACompiler/TypeCheck` |
| 6 | Specialize and seal | `CheckedIR` | `IRProgram.Storage` with specialized functions and explicit captures, validated before publication as `IRProgram` | `SwiftTLACompiler/Specialize` |
| 7 | Emit | `IRProgram` | Swift, TLA+ and its configuration | `SwiftTLACompiler/Backends` |

`Driver/Pipeline.swift` runs these steps in this order. Start reading there.

There is one IR. `IRExpr` is the expression form from lowering through type checking to every backend; checking fills in the types in place. The Swift backend adds one lower level of its own, `SwiftLowering`, which fixes evaluation order before `SwiftEmitter` writes text.

`IREvaluator` interprets IR expressions. Lowering and the TLA+ backend call it to evaluate closed expressions such as configuration values. It is not a checker: the generated Swift is the only thing that explores states.

## How a process is written to TLA+

The process function is ordinary Swift control flow between awaited steps. The
desugaring pass reads it once and turns each step into one TLA+ action. A
hidden control location records where the process stands: each action is
enabled at its own location and moves the process to the next one. A process
family gets one location for each member. `SourceTypeResolver` supplies the
Swift types the author declared to the IR type checker, and `GeneratedSurface`
carries Swift names, payload labels and source locations.

## Modules

| Module | Holds | Who imports it |
|---|---|---|
| `SwiftTLA` | The compiler's input AST (`DSL/`), runtime values (`Values/`), generated-machine support (`Runtime/`), the checker (`Checker/`), the TLA+ spelling shared by values and the compiler (`Formal/`), standard libraries (`StdLib/`) and the engine machines (`Engine/`) | Apps |
| `SwiftTLAMacros` | Model and authoring attributes, including `@TLAModel`, `@Action`, `@Process`, `@Step`, `@Wiring`, and the model words `#when`, `#oneOf`, `#anyOf` and `#choose` | Apps |
| `SwiftTLATesting` | `#check` and its report | Test targets |
| `SwiftTLACompiler` | Every phase above | Macro plugins, `swifttla-generate`, tests |
| `SwiftTLACompilerSupport` | The few Swift syntax readers that the declaration macros share with the compiler. It stays separate because the compiler depends on the standard libraries, which the declaration macros build | The compiler and the declaration macros |

The source parser constructs `TLASpec`, the compiler's input AST defined
in `SwiftTLA`. The generated machine exposes typed state and actions.

The compiler also runs some engine machines (dependency order, strongly connected components and others, in `SwiftTLA/Engine`). These are generated from the models in `SwiftTLAEngineModels` by `scripts/generate-engine-machines.sh`.

## Diagnostics

`CompilationDiagnostic` reports a model error with a path into the model and, where one is known, a source offset. `SourceParseDiagnostic` reports a parse error with a source range. Expressions do not carry source locations yet; locations exist for declarations.

## Entry points

- `@TLAModel` and plugins declared with `@TLAModelPlugin` run the pipeline at build time through `SwiftTLAModelExpansion`.
- `swifttla-generate` runs it outside the compiler to generate the engine machines.
