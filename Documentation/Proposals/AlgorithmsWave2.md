# Algorithms wave 2: survey and plan

Survey lane `takeover/algorithms-wave-2-survey`, from `origin/takeover/train-4` (198ff6a).
Nothing in this branch changes source, tests or generated machines. Nothing was built or run.
TLC did not run. Line numbers are at 198ff6a.

Sources read: the scout's report (`git log -1 origin/takeover/golden-path-scout`), the lane
reports in train 4's history (modules e08ea87, lowering 0cadc1d, generic models 6b1202c, helper
functions bc6bf62), the liveness report (373bd3d8, merged into train 4), every engine model in
`Sources/SwiftTLAEngineModels`, and the code of each item below. Four read-only readers went
through the 57 items in parallel. I checked the claims that the plan depends on against the code:
the G1 initial-array chain in `Generated/ShortestTraceSearch.swift:885`; `discover` writing
`level`, `parent` and `parentEdge` for every state; `shortestPath`; `plusCalDefineSection`;
`selectedNames`; `orderedDirectDefinitions`; the module-closure adapter; the emitted set
equality; and `equalityClasses`.

## 1. The answer in brief

1. **Done.** 11 of the scout's 57 now run a generated machine: [2], [3], [4], [5], [16], [17],
   [18], [20], [24], [T1] and [40a]. One more, [19], was removed by rewriting it as a plain fold
   in entry order, so it needs no machine. That leaves 45.
2. **Writable now with existing models and a small numbering adapter. No new language feature
   is needed.** This is where most of wave 2's yield is, and it is all cold or per finding:
   - [6] definition order and E-B2 (they are one item): `DependencyOrder`;
   - [12] plus the PlusCal define section and the state-reading closure: `ShortestTraceSearch`
     with goal 0, then `PostOrderClosure`;
   - [7] the import closure: `ShortestTraceSearch` with goal 0;
   - four "is this function recursive" checks: one `StronglyConnectedComponents` run each;
   - the liveness lasso prefix [40e] and the reachability loops [40f/g]: `ShortestTraceSearch`;
   - [50] graph mismatch paths: `ShortestTraceSearch`;
   - [47] the emitter's call-graph closure: `ShortestTraceSearch` with goal 0.

   One new model is justified: [56] bipartite matching, which no existing model answers.
3. **What the new features buy, honestly.**
   - **Generic `Key`** removes less adapter code than hoped. Keying `PostOrderClosure` deletes
     about 25 of the roughly 180 adapter lines in `FormalModule.swift`. The rest is
     diagnostics, edge labels, nodes that carry a source identity, and per-node lowering.
     `VisibleSymbols` is the one rewrite that pays: about 30 adapter lines plus its intern table.
     It needs nested key sequences (`[[Key]]`), which no test exercises yet.
   - **Keep numbered:** every hot or warm model (`ShortestTraceSearch`,
     `StronglyConnectedComponents`), and every model whose input is already declaration ordinals
     (`DependencyOrder`, `InitializationCertificate`, `ValueNumbering`).
   - **Recursive helpers and libraries** unlock three things: [56] in its natural form, the
     fair-component pruning loop [40b] (a model that calls `StronglyConnectedComponents`), and
     the read-effect question ([1] plus `stateRequirements`) over flattened expression nodes.
4. **Blocking the warm wave: emitter gaps G1 and G2. Both are still open.**
   - G1 builds every `SequenceMapping` initial array through Set, sort and Dictionary. It costs
     about 190 ns per element, so each `makeMachine` is O(n) with a large constant.
   - G2: an element write before the branches of a step copies the array.

   Fix both before any warm item is wired.
5. **Still not expressible: 23 items.** Each is listed in section 4 with exactly what is missing.
   - Type trees and expression trees: [21], [22], [23], [25], [41], [43].
   - Recursive values: [35], [37], [38], [48/54], [52].
   - Rendered text as the oracle: [10], [11].
   - Hashing, bit operations and speed on the per-state path: [26]-[34], [46], [S12a].
   - Ordering on sequences, plus hash-order ties: [40d].
   - I/O and text: [49]. The I/O parts of [53] and [55] are also blocked, but their numeric
     cores are writable, so the count puts them under low value.
   - User snapshots plus calls into the user's machine: [R1].
   - A duplicate search that should be deleted, not modelled: [57].
6. **Liveness leftovers.** Both fit `ShortestTraceSearch` with no model change:
   - The model already keeps `level`, `parent` and `parentEdge` for every state when goal is 0.
     So one search per (source, allowed set) serves every destination.
   - The checker's states are already numbered 0..n-1, so numbering is free.
   - What blocks wiring is G1, and a CSR in edge order that is rebuilt on every call.

## 2. All 57 algorithms

Columns:
- **Now:** M = runs a generated machine; H = hand-written; F = removed as a plain fold.
- **Writable:** yes = with existing features and a numbering adapter. A named feature means it
  needs that feature. no = something is missing (section 4).
- **Heat:** C = cold (once per compile, export or finding); W = warm (once per check, over the
  whole graph); P = per state or per value operation.
- **Answering model:** the existing model that answers the same question (one question, one
  model).
- **Out:** does replacing it change generated Swift (S), exported TLA+ (T), the traces or
  statuses a user sees (R), conformance reports only (Conf), or nothing (-)?

### 2A. Compile and export time

