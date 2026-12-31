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
   Challenge the compiler with independent formal execution, hand-derived expectations, adversarial examples and failing models. Two implementations agreeing can still mean both are wrong.
8. **Be precise about what we know.**
   Distinguish exhaustive, bounded, projected and probabilistic results. Preserve the difference between what happened and what the developer expected.
9. **Make correctness part of ordinary development.**
   Find defects during development, explain them at the authored Swift location, provide executable counterexamples and make verification fast enough to use routinely.
10. **Measure cleverness against simplicity.**
    A sophisticated technique earns its place by improving correctness, performance or maintainability. Be willing to discard beautiful ideas that fail that test.

## Host Safety

- Hosted GitHub Actions in this repository are the admission authority: `ci.yml`. `validation-pipeline.yml` belongs to the TLC comparison tool, whose home the owner has not decided yet. Changes to `.github/`, the case registry, and the tool pins need code-owner review (`.github/CODEOWNERS`).
- Run repository scripts needed for the requested work without asking for per-command approval. This includes `scripts/generate-engine-machines.sh`, its `--check` mode and the builds those scripts perform. Use the guarded entry point when it covers the operation. Keep memory and concurrency guards enabled.
- Local validation is diagnostic-only. Use `scripts/local-validation.sh` for `static`, `port-build` for the local corpus CLI, a focused `swiftpm-test <filter>`, or a focused `xcode-test <identifier>`.
- Comparison tool (the owner decides its home): `scripts/local-tlc-compare.sh <case-id>…` compares the native graph with pinned TLC on SwiftTLA’s generated TLA+ for each selected case. It builds the corpus CLI through the wrapper. Running TLC needs the owner's explicit authorization.
- Focused Xcode checks on distinct packages can overlap with private DerivedData. The wrapper serializes checks of the same package and allows up to one heavy validation job per logical CPU, reserving one CPU for other work on multicore hosts. An exclusive holder of the repository-wide Xcode lock waits for all active Xcode checks and blocks new ones. Additional slots require enough current memory headroom for another guarded process tree. Product SwiftPM builds and tests serialize on their worktree’s product cache. Heavy jobs share capacity slots. Static checks take a worktree-local lock. Keep the per-process-tree and system memory guards enabled. Do not invoke local `swift test`, `xcodebuild test`, `make ci*`, TLC, or broad compiler/test commands directly.
- When the owner asks to see or try an example app or a product executable on their Mac, build it in a clean worktree and launch it: a windowed example through its Tuist project (`Demo/MacApps/Apps`, `tuist generate`, then `tuist xcodebuild build`), anything else with `swift build -j 4`. That request is the authorization; do not ask again for the exact command. Tests, TLC and whole suites still go through the wrapper.
- Ask for explicit authorization before running a direct build, test or TLC command outside these routes unless the owner has already authorized it.
- These rules protect the owner's Mac. In a disposable Linux cloud container (not the owner's machine), where the macOS-only wrapper cannot run, direct `swift build` and `swift test` are allowed with CI's flags: `--configuration debug -Xswiftc -assert-config -Xswiftc Debug -Xswiftc -warnings-as-errors`. They stay diagnostic-only; hosted CI remains the admission authority. TLC and `make ci*` still need explicit authorization there.

## Lint

- Turn on the commit hook in each clone: `git config core.hooksPath .githooks`. It runs SwiftLint on `Sources/` with CI's configuration and baseline, and rejects a commit that adds a violation.

## Working Rules

- One pull request at a time for each area of the code. Turn auto-merge off before you change a pull request's base branch: a base without required checks merges at once.
- Read the real code before you model it or list it as work. A model of a runtime component is checked line by line against that component before it is wired in.
- Comparison tool (the owner decides its home): before merging a change to lowering, the Swift emitter or the TLA+ renderer, run `scripts/local-tlc-compare.sh` on several cases and state the cases and results in the pull request.
- A bug found in generated Swift or generated TLA+ stops other work until the compiler is fixed, with a test that fails first. Do not edit a generated file or reshape a model to avoid it.
- Never hand-edit the generated engines in `Sources/SwiftTLA/Engine`. Change the engine model in `Sources/EngineModels` and regenerate with `scripts/generate-engine-machines.sh`; CI checks the result with `--check`.
- When a problem appears, stop and question it before you plan a fix. A failing test, a timeout or a slow run is first a question: why does this happen, and should it happen at all? Compare against what the design says must be true. For example, a native check that is slower than TLC is a bug, not a slow case. Name the assumption behind the symptom and check it in the code or with a measurement. Prefer the systemic fix: treat the sickness, not the symptom. Fix the cause once, where every case benefits, rather than patching each case that shows it. Propose exemptions, longer limits, skips or workarounds only after the cause is known and cannot be fixed.
- A background run with a time limit must stop its whole process tree, not only the parent.
- Test behavior with real inputs, invalid source, failing models, replay fixtures and independent TLC comparisons. Do not patch product code to inject defects, even in a disposable build. When deleting an implementation, preserve its behavioral coverage at the remaining public boundary.

## One Way

