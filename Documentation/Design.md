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

## Formal syntax ownership

SwiftTLA owns the meaning of the formal program. [TLAPlusSyntax](https://github.com/RoyalPineapple/TLAPlusSyntax)
owns its written representation. The goal is complete adoption across TLA+, PlusCal and TLC
configurations. Keep the program structured until it crosses a source-file or textual API
boundary. Serialize once.

Both compilers start from the same resolved `IRProgram`. SwiftTLA decides binding,
capture, formal identity, types, evaluation order, failure payloads, scheduling, generated
operators, property selection and fairness. The syntax library owns grammar, precedence,
parentheses, trivia, source locations, construction, traversal, rewriting and printing.
Keep SwiftTLA's integer encoding, failure types and semantic IR out of the syntax library.
Keep the configuration, dependency order, action labels and failure metadata on
`RenderedModule` throughout migration.

For example, adding TLC to an export consults the module's ordered import names. It must
work before and after a checking view removes the encoded integer helpers. A change to
line breaks or spacing must never change which modules the compiler thinks are imported.

### Migration inventory

| Surface | Typed construction and remaining source boundaries |
|---|---|
| Module frames and instances | `TLAModuleSource` holds parsed `DeclSyntax` sections for representable `CONSTANTS`, `VARIABLES`, `ASSUME` and definition declarations, and source sections for the rest. Mixed bodies preserve source sections and trivia at serialization. A module name is accepted where the parser reads it as one in a module header, so standalone `WF_` and `SF_` stay typed. Operator names, instance aliases and substitution names must parse as identifiers that are not built-in constants. Named `INSTANCE` declarations parse with ordered `WITH` operands. Invalid compiler-owned names produce a diagnostic. A legacy operand whose complete spelling cannot be represented in the syntax tree can keep the declaration as source. External module files pass through the bundle API. |
| Expressions and behavior | `TLAExpressionSource` builds a typed expression by parsing an interpolated `TLASourceTemplate` and checking that every operand is still one expression node, so the parser kept its grouping. Otherwise the spelling stays source. Explicit empty operator applications, some recursive `LET` and fold expressions, action failure and binding-history operators, and symmetry definitions also use source templates. `Init`, `Next` and `Spec` use parsed definitions for inline operands and preserve the existing layout for multiline, nested-junction or legacy clauses. |
| Configured integers | `ConfiguredInt64CheckingView` validates the exact helper block, visits parsed calls and wire tuples, and copies unrelated bytes. The compiler spells the nine local arithmetic declarations and parses each one. The mathematical checking view returns source. |
| PlusCal | `PlusCalEmitter` writes the algorithm as C-syntax source. Names must parse as identifiers and source expression operands must parse as expressions. `PlusCalTranslationSection` inspects existing typed declarations directly. If a legacy declaration cannot strictly parse, placement uses recovered declaration headings and identifier tokens while preserving its source. PlusCal emission retires with the `Algorithm` authoring form. |
| TLC configuration | `TLCConfiguration` spells each generated directive and checks that it parses as exactly that one directive with `Parser.parseConfigFile`. The right-hand side uses model-value syntax so a value such as `NEXT` stays distinct from a directive. Imported reference declarations that the parser cannot represent completely are copied verbatim during assembly. Reference behavior inspection rejects configurations with parse diagnostics. |

A complete module supplied to validation by an external producer uses `TLAModuleBundle.external` and retains its original module bytes and declared import edges. Changing its TLC configuration preserves that provenance.

Generated refinement names must be valid in a TLA+ definition. The linker resolves the target module and forwards the selected operator with a typed qualified reference. Mapping operands supplied as source cross the expression fragment boundary. A complete fragment becomes a typed substitution, including qualified operators within a nested expression.

[Corpus conformance](../Tools/SyntaxConformance/README.md) checks strict typed parsing
and exact byte reconstruction for roots and dependencies, with separate document and CFG checks.
For each family, compare the whole bundle from the same input, including ordered imports
and configuration. Require equal bytes where formatting is unchanged and explain every
difference. Check SANY and TLC independently, compare the complete configured labeled
graphs for affected finite cases and check selected failures, fairness and outcomes.
Swap two well-formed operands to show that a wrong binding is detected even if the
syntax remains valid. Remove the superseded path once those checks pass.

## Independent validation

TLC runs only in separate validation infrastructure. Applications and Swift
model checking must not invoke it. Tests of the validation protocol may use
recorded data and process fixtures without executing TLC. Tests guarded by
`pinnedTLCIsInstalled` run pinned TLC when `FINITE_GRAPH_TOOL_ROOT` is set.
The `swift-test-suites` CI job supplies the tools. Report skipped checks separately.

The product owns the DSL, compiler, generated Swift machine, TLA+ output, and
native checker. `Sources/SwiftTLA` holds the runtime, the compiler middle end,
the TLA+ renderer, and the native checker. `Sources/SwiftTLACompiler`
holds the syntax parser (`ModelParser*`) and the Swift emitter
(`SwiftEmitter*`), with shared source and output helpers in
`Sources/SwiftTLACompilerSupport` and model expansion in
`Sources/SwiftTLAModelExpansion`. The two plugin executables hold only macro
entry points. Libraries and shared types can import `SwiftTLADeclarations` and
use the declaration plugin without loading the model compiler. A consumer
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
[`tlaplus/Examples` at `e49bb98b42b19f73a9b9f449e6b6563a44156406`](https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/README.md),
including applicable modules and TLC configurations within each family.
Membership comes from that pinned upstream source, never the Swift implementation
registry. “Other Examples” are excluded. At this pin, Einstein's Riddle, TLA+
Level Checking, and Condition-Based Consensus have no TLC model and are excluded.

The [inventory](../Ports/Verification/UpstreamExamples/inventory.json) covers 80 families, 427 modules and 241 configurations. The [coverage ledger](../Ports/Verification/UpstreamExamples/coverage.json) records implementation and evidence separately. Track three independent gaps: missing Swift
implementations, incomplete variants/configurations, and missing native/TLC
equivalence evidence. A source file, simplified port, or one passing configuration
does not establish whole-family coverage. Features required by the corpus are
implementation work; they do not justify removing families from the target.

## Machines the compiler runs

Some algorithms inside the compiler are SwiftTLA models, and the compiler runs
the Swift generated from them. Each model is in `Sources/SwiftTLAEngineModels`;
`scripts/generate-engine-machines.sh` expands it into `Sources/SwiftTLA/Engine`,
where the runtime and the compiler call it. A pass numbers its inputs, runs the
machine to completion with `Model.run(_:)` (`TerminatingAlgorithm`), and maps the
numbers back. Today the lowerer orders variable initializations with
`DependencyOrder` (first ready in declaration order).
It orders actions by their ENABLED reads with `DependencyOrder` and closes
those reads with `ShortestTraceSearch` run with no goal from each action's
reads. `InitializationCertificate` certifies the resolved initialization plan;
it shares nothing with `DependencyOrder`, whose order it checks.
`ExpressionOutlining` numbers shareable expression trees with `ValueNumbering`.
The module linker finds the module closure and checks a bundle's closure with
`PostOrderClosure` (depth-first post-order from roots, or the first cycle),
takes each entry's sub-closure with `ShortestTraceSearch`, and folds the
visible symbols with `VisibleSymbols`. The export orders a module's own
definitions with `DependencyOrder` (once for the definitions declared before
the instances, once for those after), closes the imported modules and the
functions called against substituted initial state with `ShortestTraceSearch`
run with no goal, and chooses and orders the PlusCal `define` section with
`ShortestTraceSearch` and `PostOrderClosure` (`ExportGraph` in
`Driver/Compile.swift`). Every "is this function recursive"
question is one run of `StronglyConnectedComponents` through `CallCycles`: a
node is recursive when its component has more than one node or it calls
itself. The lowerer asks it for LET operators, the resolver for definitions
with an operator parameter (TLA+ has no such `RECURSIVE` operator), the export
for locals that stay in a `LET`, and the macro's helper reader for recursive
helpers. One model answers one question: `PostOrderClosure` stops at the first
cycle and records the edges it reads, while `StronglyConnectedComponents`
covers every node, for these call graphs and for the liveness checker.

The compiler therefore compiles the models of its own algorithms. The
committed machines are right for a tree when they are a fixed point: a
`swifttla-generate` built with them generates them again, byte for byte. CI
proves that with `scripts/generate-engine-machines.sh --check`. A wrong model
that reproduces itself is caught by its invariants (model tests and TLC tests)
and by the plain-Swift witness of each algorithm, which the tests compare with
the committed machine.

After a change to the emitter or the lowerer, run the script without
arguments. It regenerates, rebuilds with the new machines and regenerates
again, until nothing changes. If a regenerated machine does not compile, put
the committed ones back (`git checkout -- Sources/SwiftTLA/Engine`), fix the
change, and run it again: the committed machines always build the compiler as
long as the runtime API they call exists. Change that API in two steps: add the
new API and regenerate, then remove the old one.

## Current migration boundary

Generated machines expose their complete typed snapshots and all native
successors. `MachineValidator` checks them as a typed event stream; only its
exhausted result establishes complete exploration. It is the only exhaustive
search. `ReachabilityGraph` keeps the numbered graph its events describe, for
callers that need topology, traces, temporal or refinement results; `check`,
`checkReport` and `explore` build it, honouring a scenario's VIEW. The search
evaluates generated assumptions, invariants, and termination guards without TLC.
Native temporal analysis evaluates generated predicates over the completed graph and uses the declared fairness conditions.
Supported refinement checks use generated abstract transitions and generated state mappings.
Independent TLC comparisons cover the registered finite cases and model-owned scenarios.
Full DSL support, corpus coverage, and complete independent validation remain outstanding.

The temporal and symmetry conformance checks explore generated native machines.
The package-only compiled expression evaluator remains for compile-time
evaluation of closed configuration expressions and for formal export. It does
not enumerate states or actions, and it is not an application API, a
native-checking fallback, or an independent implementation selected by a
generated model. Formal calls remain serialization
data for TLC action labels, not instructions for generated execution.
The replacement and deletion requirements in `DSLDesign.md` remain part of completion.

## Backstop

This section records the assurance design and, for each part, what exists now.

The syntax parser (`ModelParser` in `SwiftTLACompiler`) holds the meaning
of `#spec`. `@TLAModel` and `CompiledModel` read the closure from source with
that parser, and the generated machine, the validation scenarios and the
exported TLA+ all come from that reading; see the
[vocabulary](Vocabulary.md#compiler-path). `#spec` still expands to runtime
result-builder calls, but no product output is derived from the value they
build, and nothing keeps that value in agreement with the parser.

The in-repository validation pipeline provides release admission for a chosen
commit. Product CI runs automatically on pull requests into `main` and pushes
to `main`. Prose-only pull requests skip the build and test jobs. The upstream
test suites and selected PlusCal corpus export require an explicit CI
dispatch. The independent case matrix, including temporal and symmetry
conformance in full runs, is also dispatch-only. See the [commands and
evidence requirements](ProductionReadiness.md#run-on-demand-checks).

Five layers, each catching what the others miss:

1. **Construct ledger tied to CI tests.** Partly exists.
   `Verification/Ledger/constructs.json` lists the language constructs and the
   tests that guard them. The documentation job in `ci.yml` checks the schema,
   named test declarations and the generated `STATUS.md`. This static page
   tracks the mapping. Product CI reports execution results separately.
2. **Executable reference semantics with random differential tests**
   (reference interpreter against generated Swift machine against TLC on the
   export). Not in the repository. The package-only compiled expression
   evaluator is a compile-time helper, not this reference semantics.
3. **Corpus comparison.** Exists: the
   [independent validation pipeline](FiniteGraphComparison.md) over the
   registered cases. Dispatch a focused candidate comparison for one case or
   a family, or dispatch the full matrix for the selected revision.
4. **In-compiler validation, behind a build flag and reporting coverage.**
   Not in the repository. The compiler used to re-derive the text it had just
   emitted and compare the two spellings, always on, and rejected a valid model
   when they differed. Those checks were removed. The emitter still parses the
   Swift it emits and reports a syntax error as a code generation failure.
5. **Machine-checked lemmas.** Not in the repository. The TLAPS proof corpus
   and its jobs were removed.

Four rules apply to every layer:

- No silent skips. A check that does not run reports that it did not run.
- Names match mechanisms. Use "proof" or "certificate" only where a prover ran.
- Use the exact run's job and artifact results to credit an executed check.
  The static construct ledger status and the hand-written upstream coverage
  ledger each describe coverage separately from those results.
- A pull request cannot weaken the checks that gate it (workflows, the case
  registry, tool pins) without separate review. `.github/CODEOWNERS` names the
  owner for those paths; it binds only once branch protection requires
  code-owner review, which it does not yet.