| # | Where now | Now | Writable | Heat | Size (lines) | Answering model | Out |
|---|---|---|---|---|---|---|---|
| [1] | `CompiledProgram+InitializationDependencies.swift:16-31` fixed point; transfer :103-171 | H | yes over flattened nodes; recursive helpers make it natural | C | 15 + 70 transfer | none. Same question as `stateRequirements` (E-A1) | - (validation only) |
| [2] | same file :59-60 | M `InitializationCertificate` (b560ce1) | done | C | 40 diagnostics | itself | - |
| [3] | `CompiledLowerer.swift:1119-1170`, run at :1156 | M `DependencyOrder` | done | C | 10 adapter | `DependencyOrder` | S, T |
| [4] | `CompiledLowerer.swift:1086-1117` | M `DependencyOrder` + `ShortestTraceSearch` once per action (8968b89) | done | C | 15 adapter | same | S, T |
| [5] | `CompiledLowerer.swift:1906-1911` | M `ShortestTraceSearch` once per operator | done; better as one SCC run (§5 lane B) | C | 6 | `StronglyConnectedComponents` | T (`RECURSIVE`) |
| [6] | `SpecCompilation.swift:1698-1742` `orderedDirectDefinitions` | H | yes | C | 25 algorithm + 20 diagnostics | `DependencyOrder` (first-ready scan, run once per group) | T |
| [7] | `SpecCompilation.swift:364-373` `selectedNames` | H | yes | W-ish: once per merge round of [10], through `names(for:)` | 10 | `ShortestTraceSearch` goal 0 | - (membership only; :401 sorts) |
| [9] | `SpecCompilation.swift:2108-2141` `directActionCalls` | H | product yes, but its output is strings `name__i_j` | C | 34 | none | T |
| [10] | `SpecCompilation.swift:2606-2697` `exportedFunctions` | H | **no**: each round renders every definition and compares texts | W (3 call sites, a renderer per round) | 92 | none | T |
| [11] | `SpecCompilation.swift:2711-2738` `importedFunctionsByName` | H | **no**, as [10] | W | 28 | none | T |
| [12] | `SpecCompilation.swift:2765-2787` `functionsReadingStateByName` + :2796-2845 `plusCalDefineSection` | H | yes (function ordinals exist) | W-ish: a computed property with no cache, recomputed per renderer | 23 + 50 | `ShortestTraceSearch` goal 0 (closure, self-reach, exclusion), `PostOrderClosure` (placement) | T (define section, its order, state parameters) |
| [16] | `FormalModule.swift:435-676`, run :617 | M `PostOrderClosure` (2b6d0f7) | done | C | 90 adapter | itself | T (entry order) |
| [17] | `FormalModule.swift:152-242`, run :229 | M `PostOrderClosure` (5363c7b) | done | C | 25 adapter | itself | - |
| [18] | `FormalModule.swift:322-353`, run :332 | M `ShortestTraceSearch` goal 0 (8968b89) | done | C (once per entry) | 13 adapter | itself | - |
| [19] | `FormalModule.swift:362-433` | F (82d4727) | not an algorithm now (strings, `StateExpr` substitution) | C | 72 | - | T |
| [20] | `FormalModule.swift:742-853` | M `VisibleSymbols` (133125e) | done; generic rewrite in §3 | C | 57 + 20 + 13 adapter | itself | - |
| [21] | `CompiledTypeChecker.swift:245-260, 1074-1095, 1919-1941` | H | **no** | C (the heaviest compile-time code) | about 150, inside a 2,916-line stateful checker | none | S, T |
| [22] | `CompiledValueType.swift:177-200` (+ unions :223-320) | H | **no** | C, 21 call sites | 25 (+100) | none | S |
| [23] | `ProgramResolver.swift:306-441` | H | interning half only, with a Key that is itself a type tree; the rewrite needs trees | C | 120 | (`ValueNumbering` is close) | S, T |
| [24] | `ExpressionOutlining.swift:19-80`, run :49 | M `ValueNumbering` (c602e10) | done | C | 36 adapter | itself | S |
| [25] | `GuardOutlining.swift:18-126` | H | the grouping step only; the signature is a tree serialisation | C | 100 | `ValueNumbering` could absorb it with binder-alias codes | S |
| [41] | `NativeFunctionPlan.swift:37-161` | H | **no**: its output is an `indirect enum Body`; path-sensitive inlining | C | 125 | none | S |
| [42] | `NativeTypeDeclarations.swift:101-244` | H | partly: the visit set over numbered types; names follow DFS pre-order | C | 145 | `ShortestTraceSearch` goal 0 for the set | S (type names) |
| [43] | `NativeSwiftEmitter+ArgumentMembership.swift:4-269` | H | **no** for the plan (recursive output). `buildsUnboundedSet` :36-47 is reachability | C | 269 | `ShortestTraceSearch` goal 0 for :36-47 | S |
| [44] | `NativeSwiftEmitter+CollectionCommit.swift:148-243` | H | not substantial: one `+=` of reader counting plus shape matching. Drop from the list | C | 95 | - | S |
| [47] | `NativeSwiftEmitter.swift:834-866` `operatorInputs`; :1150-1172 helper worklist | H | closure part yes; the worklist is interleaved with emission | C | 33 + 23 | `ShortestTraceSearch` goal 0 | S (identical if faithful) |

