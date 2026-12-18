# SwiftTLA Repository Rules

## Philosophy

Every agent and contributor follows this philosophy and judges designs, plans, code and reviews by it. When a rule below seems to conflict with it, raise the conflict instead of choosing silently.

**Write your state machine in Swift. Check it. Ship it.**

We want developers to encounter SwiftTLA and have the same reaction that good SwiftUI code inspires.

*I cannot believe this is ordinary Swift.*

Then discover that it really is.

### Our principles

1. **The machine you check is the machine you run.**
   One authored model. One resolved program. Specialized Swift execution and independently checkable formal output.
2. **Fully support less of Swift.**
   A small, precisely understood vocabulary is more valuable than an approximate interpretation of arbitrary Swift. Reject what we cannot faithfully represent.
3. **Make invalid states impossible to represent.**
   Use Swift's type system, ownership and compiler diagnostics wherever they eliminate mistakes. Before adding a validation check, ask whether a better representation would make it unnecessary.
4. **Resolve meaning once.**
   Every semantic decision has one owner. Never discard information that a later compiler pass will need to rediscover.
5. **Generate the model. Ship the machinery in the library.**
   Generate specialized transitions, predicates and state access. Share common execution, checking and reporting infrastructure.
6. **Delete before abstracting.**
   The best implementation is often the one we no longer need. Every replacement should retire the machinery it supersedes.
7. **Trust through independent evidence.**
   Challenge the compiler with independent formal execution, hand-derived expectations, adversarial examples and deliberate mutations. Two implementations agreeing can still mean both are wrong.
8. **Be precise about what we know.**
   Distinguish exhaustive, bounded, projected and probabilistic results. Preserve the difference between what happened and what the developer expected.
9. **Make correctness part of ordinary development.**
   Find defects during development, explain them at the authored Swift location, provide executable counterexamples and make verification fast enough to use routinely.
10. **Measure cleverness against simplicity.**
    A sophisticated technique earns its place by improving correctness, performance or maintainability. Be willing to discard beautiful ideas that fail that test.

## Host Safety

- Hosted GitHub Actions in this repository are the admission authority: `ci.yml` and `validation-pipeline.yml` (see [Production readiness](Documentation/ProductionReadiness.md)). Changes to `.github/`, the case registry, and the tool pins need code-owner review (`.github/CODEOWNERS`).
- Run repository scripts needed for the requested work without asking for per-command approval. This includes `scripts/generate-engine-machines.sh`, its `--check` mode and the builds those scripts perform. Use the guarded entry point when it covers the operation. Keep memory and concurrency guards enabled.
- Local validation is diagnostic-only. Use `scripts/local-validation.sh` for `static`, `port-build` for the local corpus CLI, a focused `swiftpm-test <filter>`, or a focused `xcode-test <identifier>`.
- `scripts/local-tlc-compare.sh <case-id>…` compares the native graph with pinned TLC on SwiftTLA’s generated TLA+ for each selected case. Comparison against the original published model requires the separate upstream route. It builds the corpus CLI through the wrapper. Run it before merging a change to lowering, the emitter or the TLA+ renderer, and state the cases and results in the pull request.
- Focused Xcode checks on distinct packages can overlap with private DerivedData. The wrapper serializes checks of the same package and allows up to one heavy validation job per logical CPU, reserving one CPU for other work on multicore hosts. An exclusive holder of the repository-wide Xcode lock waits for all active Xcode checks and blocks new ones. Additional slots require enough current memory headroom for another guarded process tree. Product SwiftPM builds and tests serialize on their worktree’s product cache. Heavy jobs share capacity slots. Static checks take a worktree-local lock. Keep the per-process-tree and system memory guards enabled. Do not invoke local `swift test`, `xcodebuild test`, `make ci*`, TLC, or broad compiler/test commands directly.
- When the owner asks to see or try an example app or a product executable on their Mac, build it in a clean worktree and launch it: a windowed example through its Tuist project (`Examples/ApplePlatformExamples/Apps`, `tuist generate`, then `tuist xcodebuild build`), anything else with `swift build -j 4`. That request is the authorization; do not ask again for the exact command. Tests, TLC and whole suites still go through the wrapper.
- Ask for explicit authorization before running a direct build, test or TLC command outside these routes unless the owner has already authorized it.
- These rules protect the owner's Mac. In a disposable Linux cloud container (not the owner's machine), where the macOS-only wrapper cannot run, direct `swift build` and `swift test` are allowed with CI's flags: `--configuration debug -Xswiftc -assert-config -Xswiftc Debug -Xswiftc -warnings-as-errors`. They stay diagnostic-only; hosted CI remains the admission authority. TLC and `make ci*` still need explicit authorization there.

