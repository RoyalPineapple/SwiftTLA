# The compiler

An app and `#check` both run steps on the authored `@TLAModel` value. A separate tool can compare that machine with the TLA+ module written by Export.

## Reading a model

| Entry point | What it sees | What it produces |
|---|---|---|
| The attached macro | One Swift declaration | Swift types, initializers and execution on the model |
| The source driver (`ModelSourceCompiler`) | One Swift declaration and any supplied declaration check | Native compilation and generated declarations |
| The `SwiftTLAGate` build plugin | The model target, including sibling files and linked libraries | Checked models, TLA+ files and typed Swift operations and reductions |
| The comparison tool | The compiled target’s checked model and the selected scenario | A configured module bundle and the mapping between Swift and formal names |

All these entry points use `Gate` in `Sources/GateCore`. The macro and the source driver obtain a declaration check before normalizing `try`, `throws` and model words for the native pipeline. They retain the same checked identities and claim dependencies, including for action-free models.

`Gate.ModelHeader` records the facts that can be read from one declaration. It identifies inputs, parameter labels and declared domains, result types, members and their roles, queue capacities, initializer assignments, refinement targets and field mappings, and fairness selections. Both the module reader and native generation use this data. A system's generated initializer uses the resolved member layout for owned values, linked doors and keyed copies.