Extra compile and export items the scout missed. Each reader numbered its own, so "E-A" items
come from the compile-time reader and "E-B" items from the export reader.

| # | Where | Now | Writable | Heat | Size | Answering model | Out |
|---|---|---|---|---|---|---|---|
| E-A1 | `CompiledExpressions.swift:58-294` `stateRequirements` | H | hard: operator-valued parameters, closures over scopes, trees | C, 14 call sites | 235 | none. **Duplicates [1]** | S, T (feeds [3], [4]) |
| E-A2 | `CompiledProgram+LocalDefinitions.swift:65-73` `reaches` (mutual recursion); :106-122 `readsState` | H | yes | C | 25 | `StronglyConnectedComponents` / `ShortestTraceSearch` goal 0 | T (`LET RECURSIVE`) |
| E-A3 | `ProgramResolver.swift:567-581` operator-parameter recursion check | H | yes | C | 15 | `StronglyConnectedComponents` | T |
| E-B1 | `CompiledTLARenderer.swift:655-687` `orderedByCalls` | H | yes, but it **skips** back edges, where `PostOrderClosure` stops at the first cycle | W-ish (once per module render) | 33 | `PostOrderClosure` (needs a guarantee that higher-order definitions are acyclic; see lane B) | T |
| E-B2 | = [6] | | | | | | |
| E-C1 | `FormalIdentity.swift:185-188` `equalityClasses` (static init generated by the macro, `ModelMacro.swift:77`) | H | yes, as `<Key>` | C (once per enum type) | 3 | not substantial | - |

### 2B. Once per check or per finding

| # | Where now | Now | Writable | Heat | Size | Answering model | Out |
|---|---|---|---|---|---|---|---|
| [T1] | `ShortestTrace.swift:14-25`; callers `ReachabilityGraph.swift:402-423, 694-715`, `NativeCheckReport.swift:120` | M `ShortestTraceSearch` | done | C, but each call is O(n) because of G1 | 25 adapter | itself | R |
| [40e] | `LivenessChecker.swift:523-549` `shortestPath` | H | yes, no model change (§6) | C per call, called often (see §6) | 27 | `ShortestTraceSearch` | R (lasso prefix) |
| [40h] | `LivenessChecker.swift:641-680` (`edgeOrder`, `graphActionOrder`, `cyclePathOrder`, `witnessOrder`) | H | comparisons; `cyclePathOrder` and `witnessOrder` are lexicographic over sequences, which the language does not have | C | 40 | - (not substantial on its own) | R |
| [R1] | `ReachabilityGraph.swift:782-853` `refinementFailure` (`MachineValidationGraph.swift` was deleted in e8efe20) | H | **no** (§4) | W: every edge, abstract successors memoised | 72 | fairness part reuses `fairnessViolation` | R |
| [50] | `UpstreamParity/Conformance/GraphComparison.swift:80-105` `graphPath` | H | yes: number states by `CanonicalEdgeIndex.stateKeys`, which are already sorted | C per mismatch | 26 | `ShortestTraceSearch` with a goal | Conf |
| [51] | `SymmetryOrbitDerivation.swift:55-86` `closedGroup` | H | only with `Set<[Int]>` state (a nested key) and the graph built on the fly; small | C | 32 | none | Conf |
| [52] | `SymmetryOrbitDerivation.swift:113-147`; `SymmetryOrbitComparison.swift:279-343` | H | **no**: `apply` rewrites a `CanonicalValue` tree | C | about 110 | none | Conf |
| [56] | `TLCTraceParser.swift:348-366` `matchesUnordered` (Kuhn) | H | yes: iterative with parent arrays now, or naturally with recursive helpers | C per set or function value in a trace | 19 | none: **new model** | Conf |
| [57] | `TLCTraceParser.swift:34-118` `replayCounterexample` | H | not as a new model: it is a **second lazy BFS over user machines** (a One Way duplicate of `MachineValidator` + `ExplorationControl`) | C | 85 | `ExplorationControl` / `MachineValidator` | Conf |

### 2C. Warm: once per check, over the whole graph

| # | Where now | Now | Writable | Size | Answering model | Out |
|---|---|---|---|---|---|---|
| [40a] | `LivenessChecker.swift:558-580` | M `StronglyConnectedComponents` (253aebd) | done. It re-sorts `allowed` and every edge on each prune call: 620-720 ms at 500k states | 23 adapter | itself | R |
| [40b] | `LivenessChecker.swift:334-380` `fairComponents`, `isFair` | H | yes with a library call to `StronglyConnectedComponents`, or recursive helpers; inputs as `enabled[scope][state]` plus one bit per edge | 46 | wraps `StronglyConnectedComponents` | R |
| [40c] | `LivenessChecker.swift:385-442` `findWitness` | H | selection needs `witnessOrder` written as a comparison loop; its paths are [40e] | 58 | none for the selection | R |
| [40d] | `LivenessChecker.swift:444-521` `makeCycle` | H | **no** (§4) | 78 | none | R |
| [40f/g] | `LivenessChecker.swift:166-173` [c], :219-226 [d], :264-270 [e]; :272-289 [f] | H | yes (sets, so order does not matter) | 8 + 8 + 7 + 18 | `ShortestTraceSearch` goal 0 | R (same results) |
| [49] | `CanonicalGraph.swift:288-387, 516-628` | H | **no**: interns canonical text keys | 210 | none | Conf |
| [53] | `ValidationEvidenceComparison.swift:292-316, 868-1047` | H | ranking core over numbers yes; spooling and external sort no | about 400 in a 1,183-line file | none | Conf |
| [55] | `TLCGraphReader.swift:74-328` | H | table part only; JSON and text no | 250 | none | Conf |