## Lint

- Turn on the commit hook in each clone: `git config core.hooksPath .githooks`. It runs SwiftLint on `Sources/` with CI's configuration and baseline, and rejects a commit that adds a violation.

## Working Rules

- One pull request at a time for each area of the code. Turn auto-merge off before you change a pull request's base branch: a base without required checks merges at once.
- Read the real code before you model it or list it as work. A model of a runtime component is checked line by line against that component before it is wired in.
- Before merging a change to lowering, the Swift emitter or the TLA+ renderer, run `scripts/local-tlc-compare.sh` on several cases and state the cases and results in the pull request.
- A bug found in generated Swift or generated TLA+ stops other work until the compiler is fixed, with a test that fails first. Do not edit a generated file or reshape a model to avoid it.
- When a problem appears, stop and question it before you plan a fix. A failing test, a timeout or a slow run is first a question: why does this happen, and should it happen at all? Compare against what the design says must be true. For example, a native check that is slower than TLC is a bug, not a slow case. Name the assumption behind the symptom and check it in the code or with a measurement. Prefer the systemic fix: treat the sickness, not the symptom. Fix the cause once, where every case benefits, rather than patching each case that shows it. Propose exemptions, longer limits, skips or workarounds only after the cause is known and cannot be fixed.
- A background run with a time limit must stop its whole process tree, not only the parent.
- A deletion must not lose a row of the seed table (`scripts/seeds.py`).

## One Way

