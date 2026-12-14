# The compiler

SwiftTLA's compiler reads a Swift model (`@TLAModel` with a `#spec { ... }` body) and produces two outputs from one typed IR:

- **Swift**: the generated machine that apps run and the native checker explores.
- **TLA+**: a module, a PlusCal algorithm when the model has one, and a TLC configuration, for independent checking with TLC.

This page is the map. It names each phase, its input and output types and the folder that holds it.

## Pipeline

```mermaid
flowchart TD
    SRC["Swift model (@TLAModel, #spec)"] --> P["Parse<br/>ModelParser"]
    P --> AST["AST: TLASpec, StateExpr, ActionExpr"]
    AST --> DS["Desugar<br/>algorithms to actions, AST to AST"]
    DS --> LNK["Link<br/>ModuleLinker"]
    LNK --> LOW["Lower<br/>DeclTable, Lowerer (binds names)"]
    LOW --> UIR["Untyped IR: LoweredModule"]
    SRC --> STR["Swift type facts<br/>SourceTypeResolver"]
    UIR --> TC["TypeCheck<br/>TypeChecker, on the IR"]
    STR --> TC
    TC --> SP["Specialize<br/>Specializer"]
    SP --> IR["Typed IR: IRProgram"]
    IR --> SL["SwiftLowering"] --> SE["SwiftEmitter"] --> SWIFT["generated Swift"]
    SRC --> SURF["GeneratedSurface<br/>case names, labels, locations"] --> SE
    IR --> TE["TLAEmitter"] --> TLA[".tla and .cfg"]
    TE --> PE["PlusCalEmitter"] --> PCAL["PlusCal"]
```

| # | Phase | Input | Output | Where |
|---|---|---|---|---|
| 1 | Parse | Swift syntax of the model declaration | `TLASpec` (the AST) | `SwiftTLACompiler/Frontend` |
| 2 | Desugar | `TLASpec` | `TLASpec` with algorithms expanded to actions | `SwiftTLACompiler/Desugar` |
| 3 | Link | root `TLASpec` and its imports | `ModuleLinker` (module closure) | `SwiftTLACompiler/Link` |
| 4 | Lower | linked AST | `LoweredModule` (untyped IR, names bound to IDs, `DeclTable`) | `SwiftTLACompiler/Lower` |
| 5 | TypeCheck | `LoweredModule` + Swift type facts | IR with result types filled in | `SwiftTLACompiler/TypeCheck` |
| 6 | Specialize | checked IR | `IRProgram`: one concrete function per type instance, captures made explicit | `SwiftTLACompiler/Specialize` |
| 7 | Emit | `IRProgram` | Swift, TLA+, PlusCal, TLC configuration | `SwiftTLACompiler/Backends` |

`Driver/Pipeline.swift` runs these steps in this order. Start reading there.

There is one IR. `IRExpr` is the expression form from lowering through type checking to every backend; checking fills in the types in place. The Swift backend adds one lower level of its own, `SwiftLowering`, which fixes evaluation order before `SwiftEmitter` writes text.

`IREvaluator` interprets IR expressions. Lowering and the TLA+ backend call it to evaluate closed expressions such as configuration values. It is not a checker: the generated Swift is the only thing that explores states.

## Two side inputs

Two facts come straight from the Swift source and skip the AST:

- **Swift type facts** (`SourceTypeResolver`): the Swift types the author declared. Type checking needs them.
- **The generated surface** (`GeneratedSurface`): Swift names for action cases, payload labels, record fields and source locations. Only the Swift backend needs them.

## Modules

| Module | Holds | Who imports it |
|---|---|---|
| `SwiftTLA` | The DSL and its AST (`DSL/`), runtime values (`Values/`), generated-machine support (`Runtime/`), the checker (`Checker/`), the TLA+ spelling shared by values and the compiler (`Formal/`), standard libraries (`StdLib/`) and the engine machines (`Engine/`) | Apps |
| `SwiftTLAMacros` | Macro declarations (`@TLAModel`, `#spec`, ...) | Apps |
| `SwiftTLACompiler` | Every phase above | Macro plugins, `swifttla-generate`, export tools, tests |
| `SwiftTLACompilerSupport` | The few Swift syntax readers that the declaration macros share with the compiler. It stays separate because the compiler depends on the standard libraries, which the declaration macros build | The compiler and the declaration macros |

The AST lives in `SwiftTLA`, not in the compiler, because it is the DSL's own value: `#spec` builds a `TLASpec`, and every generated machine carries `static var spec: TLASpec`.

The compiler also runs some engine machines (dependency order, strongly connected components and others, in `SwiftTLA/Engine`). These are generated from the models in `SwiftTLAEngineModels` by `scripts/generate-engine-machines.sh`.

## Diagnostics

`CompilationDiagnostic` reports a model error with a path into the model and, where one is known, a source offset. `SourceParseDiagnostic` reports a parse error with a source range. Expressions do not carry source locations yet; locations exist for declarations.

## Entry points

- `@TLAModel` and plugins declared with `@TLAModelPlugin` run the pipeline at build time through `SwiftTLAModelExpansion`.
- `CompiledModel` runs it from a source file, for export tools and tests.
- `swifttla-generate` runs it outside the compiler to generate the engine machines.

[Compiler entry points](CompilerEntryPoints.md) lists what each entry point is compared against.