### 2D. Per state or per value operation

| # | Where now | Now | Writable | Size | Missing |
|---|---|---|---|---|---|
| [S12a] | `MachineValidation.swift:4-72` `SeenIdentities`; frontier :315, order by `ExplorationControl` | H (order is M) | no | 70 + loop | hashing of user values; speed |
| [26] | `NativeMachineOperations.swift:573-588` sum | H | Int yes, Int64 overflow reporting no | 16 | speed; `SUM` is the TLA+ meaning, so a model would be circular |
| [27] | `:615-631` power set | H | no | 17 | bit operations; circular with `SUBSET` |
| [28] | `:633-678, 784-795` function set | H | no | 60 | dedup under result identity needs hashing of a generic element; circular with `[D -> R]` |
| [29] | `:738-782` random function subset | H | only with the draws passed in | 45 | speed (per value in simulation) |
| [30] | `:334-401` `CandidateSet` | H | no | 68 | hashing, `& mask`, in-place buffer; speed |
| [31] | `:416-423` `distinctMembers` | H | logically yes, as `<Key>` | 8 | speed (quadratic, per value); not substantial |
| [32] | `NativeSet.swift:46-225` | H | no | 180 | hashing, bit ops, in-place mutation |
| [33] | `NativeDictionary.swift:37-112` | H | not substantial (wraps Swift `Dictionary`) | 75 | - |
| [34] | `FormalIdentity.swift:21-52, 106-150` | H | no | 80 | bit ops, recursive values, strings |
| [35] | `TLAValue.swift:411-465`; `CompiledValue.swift:196-243` | H | no | 100 | recursive values, string order |
| [37] | `CompiledValue.swift:97-126` | H | no | 30 | recursive values (cold, compile time) |
| [38] | `CompiledEvaluator.swift:407-486, 1074-1115` | H | no, and it should stay: it is the reference interpreter, an independent witness | 120 | trees; would remove a witness |
| [48/54] | `CanonicalGraph.swift:1-150, 768-795`; `CanonicalBinaryState.swift` | H | no | about 1,000 | bytes, strings, recursive values (conformance only) |
| [46] (extra) | emitted by `NativeSwiftEmitter+Machine.swift:421-460` | H | no | 40 | xor; and a quadratic matcher would cost 290 ns × n² |

**One Way flag on [46].** For element types that need an identity helper, the emitted set and
dictionary equality is a quadratic multiset match (`remaining.firstIndex` / `remove`). That is
a second route to set equality beside `_NativeSet ==`, which is hashed (`NativeSet.swift:200-208`).
This is not a model question, but it belongs on the convergence list.

### 2E. Counts

| | Cold (compile) | Cold (finding) | Warm | Per state | Total |
|---|---|---|---|---|---|
| Scout's 57 | 26 | 9 | 8 | 14 | 57 |
| Run a machine now | 9 ([2] [3] [4] [5] [16] [17] [18] [20] [24]) | 1 ([T1]) | 1 ([40a]) | 0 | 11 |
| Removed as a fold | 1 ([19]) | | | | 1 |
| Writable now, existing models + adapter | [6] [7] [12] [47] (+ part of [42], [43]) | [40e] [50] | [40f/g] | | 7 + 2 partial |
| Writable now, new model | | [56] | | | 1 |
| Needs recursive helpers or libraries | [1] | | [40b] | | 2 |
| Writable, low value | [9] [25]-grouping | [51] [40h] | [40c] [53]-core [55]-table | [29] [31] | |
| Not substantial on re-reading | [44] | | | [33] | 2 |
| Not expressible (§4) | [10] [11] [21] [22] [23] [41] [43]-plan | [52] [R1] [57]-as-model | [40d] [49] | [S12a] [26]-[28] [30] [32] [34] [35] [37] [38] [48/54] | 23 |

These categories overlap where an item has a writable part and a missing part. The table puts
such an item in the row for its main part. [57] counts as not expressible as a model of its own:
it should be deleted in favour of the existing search, not re-specified.

## 3. Existing models: rewrite with `Key`, or keep numbered?

What a generic model can and cannot do today (`TLAKey.swift`, `ModelTypeParameters.swift`,
`CompiledValueType.swift:202-218`):
- **Equality only.** A key has no order and no arithmetic. No output may depend on the
  iteration order of a `Set` or `Dictionary` of keys, so every ordered output must come from a
  `[Key]` input.
- **No zero sentinel.** "None" must be written as absence from a `[Key: V]`. Optional exists only
  for string enums (`NoneEncodedOptionalElement`).
- **Nested sequences are unproven.** `[Key: [Key]]` works in `KeyedClosure`. No test has
  `[[Key]]` or `Set<[Key]>`.
- **No speed figure yet.** The run-time benchmark (`GenericModelRunTimeBenchmarkTests`, keyed
  against numbered) has not reported a factor in any commit message. The generated code is the
  same size.

### 3A. The `FormalModule` adapters (about 180 lines, not 250)