- Author a model in one way: a plain Swift struct marked `@TLAModel`, with state in `private(set) var` properties. The generated machine runs the author's own compiled methods. A model has three kinds of method:
  - `@Action`: an input. The application sends it; the checker tries it in every state.
  - `@Process` schedules internal work. A private mutating instance process groups each synchronous region into one atomic turn. A private static process orders turns. Both are `async throws`. A private synchronous `@Step` gives an awaited turn a deliberate boundary and name. Only a process or its async procedures can await it. A linked value call suspends the caller until its result is delivered. The caller resumes in a separate turn.
  - A plain `func`: a helper. Plain Swift recursion, local functions and closure parameters are allowed.
- The model words are macros: `try #when(condition)` (or `try #when(condition, "reason")`, a string literal the app gets in the refusal and the model ignores), `let x = try #oneOf(values)`, `#anyOf(values)` for starting values, `#choose(from: values) { test }`. Every other operator keeps its Swift meaning; a Swift trap is a finding.
- Outputs are the cases of an `@Outputs` enum, and only an enum. Claims are computed properties (`@Invariant`, `@Reachable`, `@Eventually`, `@AlwaysEventually`, `@EventuallyAlways`, `@LeadsTo(from:)`, `@Temporal` until its users move, `@Constraint`, `@ActionConstraint`, `@Assumption`, `@StateView`, `@Symmetry`, `@Refinement`), named by the property; `@TLAName` renames. Fairness is `@Fair`, `@Fair(.strong)`, `@Fair(.each)`, `@Unfair` or a `@Fairness` group.
- Configuration is plain `let` fields whose value is always given. `@In(values)` gives a parameter, or a field that needs one, a finite domain.
- Models are checked together by holding them as members of one model, each marked `@Owned` (part of the model: its outputs are taken inside the same step) or `@Linked` (runs on its own: accepts one-way `$member.send` and typed process requests, with outputs and returns in flight; its inbox and outbox each hold `@Linked(capacity:)`, default 1). Each member's outputs go to one `@Outputs(of:)` method, a plain exhaustive `switch`; a case that only breaks drops them. A constructor declares one instance. A typed `@Linked` requirement binds to its owner's projected role and uses that instance's queues. A process awaits a value action through the bound role. Preserve its exact caller, copy lifetime, family and call site through checking, running, export and replay. Claims may read only their own and owned state or observations from delivered messages. The model's inputs are its own `@Action` methods. See [Checking machines together](Documentation/CheckingMachinesTogether.md).
- A model is checked in a Swift Testing test: `let report = try await #check(Model.self)`, then `#expect(report…)`. There is no other check entry point for authors.
- SwiftTLA writes TLA+ for a separate comparison tool and never reads TLA+. It neither authors nor emits PlusCal as a product feature, and the library does not ship or depend on TLC.
- Read SwiftTLA models through Gate, share decisions in CheckedModel, generate Swift through SwiftEmitter and write formal modules through TLAExport. Retire a superseded path when the last caller moves.
- SwiftTLA owns the meaning of the formal program. TLAPlusSyntax owns its written representation. Keep the resolved program and generated declarations structured until a source-file or textual API boundary. Serialize once. See [formal syntax ownership](Documentation/Design.md#formal-syntax-ownership).
- Every runtime decision and every substantial algorithm in SwiftTLA is a SwiftTLA model in `Sources/EngineModels`, and the product runs the Swift generated from it. The hand-written runtime only carries out the model's answers (for a model with members, `SystemScheduling` decides and `SystemSnapshot` executes). Compiler passes are not required to be models.
- A model is used through its actions, never its static rules alone. The product runs an engine model's own `@Action` and `@Process` steps. Calling its static helper functions while the actions that describe the loop run only in tests leaves the checked model and the running code as two versions of one decision.
- One question gets one model. Before you write a new engine model, check whether an existing one answers the question. If one does, call it or extend it. If you add a model, say why no existing one fits.
- A generated machine holds one body for each step. The run loop, `step`, `send` and the checker all call that body. The checker does not have a copy of its own.
- Speed comes from making the one path faster, never from a second path.

## Kept On Purpose

These stay as they are, each for the reason given. A change that turns one of them into a model, or removes it, updates this list in the same pull request.

- **Compiler passes stay hand-written Swift** (parser, desugaring, linker, lowerer, type checker, specializer and the emitters; see [the compiler](Documentation/Compiler.md)). This includes the algorithms inside them: type inference and joins, expression rewriting, argument membership and function inlining. They work on the compiler's own types, the type tree (`CompiledValueType`) and the expression tree (`IRExpr`, about 85 cases, with value and identity payloads). A model cannot name those types. It would need its own copy of each type and a conversion at every call, which is the mirror pattern that "One Way" forbids. Type joins also run inside the type checker's inner loops, where a machine per call would cost speed. Recursive data in models (enums with payloads) does not change this. Revisit only if the compiler's own types become model types. A pass still follows "Compiler Passes and Validation" below.
- **`MachineSimulator.run`** delegates to `Sampling.run` for random draws and evaluation of the authored model. `SimulationControl` owns sampled decisions. A partial walk cannot establish that a claim holds.
- **`swifttla-generate`**: the bootstrap driver that runs the macro expansion outside the compiler, so the engine machines can be generated and committed. It links the same model and declaration expansions as the two compiler plugins, so every macro runs the same code. Only the one-line macro types are declared twice: swift-syntax finds a macro by the type's full name (`SwiftTLAModelPlugin.ModelMacro`), so the plugin module must declare them, and an executable cannot be imported. `MacroExpansionHost` holds the generator's copies. A test checks that the macro declarations, the plugin's list and the host's table name the same macros with the same roles and conformances, and the two hosts behave the same.
- **The macro roles**: one generator, split across roles because a member macro cannot write into nested types.

## Types First

- SwiftTLA uses Swift's type system to make TLA+ better. For each feature, ask what a Swift type can prove, so that TLC has less to check or checks more soundly. See [types first](Documentation/ModelAuthoring.md#types-first).
- Types carry structure and proofs about structure: which values exist, which operations a value supports, which steps and claims belong to which model. A fact the type checker proves is not checked again at run time or by TLC unless the check is an independent witness of the translation.
- The search stays in the checker. No computation in the type checker: no type-level arithmetic or search, nothing undecidable, nothing whose failure is an unreadable type error.
- A type-derived reduction or domain is computed once by the compiler and used by native checking and the TLA+ export alike. It is never a second path, and it never rejects a valid model.

## Typed Boundaries

**Strings are only for text.** Text is what people read, Swift source, TLA+ names, and values that come from outside the program: a device id, command-line input, file contents. If the code knows every possible value, use a type: an enum, a key path or a typed id. Parse outside text into that type once, where it enters, and pass only the type on. Never put a kind into a name (`"$" + role`, `"_send_"`, a `hasPrefix` test), and never look something up by a name you built.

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
- One exception: the machine session (`MachineSession`, from `connect`) is not `Sendable`, and neither is the handler it holds to receive outputs. Both stay on the actor that connected the session.
- Do not use `@unchecked Sendable` in repository-owned source or tests.
- SwiftTLA model state is value data only. Do not add arbitrary instance storage to a model declaration.

## Compiler Passes and Validation

The reader in `Sources/GateCore` checks SwiftTLA declarations. `Sources/CheckedModel` holds the resolved semantics. The macro and standalone engine generator share Swift generation. `Sources/TLAExport` owns TLA+ modules, configuration and the name mappings used for comparisons. See [the compiler guide](Documentation/Compiler.md) for the passes still used by native generation. A missing or stale plugin record fails `#check` at its call, with the `plugins:` line to add: only the gate reads the whole module.

- A compiler pass (parser, lowerer, type checker, renderer, emitter) is a pure function: `func pass(Input) throws -> Output`. This applies to new passes and to any pass a change touches.
- A pass has no shared mutable session and no fields set from outside. It returns or throws its errors; it does not store them for a caller to read.
- Nothing in a pass's output comes from source offsets, clocks, UUIDs or object identity. Compiling the same model twice gives byte-identical output.
- A pass has no side-channel output for tooling: no receipts, captures or encoded comments.
- Validation depends on the compiler; the compiler never depends on validation. Product code has no flag, hook or type that exists only for a check. Exception: the checker's door, behind `@_spi(Checking)`, may carry what the checker and the testing module need to read a running model, such as each committed step.
- A check compares meaning against an independent witness (a hand-written expectation, the reference interpreter, TLC, plain Swift arithmetic). Do not add a check that compares the compiler's output with a second copy of the same generator, or with its own text.
- No check may reject a valid model in a user's build.
- Runtime and checker components that are state machines are candidates for a SwiftTLA model checked by TLC, with the implementation tested against the model step for step. Do not force a compiler pass into state-machine form.

## Model Authoring

- The [authoring guide](Documentation/AuthoringGuide.md) is the product definition in the owner's words, and the first thing an author reads. [Model authoring](Documentation/ModelAuthoring.md) is the reference behind it.
- Apply the [language design rules](Documentation/ModelAuthoring.md#language-design-rules) to product APIs, examples, and ports. Declare shared application state as stored properties on the model struct. Keep process locals in their lexical scope: a value one step hands to a later step is a `let` in the process function or a step's return value.
- Errors for authors are compile-time diagnostics in plain English, at the authored line.
- Remove compatibility spellings instead of preserving them. When a new spelling lands, delete the old one with its reader support and convert its callers and tests in the same change.

## Test Naming and Cleanliness

- Name each test suite file after its suite. Keep shared fixture declarations in separate fixture files.

- Name a test suite and its cases for the behavior or compiler contract they prove, not for the implementation type, temporary migration, or refactor that introduced them.
- An upstream model name may appear only to identify the canonical corpus owner. Pair it with the tested contract, for example `VoteProofCorpusRenderingTests`, not `VoteProofMigrationTests`.
- Each implementation phase includes a Ponytail review and a cleanliness pass: delete obsolete paths, migrate callers, and reject compatibility shims, duplicate witnesses, and stale generated evidence.
