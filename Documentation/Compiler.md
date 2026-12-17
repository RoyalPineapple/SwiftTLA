# The compiler

SwiftTLA's compiler reads a `@TLAModel` struct and produces two outputs from one typed IR:

- **Swift**: the generated machine that apps run and the native checker explores.
- **TLA+**: a module, a PlusCal algorithm when the model has one, and a TLC configuration, for independent checking with TLC.

This page is the map. It names each phase, its input and output types and the folder that holds it.

See [Compiler invariants](../Sources/SwiftTLACompiler/README.md) for validation responsibilities, failure cases and criteria for removing checks.

## Pipeline

```mermaid
flowchart TD
    SRC["Swift struct model (@TLAModel)"] --> P["Parse<br/>ModelParser"]
    P --> AST["AST: TLASpec, StateExpr, ActionExpr"]
    AST --> DS["Desugar<br/>algorithms to actions, AST to AST"]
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
    SURF --> MC["MacroCompilation<br/>resolve assumptions and field identities"]
    IR --> MC
    MC --> SE
    IR --> TE["TLAEmitter"] --> TLA[".tla and .cfg"]
    TE --> PE["PlusCalEmitter"] --> PCAL["PlusCal"]
```

| # | Phase | Input | Output | Where |
|---|---|---|---|---|
| 1 | Parse | Swift syntax of the model declaration | `TLASpec` (the AST) | `SwiftTLACompiler/Frontend` |
| 2 | Desugar | `TLASpec` | `TLASpec` with algorithms expanded to actions | `SwiftTLACompiler/Desugar` |
| 3 | Link | root `TLASpec` and its imports | `ModuleLinker` (module closure) | `SwiftTLACompiler/Link` |
| 4 | Lower | linked AST | `LoweredModule` (untyped IR, names bound to IDs, `DeclTable`) | `SwiftTLACompiler/Lower` |
| 5 | TypeCheck | `LoweredModule` + Swift type facts | `CheckedIR` with result types filled in | `SwiftTLACompiler/TypeCheck` |
| 6 | Specialize and seal | `CheckedIR` | `IRProgram.Storage` with specialized functions and explicit captures, validated before publication as `IRProgram` | `SwiftTLACompiler/Specialize` |
| 7 | Emit | `IRProgram` | Swift, TLA+, PlusCal, TLC configuration | `SwiftTLACompiler/Backends` |

`Driver/Pipeline.swift` runs these steps in this order. Start reading there.

There is one IR. `IRExpr` is the expression form from lowering through type checking to every backend; checking fills in the types in place. The Swift backend adds one lower level of its own, `SwiftLowering`, which fixes evaluation order before `SwiftEmitter` writes text.

`IREvaluator` interprets IR expressions. Lowering and the TLA+ backend call it to evaluate closed expressions such as configuration values. It is not a checker: the generated Swift is the only thing that explores states.

## Two side inputs

The compiler keeps two kinds of source information alongside the AST.

- `SourceTypeResolver` supplies the Swift types the author declared to the IR type checker.
- `GeneratedSurface` carries Swift names, payload labels, source locations and the operations captured before scheduling.

`MacroCompilation` binds the recorded assumptions to the same `IRProgram`
used for emission. Swift type-checks private, uncalled functions generated
from those assumptions. Two fields of the same type satisfy the same type
constraint, so covered actions of a model that still steps through generated
code also carry declaration and write identities through the executable step.
A machine that calls the author's own methods has no such step to check. For example, after `a = b` and `b = 0`, a read
of `a` must still use the value captured by the first assignment.

SwiftTLA inspects the generated syntax before returning the machine members.
It checks the field projections and how dispatch and the visitor publish the
step result. See [Model authoring](ModelAuthoring.md#what-a-model-build-checks)
for the scope of these checks and the separate role of TLC.

## Modules

| Module | Holds | Who imports it |
|---|---|---|
| `SwiftTLA` | The internal model AST (`DSL/`), runtime values (`Values/`), generated-machine support (`Runtime/`), the checker (`Checker/`), the TLA+ spelling shared by values and the compiler (`Formal/`), standard libraries (`StdLib/`) and the engine machines (`Engine/`) | Apps |
| `SwiftTLAMacros` | Model and authoring attributes, including `@TLAModel`, `@Action` and `@Process` | Apps |
| `SwiftTLACompiler` | Every phase above | Macro plugins, `swifttla-generate`, export tools, tests |
| `SwiftTLACompilerSupport` | The few Swift syntax readers that the declaration macros share with the compiler. It stays separate because the compiler depends on the standard libraries, which the declaration macros build | The compiler and the declaration macros |

The source parser constructs `TLASpec`, the compiler's input AST defined
in `SwiftTLA`. The generated machine exposes typed state and actions.

The compiler also runs some engine machines (dependency order, strongly connected components and others, in `SwiftTLA/Engine`). These are generated from the models in `SwiftTLAEngineModels` by `scripts/generate-engine-machines.sh`.

## Diagnostics

`CompilationDiagnostic` reports a model error with a path into the model and, where one is known, a source offset. `SourceParseDiagnostic` reports a parse error with a source range. Expressions do not carry source locations yet; locations exist for declarations.

## Entry points

- `@TLAModel` and plugins declared with `@TLAModelPlugin` run the pipeline at build time through `SwiftTLAModelExpansion`.
- `CompiledModel` runs it from a source file, for export tools and tests.
- `swifttla-generate` runs it outside the compiler to generate the engine machines.

[Compiler entry points](CompilerEntryPoints.md) lists what each entry point is compared against.