| Adapter | Lines | Interns | Saved by `<Key>` |
|---|---|---|---|
| `validateDeclaredClosure` → `PostOrderClosure` | FM:217-241 (25) | module names, sorted | 8-10 |
| `planContext` → `ShortestTraceSearch` | FM:323-335 (13) | entry names | about 9, but only if `ShortestTraceSearch` became generic (see below) |
| `resolve` build side | FM:572-616 (45) | `Source(name, identity)`, failed lowerings, `Link` per edge position | about 15 |
| `resolve` map-back side | FM:619-662 (44) | `foundBy`/`edges` positions → links, paths, entries | 0 |
| `validateImportedSymbols` → scopes | FM:748-767 (20) | module → entry number | 0 (modules stay ordinals: the "lower number only" filter :756) |
| `symbolConfiguration` | FM:818-837 (20) | atoms of `!`-split names, chains | 20 (with nested keys) |
| `firstSymbolClash` | FM:841-853 (13) | rebuilds a name from the intern table | about 8 |

**`PostOrderClosure<Key>`: do not rewrite now.** I read `resolve` (FM:568-617). There are four
obstacles:
1. **A node is not a name.** It is `(name, CompilationIdentity)`, and a module that fails to
   lower is a node with no name. Two sources with the same name must stay two nodes, or
   `conflictingFormalModuleSource` (:637-644) never fires. A synthetic key is today's interning
   again.
2. **The model outputs edge positions.** `foundBy`, `edges` and the closing edge are positions
   in `targets`. The adapter needs them to recover each `Link`'s label and kind, and to tell
   parallel edges apart (the same module both imported and instanced). A keyed model needs
   parallel outputs instead: the parent key plus an index into `successors[parent]`.
3. **The zero sentinel.** Every per-node array becomes a dictionary, and `candidate`/`foundBy`
   lose their zero.
4. **The deletion is about 25 lines.** That does not justify a model change, a regeneration and
   a TLC re-check.

Revisit this only if a caller with plain string nodes appears.

**`VisibleSymbols<Key>` over chains: rewrite after a probe.**
- How: key the atoms by `String`, write a symbol as its chain `[Key]`, and qualify by
  concatenating the namespace chain with the symbol chain.
- What goes: the intern table (`pairAtoms`, `pairSymbols`, and the intern and compare steps)
  leaves the model. `symbolConfiguration` becomes `split("!", omittingEmptySubsequences: false)`.
  The name rebuild in `firstSymbolClash` becomes `joined(separator: "!")`.
- Why it stays equal: two symbols are equal exactly when their chains are equal, which is
  today's meaning, including empty atoms.
- Precondition: a failing-first test that a generic model holds `[[Key]]` and `Set<[Key]>` and
  concatenates `[Key]`, natively and under TLC. If that fails, the gap goes to the generic-model
  owner and this item waits.

**`ShortestTraceSearch`: stay numbered.**
- It is the trace path for every counterexample ([T1]), and §6 makes it the liveness path.
- Its input is already a numbered graph (`ReachabilityGraph` offsets/targets, states 0..n-1).
- A generic version instantiated at Int would turn its arrays into dictionaries.
- The only callers with names are [18] and [7]. Both are a few nodes, and interning costs them
  3-5 lines.
- A separate `KeyedClosure` engine model beside it would be a second model for one question.

**`StronglyConnectedComponents`: stay numbered.** It runs warm, over the checker's numbered
states.

**`DependencyOrder`, `InitializationCertificate`, `ValueNumbering`: stay numbered.**
- Their inputs are `ActionID`, `VariableID` and `OperatorID`, which already carry `.ordinal` in
  declaration order. Keying saves about one line per adapter.
- `ValueNumbering`'s nodes are expression subtrees, and its codes are `(operation, type)` pairs.
  Neither is a key a generic model can take without recursive data.

The useful change to these callers is a different one: replace n runs of `ShortestTraceSearch`
with one run of `StronglyConnectedComponents` where the question is "is this node recursive"
(lane B).

## 4. What is still not expressible, and exactly why