A declaration check can retain the header and process plan when a sibling type or library is unavailable. The result records unresolved references. The module check resolves them across the whole target, checks the types and domains of mappings and expressions, and supplies the checked model used for export. Put the plugin on the target that declares the model. See [setting up the plugin](GettingStarted.md#try-it-in-swift).

`Sources/CheckedModel` holds the resolved declarations. The process plan records the turns, the arguments they receive and where execution resumes. The checked actions include their guards and position changes, which Export uses to write TLA+.

## Components

| Component | Current source | Responsibility |
|---|---|---|
| Compiler | `Sources/GateCore` | Read model declarations, resolve names and diagnose unsupported SwiftTLA constructs |
| CheckedModel | `Sources/CheckedModel` | Store the resolved fields, domains, actions, process continuations, outputs, claims and fairness |
| SwiftGeneration | `Sources/ModelExpansion` and the Swift backend in `Sources/Compiler` | Generate typed storage, argument loading, calls, continuations and snapshots |
| TLAExport | `Sources/TLAExport` | Write TLA+ modules and configurations using TLAPlusSyntax |
| EngineModels | `Sources/EngineModels` | Specify search and scheduling decisions |
| Testing | `Sources/Testing` | Integrate checks and reports with Swift Testing |

Package targets use the `SwiftTLA` prefix. `SwiftTLAGateCore` is the model reader and `SwiftTLACompiler` supplies the native generation pipeline. The build plugin is `SwiftTLAGate`.

## Native generation and compiler tests

The native path still constructs `TLASpec` and lowers it to `IRProgram`. It uses the checked declaration data alongside Swift syntax for type information, physical storage, calls and the lowering of ordinary action and helper bodies. It lowers initial values, refinement expressions and fairness conditions to the native program, using the header's validated assignments, mappings and selections. Some domain and expression checks still run in native lowering, especially when the declaration check has unresolved sibling types.

Each generated action has one descriptor that associates its formal identity with the Swift case spelling and payload labels. Authored Swift spellings, including Unicode and escaped keywords, are kept. Generation reserves those names before allocating synthesized procedure and terminal cases. Process control comes from the checked plan.

For a machine, a resolved `@Invariant`, `@Reachable`, `@Assumption`, `@Constraint` or `@ActionConstraint` has a native entry with its Swift and formal names and a getter identity. Its lowered expression is absent. The canonical compilation identity includes a digest of the getter's Swift syntax, including token boundaries and parse shape, and excluding comments, whitespace trivia and source coordinates. Assumption and constraint clauses keep their source offsets and declaration order, and their evaluation short-circuits. The generated machine calls the authored properties or action constraint methods, and generation verifies that checked getter names and clause order match their bindings. Export uses the resolved predicates in `CheckedModel`.

The checked model's claim dependencies supply the inputs whose enabledness a predicate reads, including through helpers. An action constraint receives the source and successor model values. Its enabledness queries refer to the source state. An invariant's state and configuration requirements determine which queries a value, snapshot or machine can answer.

If the declaration check cannot resolve a claim, for example because a sibling type is unavailable, the native parser still lowers its expression to determine dependencies. The machine continues to call the authored predicate. Unresolved invariant queries use machine context. An assumption-only module binds its `@Assumption` getters like a machine: `evaluateAssumptions` loads the author's struct from the configuration and runs them in order until one is false.

A helper called from an authored action or process turn reads the current Swift value, including writes earlier in the turn. Export uses the checked statements to account for those writes along each branch. An `assert` in a process turn is checked before the turn runs, because Swift stops the program where it fails. The machine still calls a generated copy of the author's step for this, in which each assertion reports its site, once for each combination of choices, so its reads follow the same writes as the turn. The author's method cannot report a false assertion without stopping, and a macro cannot change its body. When an assertion is false, the turn has no successor from that state, and the assertion's invariant reports it. A turn may assert directly or in a private helper with no result or attributes that it calls on its own line. Any other assertion it can reach is refused. A false assertion is reported even when only a full outbox keeps the turn from completing. A step body is ordinary Swift, so the Swift compiler checks its record field writes and constructors on the author's line. The attached macro leaves a body it cannot fully resolve to Swift and to the build plugin's module check. A bare name that is no property, parameter or `let` of the model, such as a global `var`, is refused by the attached macro in a step as in an action. A step that reads another type's `static var` is refused by the build plugin's module check, not by the attached macro, because the macro cannot tell that type from a sibling it cannot see. `#check` requires the concrete reduction that the gate supplies for that model. A standalone model that the macro fully checks can run as an application without the plugin. An unresolved holder needs the plugin even to compile.

Assertions in an `@Action` still use lowered expressions describing the point inside the step where the assertion runs. Lowering may read a named helper against the entry state. Compilation rejects a declaration when a path to such an assertion contains a helper read of a field already written on that path, including reads through another helper, a binding or a condition. Pass the current field as an explicit helper argument in that case.

The source driver returns one native program. A composed system uses the bound role and queue layout for execution and exports through the module gate.

The macro and the source driver use the same normalized methods and lowering result. The driver keeps the parsed specification and lowered module for inspection. The native compiler has no direct TLA+ parser or syntax dependency.

The export tool, scenario comparisons and compiler tests use `Sources/TLAExport`. Tests that mutate native IR examine its bindings or run the machine. Tests of the formal result parse a checked export or run it with pinned TLC. A test can also supply an independent TLA+ module to check TLC behavior directly.

See [Compiler invariants](../Sources/Compiler/README.md) for validation responsibilities, failure cases and criteria for removing checks.

### Compiler passes

```mermaid
flowchart TD
    SRC["Swift struct model (@TLAModel)"] --> G["Gate"]
    G --> CM["CheckedModel"]
    CM --> TE["TLAExport"] --> TLA[".tla and .cfg"]
    G --> PLAN["Declaration header, checked facts and process plan"]
    PLAN --> P["ModelParser"]
    SRC --> P
    PLAN --> SURF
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
| 1 | Parse | Swift syntax and checked declaration data | `TLASpec` (the AST) | `Compiler/Frontend` |
| 2 | Desugar | `TLASpec` | `TLASpec` with the process expanded to actions | `Compiler/Desugar` |
| 3 | Link | root `TLASpec` and its imports | `ModuleLinker` (module closure) | `Compiler/Link` |
| 4 | Lower | linked AST | `LoweredModule` (untyped IR, names bound to IDs, `DeclTable`) | `Compiler/Lower` |
| 5 | TypeCheck | `LoweredModule` + Swift type facts | `CheckedIR` with result types filled in | `Compiler/TypeCheck` |
| 6 | Specialize and seal | `CheckedIR` | `IRProgram.Storage` with specialized functions and explicit captures, validated before publication as `IRProgram` | `Compiler/Specialize` |
| 7 | Emit | `IRProgram` | Generated Swift | `Compiler/Backends/Swift` |

`Driver/Pipeline.swift` runs these steps in this order. Start reading there.

Within these passes, `IRExpr` carries expressions from lowering through type checking to emission. Checking fills in the types in place. The Swift backend adds one lower level of its own, `SwiftLowering`, which fixes evaluation order before `SwiftEmitter` writes text.

`IREvaluator` interprets IR expressions. Lowering uses it to evaluate closed expressions. The generated machine supplies the transitions explored by the native checker.

## Retiring the native parser

The target is one semantic authority with two outputs. Gate reads the SwiftTLA language and `CheckedModel` holds its meaning. The generated Swift machine runs the authored code for apps and `#check`, and TLAExport writes TLA+ from the same checked decisions. Process turns and authored claim getters already work this way.

Choice branch source locations, assertion evaluation points in an `@Action` and output payload layouts still come from the native parser. They move into checked facts. The remaining action bodies, domains, helpers, initializers, unresolved sibling dependencies and refinement and temporal decisions move off the `ModelParser` and `TLASpec` path. The fallback code in `ModelParser+CheckedProcess.swift` and `ModelParser+Process.swift` is deleted as its consumers move. A declaration check and a module check that resolves siblings stay distinct.

When the old compiler target is free, `Sources/GateCore` becomes Compiler and native generation becomes SwiftGeneration. Folders, package targets, imports, tests, the generator, scripts and documentation change together. The build plugin keeps its public name.

## Routing member outputs

`Gate.ModelHeader` resolves each `@Outputs(of:)` handler against its member
declaration. It records the owned property or linked door, the handler's
parameters (including the speaker ID for copies), and which named output
cases the handler wholly ignores. The module reader binds the checked output
and any speaker ID to locals when carrying the handler's statements. Native
generation uses the same resolved handler and drop information.

An explicit named case whose entire body is `break`, with no payload
inspection or condition, drops the output before any enqueue. The sender
still evaluates the output arguments at the authored call. A trapping payload
still traps in Swift, and the checked body retains its evaluation so
TLAExport records the corresponding definedness condition. Only retained
linked outputs enter the outbox and require a subsequent delivery step.
A default arm or a payload-dependent match can still cause delivery and
consume capacity. Directed replies use their checked return addresses and
remain subject to the queue rules.

## How a process runs and exports

Gate resolves the process and records its control flow in
`Model.Process.Plan`. A named `@Step` takes its own turn. An uninterrupted
region of ordinary Swift statements takes one inferred turn. A branch, a
return or the end of a loop adds no empty turn. Each process instance has its
own position and storage for the values it needs after suspension. When a
procedure reuses a formal label from its caller, each position retains the
checked turn's owner. A claim that compares `position` to a step uses the
checked position enumeration and resolves that exact location, including the
procedure or process to which it belongs. Both readers use this enumeration
for shorthand cases and qualified cases such as `Position.start`, including
comparisons through `self.position`. The Swift case keeps its authored name,
and the formal location uses the checked label, which accounts for
`@TLAName` and name collisions. The terminal case `.finished` always exports
as `"Done"`. A step whose formal label is `Done` is refused.
A suspended procedure keeps both its Swift name and its formal name from
`@TLAName`. Its frame records where the caller resumes, even when every
turn in the procedure is implicit. The [linked procedure test](../Tests/SwiftTLATests/Frontend/FramedLinkedProcedureTests.swift)
checks that delivery leaves the caller waiting for the procedure to finish.

Swift generation calls the authored step or emits one synchronous method for
an inferred region. A candidate executes that method once. The live machine
and the checker both use that execution. A refused candidate publishes no
state or effects. A private lexical witness lets Swift type-check linked
awaits in the process and its async procedures, including unreachable source
code. The scheduler uses the checked process plan for executable turns and
its reachable calls for reply wires.

A linked request commits with the statements before its `await`. The process
waits while the service handles the request. Delivery checks the return
address, the waiting flag and the current position. It stores the typed
answer and enables the continuation. Only the next scheduled turn can use
that answer to change the caller's business state. A required linked role
binds to its actual service, even through forwarding members. One-way sends
and directed requests share that service's physical inbox. The binding layout
uses an existing output wire or allocates a reply wire for awaited calls. In the
[Inventory example](../Tests/CheckFixtures/DirectedCallsFixtures.swift), a
failed reservation sets `answered` to true and `reserved` to false together. With two
one-shot callers, [the schedule test](../Tests/TestingTests/DirectedScheduleTests.swift)
expects 31 states, 44 labeled edges and 38 complete schedules.

TLAExport follows the same checked order. Starting at `count = 3`, a turn
that runs `count += 1`, `observed = count`, then `count += observed` publishes
`count = 8` and `observed = 4`. No observer sees `count = 4` between those
writes. This holds for named and inferred Swift turns. The separate PlusCal
label rule applies to the PlusCal builder. Before an operation that can trap,
TLAExport records the condition under which it is safe, including the guards
that determine whether execution reaches it.

### Running a sequential process

A sequential run dispatches from the same checked position as an ordinary
step. The gate examines the resolved statements, including the bodies of
mutating helpers, to decide when the runner can change the stored value in
place. A choice needs separate successors. A guard that can refuse after a
write needs a working copy. When the macro cannot resolve a body, the runner
keeps the copy.

## What the checker can reuse

Swift generation records the inputs that can reach each linked service. A
forwarded request follows its resolved binding to the same physical inbox.
Two producers sending `reserve` and `remove` to one inventory share that
inventory's state. Two independent inventories can share an analysis while
keeping distinct positions. Unknown input sets require the full domain.
A known empty set still permits the service's internal steps.

The generated identity covers the model declaration, the Swift emitted for
it, and the shared types and libraries the model uses. In a composition it
also covers the plugin's Swift helpers because handlers can call them.
Diagnostic file paths and line numbers stay available for reports without
changing that identity. The runtime includes the qualified model name, build
mode, integer width and identities of directly owned members. A linked
child contributes its validated behavior through its wiring. A change to
the child's private code first requires rechecking that child.

The checker decides whether a stored result covers the requested settings,
starts, inputs and observations. If the identity is missing, a projection
cannot be restored, or the behavior cannot be validated, it must obtain fresh
evidence. The generator never explores a model to compute its identity. For
a returning action, the checker receives its reply from the same call that
produced the successor.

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

A public invariant selector uses the Swift property name. The checker and the selector call the same generated accessor, which reads the authored getter. A state query on a configured model needs actual settings to load that getter. See the [authoring guide](AuthoringGuide.md).

The compiler also runs some engine machines (dependency order, strongly connected components and others, in `SwiftTLA/Engine`). These are generated from the models in `SwiftTLAEngineModels` by `scripts/generate-engine-machines.sh`.

## Diagnostics

`CompilationDiagnostic` reports a model error with a path into the model and, where one is known, a source offset. `SourceParseDiagnostic` reports a parse error with a source range. Gate diagnostics use the file and UTF-8 range of the source expression or declaration. A missing target binding prevents `#check` from compiling.

## Entry points

- `@TLAModel` runs the declaration pipeline through `SwiftTLAModelExpansion`. The `SwiftTLAGate` build plugin checks the target and its direct imports. When a model needs declarations from another file, the macro keeps storage and private operations in the declaring type. The build tool emits the operations that need the resolved declarations in an extension in the same target. Swift type-checks them together. The same checked model supplies TLA+ export.
- `swifttla-generate` runs it outside the compiler to generate the engine machines.
- `swifttla-export` reads a whole target and writes the module, configuration and formal names for each checked model.
- `tlc-validate` verifies the compiled comparison artifact and applies the scenario settings before calling Export. See [independent validation](FiniteGraphComparison.md).