- Author models as `@TLAModel` structs. Use `@Action` for independent transitions and `@Process` for ordered turns. Mark each method the process awaits `@Step`: it is `private`, and only the process and its procedures await it. Each awaited step is one atomic transition. Use `Progress` and supported typed return values to select the next turn. Use `@Procedure` for framed calls. Keep application state explicit and let the compiler own process positions and procedure frames. Retain the execution and export checks when migrating historical builder fixtures.
- There is one way to do each job. One pipeline (`Sources/SwiftTLACompiler`, run in order by `Driver/Pipeline.swift`), one Swift generator (`SwiftEmitter`), one TLA+ emitter (`TLAEmitter`). A second route to the same output is removed, not kept beside the first.
- SwiftTLA owns the meaning of the formal program. TLAPlusSyntax owns its written representation. Keep the resolved program and generated declarations structured until a source-file or textual API boundary. Serialize once. Follow the [formal syntax migration](Documentation/Design.md#formal-syntax-ownership) for TLA+, PlusCal and TLC configurations. Use the syntax library for new syntax work and retire handwritten paths as each replacement passes independent checks.
- Every substantial algorithm in SwiftTLA is a SwiftTLA model in `Sources/SwiftTLAEngineModels`, checked by TLC, and the product runs the Swift generated from it. Compiler passes are not required to be models.
- One question gets one model. Before you write a new engine model, check whether an existing one answers the question. If one does, call it or extend it. If you add a model, say why no existing one fits.
- A generated machine holds one body for each step. The run loop, `send` and the checker all call that body. The checker does not have a copy of its own.
- Speed comes from making the one path faster, never from a second path.

## Kept On Purpose

These stay as they are, each for the reason given. A change that turns one of them into a model, or removes it, updates this list in the same pull request.

- **Compiler passes stay hand-written Swift** (parser, desugaring, linker, lowerer, type checker, specializer and the three emitters; see [the compiler](Documentation/Compiler.md)). This includes the algorithms inside them: type inference and joins, expression rewriting, argument membership and function inlining. They work on the compiler's own types, the type tree (`CompiledValueType`) and the expression tree (`IRExpr`, about 85 cases, with value and identity payloads). A model cannot name those types. It would need its own copy of each type and a conversion at every call, which is the mirror pattern that "One Way" forbids. Type joins also run inside the type checker's inner loops, where a machine per call would cost speed. Recursive data in models (enums with payloads) does not change this. Revisit only if the compiler's own types become model types. A pass still follows "Compiler Passes and Validation" below.
- **`MachineSimulator`**: a random walk is a different job from exhaustive checking, not a second checker.
- **`swifttla-generate`**: the bootstrap driver that runs the macro expansion outside the compiler, so the engine machines can be generated and committed. It links the same model and declaration expansions as the two compiler plugins, so every macro runs the same code. Only the one-line macro types are declared twice: swift-syntax finds a macro by the type's full name (`SwiftTLAModelPlugin.ModelMacro`), so the plugin module must declare them, and an executable cannot be imported. `MacroExpansionHost` holds the generator's copies. A test checks that the macro declarations, the plugin's list and the host's table name the same macros with the same roles and conformances, and the two hosts behave the same.
- **The macro roles**: one generator, split across roles because a member macro cannot write into nested types.
- **`SwiftTLADirect`**: a trial of checking a model by running its own compiled methods, with no generated machine ([design](https://claude.ai/artifact/3V6BHP2eJ82n6ctxLVYFeL)). It is a second route on purpose while the trial runs. It depends on nothing else in the package and no product code depends on it. The trial ends in one of two ways: this route replaces the generated machine, or this target is deleted.
- **The PlusCal renderer**: a different output language, built on the same expression renderer as the TLA+ export.

## PlusCal Fidelity

- Every algorithm construct is a PlusCal or TLA+ construct and obeys its restrictions. Our exported PlusCal is then valid by construction, and Lamport's translator is an independent witness of what the compiler means.
- SwiftTLA may be stricter than PlusCal. It is never looser: it never accepts a model whose exported PlusCal the official translator rejects. A model whose PlusCal the translator accepts must still compile.
- Before you add or change an algorithm construct, find its row in the [PlusCal mapping](Documentation/ModelAuthoring.md#pluscal-mapping) and keep the row true. A construct without a row is not added.

| SwiftTLA | PlusCal / TLA+ | Rules inherited (manual section) |
|---|---|---|
| `@Action` | Independent TLA+ action | Argument domains and guards control enabledness. Independent actions have no process position. |
| `@Process` with an optional `@In` parameter | Sequential algorithm body or process family | The family has a fixed finite population. The compiler derives positions from the authored control flow. |
| Awaited `@Step`, including `Progress` or an awaited predicate | One labeled atomic step and its control transfer | Each variable is assigned at most once on an emitted PlusCal control path. Preserve the order and failures of authored evaluations. A control transfer ends its path (3.7). |
| `@Procedure` | `procedure`, `call`, `return` | A call sets the callee's parameters and locals in a frame. Call at the end of the turn, with `await` for an `async` procedure. Return resumes the caller's continuation. PlusCal procedure locals initialize with `=` (3.4, 3.7). |
| Synchronous mutating helper | Inline statements in the caller’s turn | A helper is nonrecursive and has no result. Its body introduces no labels, loops or control transfers (3.5). |
| Pure Swift helper function | Operator in the `define` block | The helper has no label or procedure call. Global reads refer to the start of the step (3.6). |
| `switch` with payload bindings in a helper | `CASE v.tag = "c" -> LET x == v.values[i] IN e [] ...` in the operator | Cover every case. The expression introduces no label or call (3.6). |

Use `plusCalBundle()` on a rendered model when its algorithm route supports that export. The configured TLA+ bundle covers the supported formal export independently of PlusCal availability.

## Types First

- SwiftTLA uses Swift's type system to make TLA+ better. For each feature, ask what a Swift type can prove, so that TLC has less to check or checks more soundly. See [types first](Documentation/ModelAuthoring.md#types-first).
- Types carry structure and proofs about structure: which values exist, which operations a value supports, which steps and claims belong to which model. A fact the type checker proves is not checked again at run time or by TLC unless the check is an independent witness of the translation.
- The search stays in the generated machine and in TLC. No computation in the type checker: no type-level arithmetic or search, nothing undecidable, nothing whose failure is an unreadable type error.
- A type-derived reduction or domain is computed once by the compiler and used by native checking and the TLA+ export alike. It is never a second path, and it never rejects a valid model.

## Typed Boundaries

Treat string-keyed and otherwise untyped data as a guarded boundary.

- Do not expose raw `[String: TLAValue]` maps through application-facing public APIs.
- Keep raw TLA maps inside the formal engine, parser, renderer, or serialization boundary.
- At a public boundary, use a typed model API or a dedicated projection type that owns the raw map.
- A projection must validate keys and values before it returns typed data.
- Do not index a raw state map at an application call site.
- Use generated `State` and `Action` types for application code.
- Name any unavoidable raw-TLA conversion explicitly. Do not present it as normal application state.

## Concurrency

- All public SwiftTLA values and generated APIs must have compiler-checked `Sendable` conformance.
- One exception: the effect session (`TransitionEffectSession`) is not `Sendable`, and neither is the closure it holds to receive an enum of effects. Both stay on the actor that connected the session.
- Do not use `@unchecked Sendable` in repository-owned source or tests.
- SwiftTLA model state is value data only. Do not add arbitrary instance storage to a model declaration.

## Compiler Passes and Validation

- A compiler pass (parser, lowerer, type checker, renderer, emitter) is a pure function: `func pass(Input) throws -> Output`. This applies to new passes and to any pass a change touches.
- A pass has no shared mutable session and no fields set from outside. It returns or throws its errors; it does not store them for a caller to read.
- Nothing in a pass's output comes from source offsets, clocks, UUIDs or object identity. Compiling the same model twice gives byte-identical output.
- A pass has no side-channel output for tooling: no receipts, captures or encoded comments.
- Validation depends on the compiler; the compiler never depends on validation. Product code has no flag, hook or type that exists only for a check.
- A check compares meaning against an independent witness (a hand-written expectation, the reference interpreter, TLC, plain Swift arithmetic). Do not add a check that compares the compiler's output with a second copy of the same generator, or with its own text.
- No check may reject a valid model in a user's build.
- Runtime and checker components that are state machines are candidates for a SwiftTLA model checked by TLC, with the implementation tested against the model step for step. Do not force a compiler pass into state-machine form.

## Model Authoring

- Apply the [language design rules](Documentation/ModelAuthoring.md#language-design-rules) to product APIs, examples, and ports. Declare shared application state as stored properties on the model struct. Keep process and procedure locals in their lexical scope. Use `@Control` for persistent control storage that belongs in the complete snapshot.
- Keep `Var`, `Variable`, and `Action` in the formal core for generated code, imported TLA+ modules, and parity fixtures. Do not introduce them as a second public authoring style.
- Remove compatibility spellings instead of preserving them. Migrate repository callers in the same change.

## Test Naming and Cleanliness

- Name each test suite file after its suite. Keep shared fixture declarations in separate fixture files.

- Name a test suite and its cases for the behavior or compiler contract they prove, not for the implementation type, temporary migration, or refactor that introduced them.
- An upstream model name may appear only to identify the canonical corpus owner. Pair it with the tested contract, for example `VoteProofCorpusRenderingTests`, not `VoteProofMigrationTests`.
- Each implementation phase includes a Ponytail review and a cleanliness pass: delete obsolete paths, migrate callers, and reject compatibility shims, duplicate witnesses, and stale generated evidence.