| Item | What is missing |
|---|---|
| [10], [11] | **The oracle is rendered text.** Each round renders every definition under candidate names and compares the strings. The texts depend on the names being chosen, so they cannot be computed once and passed in. A model cannot call the renderer. (The effect-request pattern, L10, could ask "are these renders equal?" each round. That gains nothing: the decision is a two-line test.) |
| [21] | Type trees (`indirect enum CompiledValueType`) as memo keys. Growth uses structural embedding (`strictlyContains`). Suspended scopes mutate the whole checker. Needs **recursive data**. Interning types to numbers moves all of it into the adapter. |
| [22] | Join on type trees, and type names in diagnostics. Needs **recursive data and strings**. |
| [23] | The rewrite builds new expression trees (**recursive data**). The interning half has a key that is itself a type tree. |
| [25] | The signature is an alpha-renaming preorder serialisation with field-name bytes. That is a tree walk plus **strings**. The grouping after it is two lines. |
| [41] | Output is `indirect enum Body` (**recursive data**). The inlining is path-sensitive and not memoised. Recursive helpers alone do not help: they need recursive output. |
| [43] | Output is `indirect enum ArgumentMembership` (**recursive data**). |
| [35], [37] | Recursive `TLAValue` / `CompiledValue`, and string order. |
| [38] | Trees. It is also the reference interpreter, so turning it into a model would remove an independent witness. |
| [48/54], [49], [52], [53], [55] | Bytes, canonical text keys, `CanonicalValue` trees, JSON, file spooling and external sort (**I/O and text**). Conformance tooling only. |
| [26]-[28], [30], [32], [34], [46], [S12a] | Per state or per value. They need **hashing of user values, bit operations (xor, shifts, wrapping multiply, `& mask`) and in-place buffer mutation**. At 290 ns a step, none of them would meet a 1.2× budget. [26]-[28] would also be circular: the model would use TLA+'s own `SUM`, `SUBSET` and `[D -> R]`. |
| [40d] `makeCycle` | Dictionary keys that are records with three `Set<Scope>` fields (native support not checked). `cyclePathOrder` is lexicographic over sequences: there is **no sequence order** in the language, only an O(L²) quantifier or a comparison loop. The frontier is iterated in Swift Dictionary **hash order**, so when two distinct actions render the same name and reach the same target, the tie is decided by hashing. No model can reproduce that byte for byte, and the hand-written code should first be made deterministic. |
| [R1] | Hashes the user's abstract snapshots and **calls the abstract machine's `successors()`**. A model holds values, not functions. Two routes: explore the abstract machine fully and number it first (scout 3B); or the effect-request pattern with `Key` = abstract snapshot. Snapshots are not `TLAKey` today. Neither is wave 2. |
| [57] | Not missing a feature: it is a **duplicate** lazy BFS. It should call `MachineValidator` (driven by `ExplorationControl`), not become a third model. |

Recursive helpers, which train 4 is to bring, do not change any row of this table. They make
[56], [40b] and [1] easier (section 5). No row is about helper recursion: every row needs
recursive **data**, strings, text, hashing or I/O. Libraries (train 5) do not change this table
either.

## 5. Ranked wave-2 plan

Every lane follows the same rules:
- Write the model or the call site with a failing-first witness test.
- Keep the deleted hand-written code in the test fixtures as the witness, alongside a
  hand-written expectation where one exists.
- Run `generate-engine-machines.sh --check` when a model is added or changed.
- Plant a seed for each new machine, on the run body. With one body per step there is now one
  copy to seed.
- **TLC is needed** when the change alters exported TLA+ ("T") or the emitter (any machine's
  text). In those cases run `scripts/local-tlc-compare.sh` on several cases and list them in
  the pull request.

No two lanes below edit the same file. Lane D must merge before lane C starts.

### Lane A: export-side orderings and closures (cold). File: `SpecCompilation.swift` only.

1. **[6] `orderedDirectDefinitions` → `DependencyOrder`**, run once per group.
   - Number each group in declaration order. Drop dependencies on names already declared:
     instances, and group 1 for group 2.
   - The cycle diagnostic gets more precise (a path where today there is a "pending" list). The
     owner decides whether the text may change. If not, keep listing the unplaced definitions
     (`rank == 0`), as [4] did.
   - Witness: the deleted loop over numbers, every graph of up to 4 definitions in both groups;
     hand-written orders.
   - Out: **T** (definition order). Needs TLC.
2. **[12] `functionsReadingStateByName` → `ShortestTraceSearch` goal 0** over the function call
   graph, from the initializers' direct callees.
   - Extract callees once into a stored property; today the same extraction is written three
     times (:2799-2808, here, and `CompiledTLARenderer.swift:675-687`). That also removes the
     recomputation per renderer. Leave the renderer's copy to lane B.
   - Out: **T**. Needs TLC.
3. **`plusCalDefineSection` (:2796-2845) → existing models**:
   - Self-reach is `ShortestTraceSearch` goal 0 from each candidate's callees (or the SCC helper
     from lane B, once merged).
   - The exclusion fixed point (:2819-2829) equals "the section minus everything reachable in
     one or more call steps from a function outside the section". That is one
     `ShortestTraceSearch` goal 0, from the callees of every function not in the section.
   - `place` (:2831-2843) is `PostOrderClosure`, with roots and callees in ordinal order,
     restricted to the section. The section is acyclic once self-reaching functions are gone.
   - Witness: the deleted function.
   - Out: **T** (PlusCal define section and its order). Needs TLC.
4. **[7] `selectedNames` → `ShortestTraceSearch` goal 0** over interned module names (3-5 lines
   of interning). Also cache the result per import list: it runs in every round of [10].
   - Out: none (callers test membership or sort).

### Lane B: "is this function recursive" — one question, one model (cold).

Files: `CompiledLowerer.swift` (:1906-1911), `CompiledProgram+LocalDefinitions.swift`,
`ProgramResolver.swift` (:567-581), `CompiledTLARenderer.swift` (:655-687), and one small shared
adapter beside `TerminatingAlgorithm.swift`.

1. Add one adapter, `recursiveNodes(successors:) -> Set<Int>`: a node is recursive when its
   `StronglyConnectedComponents` component has more than one node or it has a self-edge.
   - It replaces n `ShortestTraceSearch` runs in [5]. It answers E-A2 `reaches` (mutual
     recursion) and E-A3. No new model: SCC already answers this question, and the liveness
     lane's tests cover it.
   - Witness: the deleted per-node searches on every graph of up to 4 nodes; hand-written
     `RECURSIVE` lines in the export tests.
   - Out: **T** (`RECURSIVE`, `LET RECURSIVE`). Needs TLC.
