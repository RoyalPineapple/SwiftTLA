# Compiler design

SwiftTLA is a Swift-native DSL for state machines. It generates native Swift
implementations, checks those same implementations, and exports equivalent TLA+
for independent TLC validation. It is not a Swift spelling of arbitrary raw TLA+.

```text
Typed Swift DSL
      ↓
Resolve and validate once
      ↓
Typed model
      ├── Native Swift generation
      │       ├── Application execution
      │       └── Swift model checking
      └── TLA+ export
              └── Separate TLC validation
```

## One semantic pipeline

The model’s `State` and `Action` declarations supply the Swift types used by
`#spec`. Use the [language design rules](DSLDesign.md#language-design-rules)
when choosing the authoring surface for an operation. Resolve lexical bindings,
types, control flow, and declarations once. Preserve that information in the
typed model consumed by both code generation and export. Backends must not
reconstruct types or independently reinterpret the source specification.

Application execution selects generated transitions. Swift model checking
explores all generated successors and evaluates generated properties. They use
the same Swift transition functions, including guards, ordered assignments within atomic steps,
choices, checked arithmetic, constraints, and failures. An expression interpreter
is not a second implementation of Swift model checking.

An exploration key includes the complete execution state, including control
locations and procedure storage. The application-facing `State` can omit those
implementation details; the generated `Snapshot` cannot. Equal application
projections alone do not establish equal execution states.

## Independent validation

TLC runs only in separate validation infrastructure. Applications and Swift
model checking must not invoke it. Tests of the validation protocol may use
recorded data and process fixtures without executing TLC. Exception today:
three tests in `Tests/SwiftTLATests` (two in `PublicActionExpectationTests`,
one in `TransitionEffectDeliveryTests`) run pinned TLC when
`FINITE_GRAPH_TOOL_ROOT` is set. The `swift-test-suites` CI job sets it; without
it, those tests are skipped.

The product owns the DSL, compiler, generated Swift machine, TLA+ output, and
native checker. `Sources/SwiftTLA` holds the runtime, the compiler middle end,
the TLA+ renderer, and the native checker. `Sources/SwiftTLANativeCompiler`
holds the syntax parser (`SpecParser*`) and the Swift emitter
(`NativeSwiftEmitter*`), with shared source and output helpers in
`Sources/SwiftTLACompilerSupport` and model expansion in
`Sources/SwiftTLAModelExpansion`. `Sources/SwiftTLAPlugin` holds only the macro
entry points. A consumer
can build and check a generated machine using only the `SwiftTLA` and
`SwiftTLAMacros` products. `Sources/UpstreamParity/Conformance`, the TLC bridge,
and CI consume product outputs to establish independent agreement; they own
upstream inputs, evidence comparison, caches, and retained results. They must
not define a model's transitions or property outcomes, or add case-specific
behavior to obtain parity. One bounded exception exists today: seven upstream
cases are compared only after a port-declared rename or tuple-to-record
rewrite of the upstream TLC states. The rewrites are declared in
`Ports/Sources/PortRegistry/PublishedPorts.swift`, keep every value, and are
listed in [the validation pipeline](FiniteGraphComparison.md#what-a-match-does-not-mean).
Other per-case data (comparison mode, state limits, timeouts, community-module
imports) selects how a case is run, not what its states mean. The dependency
is one-way. An evidence format may be shared, but transition and property
evaluation may not be shared between the native checker and TLC. Removing parity jobs removes external proof, not
the ability to generate and check machines.

For each DSL model and finite configuration, derive native exploration, TLA+
export, state mappings, and canonical comparison data automatically. Compare
initial-state sets and complete labeled transition graphs, together with invariant
violations, deadlocks, and temporal-property results. Preserve fairness,
stuttering, and termination semantics. State counts alone are not equivalence.

Generate actionable mismatch traces. Timeouts, truncated exploration, unsupported
constructs, missing data, and decoding failures are failures or incomplete
results, never successful validation. Complete graph construction alone is not a
verdict about safety or temporal properties. Finite comparisons provide evidence
for the tested configurations, not a universal proof of compiler correctness.

## Corpus membership

The target is every TLC-marked family in the **Validated Examples** table of
[`tlaplus/Examples` at `ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10`](https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/README.md),
including applicable modules and TLC configurations within each family.
Membership comes from that pinned upstream source, never the Swift implementation
registry. “Other Examples” are excluded. At this pin, Einstein's Riddle, TLA+
Level Checking, and Condition-Based Consensus have no TLC model and are excluded.

There are 78 required families. Track three independent gaps: missing Swift
implementations, incomplete variants/configurations, and missing native/TLC
equivalence evidence. A source file, simplified port, or one passing configuration
does not establish whole-family coverage. Features required by the corpus are
implementation work; they do not justify removing families from the target.

## Current migration boundary

Generated machines expose their complete typed snapshots and all native
successors. `MachineValidator` checks them as a typed event stream; only its
exhausted result establishes complete exploration. `ReachabilityGraph` retains a
complete graph for callers that need topology or traces. Both evaluate generated
assumptions, invariants, and termination guards without TLC.
Native temporal analysis evaluates generated predicates over the completed graph and uses the declared fairness conditions.
Supported refinement checks use generated abstract transitions and generated state mappings.
Independent TLC comparisons cover the registered finite cases and model-owned scenarios.
Full DSL support, corpus coverage, and complete independent validation remain outstanding.

The temporal and symmetry conformance checks explore generated native machines.
The package-only `ModelChecker` and compiled-state evaluator remain for
formal-core compiler fixtures, including imported TLA+ modules; the parser also
uses the evaluator at compile time for closed configuration expressions. They
are not an application API, a native-checking fallback, or an independent
implementation selected by a generated model. Formal calls remain serialization
data for TLC action labels, not instructions for generated execution.
The replacement and deletion requirements in `DSLDesign.md` remain part of completion.

## Backstop

This section records the assurance design and, for each part, what exists now.

The syntax parser (`SpecParser` in `SwiftTLANativeCompiler`) is meant to hold
the meaning of `#spec`. Today `#spec` expands to runtime result-builder calls,
and `@TLAModel` parses the same closure with the syntax parser, so two code
paths produce a source model; see the [vocabulary](Vocabulary.md#compiler-path).
The two paths build differently shaped specifications for models with sets,
enums or records (`FrontEndAgreementTests` records this as a known issue).

The in-repository validation pipeline is the release gate, by owner decision;
it replaces the external `SwiftTLA-ValidationEvidence` admission repository.
The cadence is: tests and five fast cases on each pull request, the full
matrix and the whole of `ci.yml` nightly on `main`, and the full matrix on
demand for a release. See [Production readiness](ProductionReadiness.md).

Five layers, each catching what the others miss:

1. **Construct ledger tied to CI tests.** Partly exists.
   `Verification/Ledger/constructs.json` lists the language constructs and the
   tests that guard them. `construct-ledger.yml` checks its schema, that every
   named test exists, and that the generated `STATUS.md` is current. Many rows
   name no test yet, and CI does not yet check that the named tests passed.
2. **Executable reference semantics with random differential tests**
   (reference interpreter against generated Swift machine against TLC on the
   export). Not in the repository. The package-only `ModelChecker` and
   compiled-state evaluator are older interpreters, not this reference semantics.
3. **Corpus comparison.** Exists: the
   [independent validation pipeline](FiniteGraphComparison.md) over the
   registered cases, as a five-case smoke check on pull requests and the full
   matrix nightly.
4. **In-compiler validation, behind a build flag and reporting coverage.**
   Partly exists. The compiler and emitter run self-checks (for example
   `StraightLineAssignmentCheck`, called from `ProgramResolver`, and the
   emitter's checks of its own generated Swift). They are always on, with no
   build flag. `TranslationValidationCoverage` records which actions the
   resolved-assignment check and the rendered-action check validated; the other
   checks report no coverage.
5. **Machine-checked lemmas.** Exists for part of the proof corpus. The proof
   jobs run nightly and on manual runs, over the top-level
   `Verification/Semantics/*.tla` modules and, staged with their imports, the
   modules under `LanguageArgument/`, `AtomicScheduler/` and `CompilerOutput/`.
   They are diagnostics and do not gate a merge.

Four rules apply to every layer:

- No silent skips. A check that does not run reports that it did not run.
- Names match mechanisms. Use "proof" or "certificate" only where a prover ran.
- Status is generated from CI results, not written by hand. The coverage
  ledger (`Verification/UpstreamExamples/coverage.json`) is still hand-written.
- A pull request cannot weaken the checks that gate it (workflows, the case
  registry, tool pins) without separate review. `.github/CODEOWNERS` names the
  owner for those paths; it binds only once branch protection requires
  code-owner review, which it does not yet.
