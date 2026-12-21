# The compiler

An app and `#check` run the same generated Swift machine. Its steps call the methods on the author's `@TLAModel` struct. A separate tool can compare that machine with the TLA+ module written by Export.

## Reading a model

| Entry point | What it sees | What it produces |
|---|---|---|
| The attached macro | One Swift declaration | Swift types, initializers and a machine |
| The `SwiftTLAGate` build plugin | The model target, including sibling files and linked libraries | Checked models, TLA+ files and a Swift record of the inputs |
| The comparison tool | Registered sources and the selected scenario | A configured module bundle and the mapping between Swift and formal names |

The macro and the plugin both call `Gate` in `Sources/GateCore`. The macro can diagnose a misplaced step immediately. A reference to a sibling type may need the whole target. Put the plugin on the target that declares the model so those references can be resolved. See [setting up the plugin](GettingStarted.md#try-it-in-swift).

`Sources/CheckedModel` holds the resolved declarations. A process plan records each awaited step, the arguments it receives and where execution resumes. The macro uses that plan when it generates a machine. Export uses the checked actions, including their guards and position changes, to write TLA+.

## Component names during migration

The checked model records what a step means. Swift generation calls the author's methods. TLA+ export describes those same steps for independent comparison. Applications and the native checker run the same generated machine.

| Component | Current source | Responsibility |
|---|---|---|
| Compiler | `Sources/GateCore` | Read model declarations, resolve names and diagnose unsupported SwiftTLA constructs |
| CheckedModel | `Sources/CheckedModel` | Store the resolved fields, domains, actions, process continuations, outputs, claims and fairness |
| SwiftGeneration | `Sources/ModelExpansion` and the Swift backend in `Sources/Compiler` | Generate typed storage, argument loading, calls, continuations and snapshots |
| TLAExport | `Sources/TLAExport` | Write TLA+ modules and configurations using TLAPlusSyntax |
| EngineModels | `Sources/EngineModels` | Specify search and scheduling decisions |
| Testing | `Sources/Testing` | Integrate checks and reports with Swift Testing |

Package targets use the `SwiftTLA` prefix. The existing `SwiftTLACompiler` target still serves native generation and tests. Its remaining callers must move before the model reader can take that name. Keep the current imports until the corresponding target moves. The build plugin is still named `SwiftTLAGate`.

## Native generation and compiler tests

The native path still uses the passes below for Swift type information, storage and generated calls. The macro reads a declaration and consumes the checked process plan. The plugin checks the entire module, including linked libraries. Only the module check can resolve every sibling reference.

The export tool, scenario comparisons and compiler tests use `Sources/TLAExport`. Tests that mutate native IR examine its bindings or run the machine. Tests of the formal result parse a checked export or run it with pinned TLC. A test can also supply an independent TLA+ module to check TLC behavior directly.

See [Compiler invariants](../Sources/Compiler/README.md) for validation responsibilities, failure cases and criteria for removing checks.

### Compiler passes

```mermaid
flowchart TD
    SRC["Swift struct model (@TLAModel)"] --> G["Gate"]
    G --> CM["CheckedModel"]
    CM --> TE["TLAExport"] --> TLA[".tla and .cfg"]
    G --> PLAN["Declaration checks and process plan"]
    PLAN --> P["ModelParser"]
    SRC --> P
    CM --> SURF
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
```

| # | Phase | Input | Output | Where |
|---|---|---|---|---|
| 1 | Parse | Swift syntax of the model declaration | `TLASpec` (the AST) | `Compiler/Frontend` |
| 2 | Desugar | `TLASpec` | `TLASpec` with the process expanded to actions | `Compiler/Desugar` |
| 3 | Link | root `TLASpec` and its imports | `ModuleLinker` (module closure) | `Compiler/Link` |
| 4 | Lower | linked AST | `LoweredModule` (untyped IR, names bound to IDs, `DeclTable`) | `Compiler/Lower` |
| 5 | TypeCheck | `LoweredModule` + Swift type facts | `CheckedIR` with result types filled in | `Compiler/TypeCheck` |
| 6 | Specialize and seal | `CheckedIR` | `IRProgram.Storage` with specialized functions and explicit captures, validated before publication as `IRProgram` | `Compiler/Specialize` |
| 7 | Emit | `IRProgram` | Generated Swift | `Compiler/Backends/Swift` |

`Driver/Pipeline.swift` runs these steps in this order. Start reading there.

Within these passes, `IRExpr` carries expressions from lowering through type checking to emission. Checking fills in the types in place. The Swift backend adds one lower level of its own, `SwiftLowering`, which fixes evaluation order before `SwiftEmitter` writes text.

`IREvaluator` interprets IR expressions. Lowering uses it to evaluate closed expressions. The generated machine supplies the transitions explored by the native checker.

## How a process runs and exports

Gate reads the process once per compilation and records its control flow in
`Model.Process.Plan`. A named `@Step` takes its own turn. An uninterrupted
region of ordinary Swift statements takes one inferred turn. A branch, a
return or the end of a loop adds no empty turn. Each process instance has its
own position and storage for the values it needs after suspension.

Swift generation calls the authored step or emits one synchronous method for
an inferred region. A candidate executes that method once. The live machine
and the checker both use that execution. A refused candidate publishes no
state or effects. The async declaration lets Swift check the author's types.
The scheduler never runs it as a second task.

A linked request commits with the statements before its `await`. The process
waits while the service handles the request. Delivery checks the return
address, the waiting flag and the current position. It stores the typed
answer and enables the continuation. Only the next scheduled turn can use
that answer to change the caller's business state. In the
[Inventory example](../Tests/TestingTests/DirectedCallsFixtures.swift), a
failed reservation sets `answered` to true and `reserved` to false together.

TLAExport follows the same checked order. Starting at `count = 3`, a turn
that runs `count += 1`, `observed = count`, then `count += observed` publishes
`count = 8` and `observed = 4`. No observer sees `count = 4` between those
writes. This holds for named and inferred Swift turns. The separate PlusCal
label rule applies to the PlusCal builder. Before an operation that can trap,
TLAExport records the condition under which it is safe, including the guards
that determine whether execution reaches it.

## Modules

| Module | Holds | Who imports it |
|---|---|---|
| `SwiftTLA` | The compiler's input AST (`DSL/`), runtime values (`Values/`), generated-machine support (`Runtime/`), the checker (`Checker/`), the TLA+ spelling shared by values and the compiler (`Formal/`), standard libraries (`StdLib/`) and the engine machines (`Engine/`) | Apps |
| `SwiftTLAMacros` | Model and authoring attributes, including `@TLAModel`, `@Action`, `@Process`, `@Step`, `@Owned`, `@Linked`, `@Outputs`, and the model words `#when`, `#oneOf`, `#anyOf` and `#choose` | Apps |
| `SwiftTLATesting` | `#check` and its report | Test targets |
| `SwiftTLAGateCore` | Source reading, checks and process plans | Model expansion, the export tool and comparison |
| `SwiftTLACheckedModel` | Typed declarations, expressions and statements | The gate, native generation and Export |
| `SwiftTLAExport` | TLA+ declarations, configuration and comparison metadata | The export tool and comparison |
| `SwiftTLACompiler` | The compiler passes listed above | Macro plugins, `swifttla-generate`, tests |
| `SwiftTLACompilerSupport` | The few Swift syntax readers that the declaration macros share with the compiler. It stays separate because the compiler depends on the standard libraries, which the declaration macros build | The compiler and the declaration macros |

The native adapter still constructs `TLASpec` for Swift generation. A public invariant selector uses the Swift property name. The checker and the selector call the same generated accessor, which reads the authored getter. A state query on a configured model needs actual settings to load that getter. See the [authoring guide](AuthoringGuide.md).

The compiler also runs some engine machines (dependency order, strongly connected components and others, in `SwiftTLA/Engine`). These are generated from the models in `SwiftTLAEngineModels` by `scripts/generate-engine-machines.sh`.

## Diagnostics

`CompilationDiagnostic` reports a model error with a path into the model and, where one is known, a source offset. `SourceParseDiagnostic` reports a parse error with a source range. Gate diagnostics use the file and UTF-8 range of the source expression or declaration. A missing plugin record appears in `report.gateNotice` and lets the test continue.

## Entry points

- `@TLAModel` and plugins declared with `@TLAModelPlugin` run the pipeline at build time through `SwiftTLAModelExpansion`.
- `swifttla-generate` runs it outside the compiler to generate the engine machines.
- `swifttla-export` reads a whole target and writes the module, configuration and formal names for each checked model.
- `tlc-validate` checks the registered input files and applies the scenario settings before calling Export. See [independent validation](FiniteGraphComparison.md).