2. E-B1 `orderedByCalls`: post-order of higher-order definitions. It skips back edges, so before
   switching to `PostOrderClosure`, establish whether a cycle can reach it. Higher-order
   definitions cannot be `RECURSIVE` in TLA+ (`CompiledProgram+OperatorParameters.swift:10`).
   - If they are always acyclic: `PostOrderClosure`, with the cycle output asserted empty.
   - If not: leave it and record why.
   - Out: **T**. Needs TLC.
3. E-A2 `readsState` (:106-122) → `ShortestTraceSearch` goal 0. Out: **T**.

### Lane D: emitter gaps G1 and G2 (prerequisite for the warm lanes).

Files: the emitter only (`NativeSwiftEmitter+Machine.swift` and wherever `SequenceMapping` over
`IntRange` is emitted), plus regenerated `Sources/SwiftTLA/Generated`.

- **G1:** emit `SequenceMapping(length:)` in an initial state as `(1...n).map`, not through
  `integerRange → sorted → Dictionary → sequenceElements`.
- **G2:** let a step's element write before branches commit in place, as `CollectionWrite(…,
  allowingConditions: true)` already does for run-to-completion
  (`NativeSwiftEmitter+RunToCompletion.swift:118`; the step path is
  `NativeSwiftEmitter+Machine.swift:2289-2305`).
- Witness: every engine model's existing witness and model tests unchanged. Plus a timing
  check: makeMachine for the 500k-state `StronglyConnectedComponents` run, which the liveness
  lane measured at 549-622 ms; target under 50 ms.
- Out: **S** (every generated machine). Needs `generate-engine-machines.sh` and TLC compare,
  because it is an emitter change.
- [47] `operatorInputs` closure → `ShortestTraceSearch` goal 0 can follow in this lane once G1
  is in: it is cold and in the emitter, and lane D owns those files. Out: **S**, byte-identical
  if faithful (run the byte comparison over every `@TLAModel` file, as the module and lowering
  lanes did).

### Lane C: liveness leftovers (warm). After lane D.

Files: `LivenessChecker.swift`, `ReachabilityGraph.swift` (`livenessChecker(...)` :741-780).

1. **One CSR per checker.** Build the edges in `edgeOrder` (stutter left out) once from
   `ReachabilityGraph`'s `offsets`/`targets`, and share it.
   - `stronglyConnectedComponents` today re-sorts it on every prune call (620-720 ms at 500k).
   - Today `[Int: [GraphEdge]]` is rebuilt from the CSR and then sorted again.
2. **[40e] lasso prefix → `ShortestTraceSearch`**, one search per (source, allowed set), cached
   (§6).
3. **[40f/g] reachability loops [c], [d], [e] → `ShortestTraceSearch` goal 0** on the unsorted
   CSR. [d] uses a CSR restricted to edges into negative states, built once per `leadsTo`
   property.
- Gate: the liveness lane's 2× rule (whole function against the deleted code on the 500k
  graph), measured after lane D.
- Witness: the deleted functions in `LivenessAlgorithmFixtures.swift`, plus the temporal suites
  against their own expectations.
- Out: **R** (traces). Unchanged if the edge order and first discovery are kept. No S or T, so
  no TLC compare (AGENTS.md); the TLC model tests still run for any model change.

### Lane E: conformance tooling (cold). Files: `UpstreamParity/Conformance/GraphComparison.swift`, `TLCTraceParser.swift`.

1. **[50] `graphPath` → `ShortestTraceSearch`** with a goal, states numbered by the sorted
   `CanonicalEdgeIndex.stateKeys`. Witness: `GraphTrace.validate(in:)` plus the deleted BFS.
2. **[56] New model `BipartiteMatching`** (Kuhn, iterative augmenting paths with parent arrays).
   No existing model answers "is there a perfect matching". Invariants: the matching is a
   partial injection inside `candidates`; when the run ends with failure, some left vertex has
   no augmenting path. Witness: brute force over permutations up to 4×4.
3. **[57]: delete the second BFS.** Replay over `MachineValidator` (driven by
   `ExplorationControl`) with the constraint and state limit it already supports. This is a One
   Way convergence, not a model.
- Out: conformance reports only.

### Lane F: generic rewrite of `VisibleSymbols` (cold). After the probe in §3A.

Files: `Sources/SwiftTLAEngineModels/VisibleSymbols.swift`, its machine, `FormalModule.swift`
:742-853. It conflicts with no lane above.
- Step 1: a failing-first test for `[[Key]]` / `Set<[Key]>` / concatenation in a generic model,
  natively and under TLC.
- Step 2: the rewrite, with the existing fold over strings as the witness
  (`VisibleSymbolsModelTests`).
- Out: none (diagnostics only). TLC runs on the model tests.

### Later (wave 3), once their features land

- **[40b] fair pruning** as a model that calls `StronglyConnectedComponents` (`@TLALibrary`, train
  5) or uses recursive helpers. Then [40c]'s selection, with `witnessOrder` as a comparison loop.
  [40d] stays blocked (§4).
- **[1] together with E-A1 `stateRequirements`** as one read-effect model over flattened
  expression nodes, numbered as `ExpressionOutlining` numbers them for `ValueNumbering`. They
  are two hand-written answers to one question today, so the first step is to make [1] call
  `stateRequirements` (or the reverse) in plain Swift.
- **[42] type-closure visit set** and **[43] `buildsUnboundedSet`** over numbered nodes: small
  gains in emitter files.

### Order

1. **In parallel:** lanes A, B, D and E. They touch disjoint files. A and B both change exported
   TLA+, so they need TLC each. A's step 3 can use B's adapter if B merges first.
2. **After D:** lane C. F can run any time once its probe passes.

## 6. Liveness leftovers

### What the code does now

`shortestPath(from:to:in:)` (`LivenessChecker.swift:523-549`):
- returns nil unless `allowed` holds both ends, and `[source]` when they are equal;
- otherwise runs a BFS from `[source]`, sorting `edges(from:)` by `edgeOrder` on every expansion;
- takes an edge when its target is allowed and unseen, records the predecessor, and returns at
  the destination.

Callers:
- `findWitness` (:416-437), once per component × cycle start × initial state. With `leadsTo`
  it calls twice: initial → trigger (allowed nil), then trigger → cycle start (allowed =
  negative states).
- `analyzeAlwaysTransition` (:272-289), through `findWitness` from each violating
  `edge.target`, then initial → source.
- `fairnessViolation` (:297-312), used by refinement.

So sources are few and repeat (initial states, triggers, violating edge targets), there are at
most two allowed sets per `analyze`, and destinations vary.

### How it fits

The model needs no change:
- `discover` (`ShortestTraceSearch.swift:182-186`) writes `level`, `parent` and `parentEdge` for
  every state it discovers, with no condition.
- With goal 0 the search visits every reachable state. Two invariants cover this:
  `levelIsOneMoreThanTheLevelOfTheStateFoundFrom` and
  `finishedSearchWithoutTheGoalVisitedEveryReachableState`.
- A BFS that stops at a destination gives that destination the same parent as a full BFS: the
  first discovery is the same in both, and the order of sources and edges is fixed.

So:
1. Run `ShortestTraceSearch` once per (source, allowed set):
   - `initial = [source + 1]`, goal 0;
   - the shared CSR in `edgeOrder`, with the stutter edge left out (it never discovers
     anything);
   - when `allowed` is set, only edges into allowed states. Build that CSR once per allowed set.
   - Keep the final `State`.
2. For each destination:
   - level 0 → nil;
   - otherwise follow `parent` and `parentEdge` back to level 1, writing entry `level[s]` at
     each state.

That walk is the model's own `extendTrace`, about six lines, and the invariants above say it is
right. Writing it in the adapter does not create a second algorithm. If the coordinator wants
even the walk to be generated, there are two options:
- **(a)** Give `ShortestTraceSearch` a flag that runs to exhaustion and then writes the trace for
  `goal`, so stopping early and writing the trace are separate decisions. This is one model.
- **(b)** Do not create a second "trace walk" model: that would split one question in two.

Restarting the finished machine for a new goal is not possible. `makeMachine` accepts only an
initial state (`invalidInitialState` otherwise), and `endSearch` tests `found`.

Cost:
- one O(n + E) run per distinct source and allowed set, where the hand-written code stops early
  for each pair;
- G1 adds about 190 ns × 3 × n per run. That is why the near-destination case measured 27,000×,
  and why lane C waits for lane D;
- the leads-to case can run one search per trigger.

Measure after D. If one run per trigger still misses the 2× gate, admit all triggers as
`initial` in one search. That changes which trigger a trace starts from, so it would change the
user-visible lasso. That is an owner decision.

Numbering is free here:
- The product only builds `LivenessChecker<Int, Action, Int>` (`ReachabilityGraph.swift:741`).
- States are discovery numbers 0..n-1, and `stateOrder` is `<`.
- The only per-checker cost is the CSR sorted by `edgeOrder`, built once and shared with
  `stronglyConnectedComponents`.

The reachability loops [c] (:166-173), [d] (:219-226) and [e] (:264-270) are set-valued, so they
need no edge order:
- [c] and [e]: `ShortestTraceSearch` goal 0 from the conditional branch's yes-states or from the
  initial states, on the unsorted CSR, reading `level > 0`.
- [d]: from the triggers, on the CSR restricted to edges into negative states.

The liveness lane measured 2.73× for [c], and attributed most of it to G1 plus numbering. Both go
away here: G1 through lane D, numbering because states are already numbered.

## 7. Notes for the coordinator

- **[2] may break an AGENTS.md rule.** `InitializationCertificate` re-checks the order that
  `DependencyOrder` produced, inside the product. Check it against "Validation depends on the
  compiler; product code has no type that exists only for a check". It may be justified as a
  user-facing diagnostic of an initialization plan; I did not settle this.
- **Three copies of one extraction.** The callee extraction (`SpecCompilation.swift:2799-2808`,
  `functionsReadingStateByName`, `CompiledTLARenderer.swift:675-687`) is written three times.
  Lanes A and B each remove one; the last copy should go with whichever merges second.
- **No speed figure for generic models.** The benchmark has never reported. Run it before any
  hot model is made generic.
- **Engine-model comment needs updating.** `generate-engine-machines.sh`'s header names the
  machines the compiler runs. Lane B adds `StronglyConnectedComponents` to that list, so update
  the comment and `Design.md` "Machines the compiler runs" in the same change.
