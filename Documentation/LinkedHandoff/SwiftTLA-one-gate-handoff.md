# SwiftTLA compiler consolidation

**Owner decision, 21 December 2026.** Option A is approved. One semantic authority. Two outputs. One executable machine. Developers write supported SwiftTLA models in Swift, check them and ship those same machines.

**Compiler proofs are shelved indefinitely.** This supersedes the earlier suggestion to resume proofs after consolidation. Remove compiler-proof work from active and follow-up plans. Resume only if the project owner explicitly reopens it. Keep model checking, independent comparisons, regression tests, mutation tests and replay in scope.

This note coordinates the ongoing migration. It grants no additional permission to merge, run TLC, change CI policy or interrupt checks. Keep the existing PR sequence and worktrees. Reconcile this checklist against the latest integrated head before editing.

## Approved naming and responsibilities

These are component names under SwiftTLA. Keep the package's existing SwiftTLA prefix convention for target names. The compiler integration owner coordinates the cutover. Move remaining callers off the retiring implementation before reusing its Compiler name. Update package wiring, imports, tests, scripts, generation and documentation together. Coordinate with the engine owner before moving shared files. The plugin's public name and a new public compiler API were not part of this decision.

1. **Compiler** takes over the role currently called GateCore. It reads, resolves and admits the supported model language. Swift checks Swift types and ownership.
2. **CheckedModel** carries identity, types, domains, ordered bodies, captured values, process continuations, outputs, claims and fairness. Each decision has one owner.
3. **SwiftGeneration** adapts the checked decisions to typed storage, argument loading, calls to authored methods, continuations and snapshot publication. The app and native checker use the same generated step.
4. **TLAExport** takes over the Export name and owns TLA+ and configuration emission. CLI, plugin, comparison and tests use it. TLAPlusSyntax owns spelling. TLC is external validation.
5. **EngineModels** control search and scheduling decisions. The driver carries out their answers. Preserve the existing single engine generation mechanism and the checked-in fixed point.
6. **Testing** provides the Swift Testing integration and reports.

The following implementation notes use the names found in the cited migration snapshots.

## Gate and native integration owner

Baseline observations at main `feb70598` and integration `caf2ee11`. The branch already shares Gate decisions and routes registered comparisons through Export. Preserve that work. The original Compiler backend and typed IR still have callers. Inventory them by output and migrate the remaining users in dependency order.

* **One decision per construct.** Start with processes. Trace each awaited site through Gate into its owning model or member, input bindings, saved result, entry location, next location, pending retry, terminal state and per-ID fairness. Native and formal code must consume the same choices. Use the same rule for input domains, names, claims and output routes. Remove competing syntax fallbacks once their callers can use the checked data.
* **Different visibility.** The attached macro sees a declaration. The plugin sees a module and its linked libraries. Use the same Gate rules in each context. Keep unresolved sibling references distinct from rejected syntax. Make a missing decision explicit and resolve it at the domain that owns it. A record of a declaration's tokens helps detect stale builds but cannot establish agreement on other files, linked declarations, configuration or bindings. Exercise same-file and cross-file cases with identical local declarations and changed sibling types. Respect the user's existing decision that a missing plugin record warns at #check and does not fail it.
* **Remove the duplicate writer.** Trace plugin, export tool, scenario registry, engine tests, direct IR test helpers, fixtures and mutation seeds. For each old IR test identify the defect it protects against. Move that observation to the checked input, output AST, selected configuration or actual generated machine. Preserve negative coverage and deliberate mutations. Delete the old renderer and unused inputs when their last callers leave. Retire the remaining old compiler passes as their responsibilities move. Update AGENTS.md and the compiler guide to name the surviving owners when the cutover lands.
* **Coordinate the shared files.** The engine owner has active changes in ModelExpansion and MacroExpansionHost for plain Swift engine emission and owned initialization. Agree on the integration base and order before editing the same regions. Carry one regression through both macro and standalone engine generation.

## Engine and member composition owner

Keep the current feature scope. Feed initializer and process facts through the shared generation machinery. Check that a plain generated engine actually constructs its owned members with the authored initial values. Exercise a first real step and compare state to the macro path. A type appearing in generated text cannot establish this.

* In composed models preserve member identity, per-copy program counters and result slots. An owned output routes inside the same step. A linked output retains its payload and member identity until a successful later delivery. A refusal must publish no partial state or output. Keep queues and fairness separate by live ID.
* Preserve the same step body for dispatch and exploration. Search may enumerate all choices while an app takes one enabled choice. Avoid duplicating the action interpreter in the checker. Search optimizations must preserve the labeled graph and every finding in exact mode.
* Use the existing engine regeneration checks and concrete initialization, delivery, refusal and replay cases. Coordinate any export or macro edits with the Gate owner. Leave compiler retirement to that owner.

## Cleanup with each compiler change

When a feature reveals two owners of one decision, move the callers onto the surviving owner and delete the superseded calculation in that change. Preserve a hand-derived case that exposed the disagreement. Review a new flag, compatibility branch or public type against the possibility of removing a redundant translation first.

**Build each list once in the pass that owns it.** A member attribute callback deciding whether a nested enum needs conformance should never resolve a whole system's queues. A generator that already has the resolved system passes its requirements to initializer generation. Both the declaration macro and the module compiler can invoke the same rule in their separate processes. Inside each invocation, consumers use the result. Keep unresolved sibling capabilities explicit until Swift or the module reader can bind them.

**Check the distinction with a mixed service.** A service exposes a one-way refresh and a reservation that returns a value. A client that only refreshes needs an inbox. A client that also awaits a reservation needs directed returns. Exercise both direct and injected bindings and inspect the physical queues, the first pending observation, and the exported fields. A Swift type check on a helper alone must never allocate a queue.

* **Wires.** Resolve one ordered layout for each enclosing system. Project action names, queue construction, optional reply wires, pending observations and built-in checks from the same entries. A physical wire identifies its endpoint, direction and live copy. A mixed event and reply outbox occupies one slot. A binding contributes a caller and never creates another service. Never reconstruct indices by counting handlers. Preserve independent tests against authored messages and expected edges.
* **Turns.** The checked plan owns the region, entry, bindings, waiting slot, next position and fairness. A named and an inferred Swift turn have the same ordered assignment semantics. Keep any source-language restriction specific to PlusCal at its own boundary. Demonstrate read-after-write, terminal publication and rollback. Remove native reclassification of the same syntax.
* **Claims.** Keep one authored predicate and one checked claim identity. A view or projection of state carries the facts needed for evaluation. Loading the parent while a reply waits must succeed, see the correct pending delivery and leave the caller's business fields unchanged.
* **Keep only necessary adapters.** Swift macro callbacks can run separately, and exported modules can see declarations unavailable to a single callback. Map the same resolved facts to each representation. When a fact is missing, identify which phase can supply it. Do not recover it from token spelling or a guessed first member. For retained translation code, name the live consumer and the information it requires.

## Which checks establish the requirement

Start with [the two-client Inventory example](SwiftTLA-linked-abstraction-design-0.3.md). Exercise the actual client, checker, replay and export first. Apply the same composition and checks to the generated engine machines once that path works. The [state query design](SwiftTLA-state-satisfies-design.md) covers testing a single requirement on supplied data.

| Question | Appropriate check | Independent challenge |
|---|---|---|
| Is a value allowed? | Test the authored invariant with `satisfies` on known values. Check it at every admitted start and committed reachable state in scope with `#check`. | Supply a forbidden value even when no action can produce it. Then introduce a reachable faulty update and require its witness. |
| Did this step do the right thing? | Compare before, input, committed after, exact batch and destination on every relevant edge, including self-loops and repeated targets. Check refused attempts separately. | Swap replies, omit an update, split a turn or leak a refused write. A final total can survive any of these. |
| Can the trigger or branch actually occur? | Require a named `@Reachable` witness or a checked trace for each intended alternative. Inspect the start, triggering input and outcome. | Disable just that branch. The witness must disappear even if safety still holds. |
| Must something happen? | Check `@Temporal` with the actual fairness selections and a trigger on a fair behavior. Distinguish an idle environment, a blocked obligation, a terminal success and an infinite retry. | Suppress one reply or starve one enabled caller. Require the relevant cycle or terminal failure. |
| Is a smaller search justified? | Compare concrete starts, observations and labeled transitions under the proposed mapping. Check the applicable fairness and property obligations as well. | Corrupt a label, remove a successor or merge two different futures. Check rejection or concrete fallback. |

`@Assumption` restricts configurations. `#when` controls whether a step can run. `@Constraint` and `@ActionConstraint` restrict exploration. None of these establishes a guarantee. Never filter out the violation a test is meant to discover. Compare against the unrestricted small case and exercise public dispatch outside search filters.

For each fixture record the selected claim, role, arguments, admitted starts, bounds, filters, fairness and outcome. Confirm the expected names appear in both native and formal selections. Report a missing claim, empty domain, impossible trigger, no fair behavior, incomplete search or skipped backend explicitly. A concrete witness remains useful during a partial run. Universal success and absence of a witness require complete coverage of the stated scope. Keep these assertions in existing tests and reports.

## Consolidation acceptance

| Question | Evidence to retain |
|---|---|
| Who resolves each decision? | Call sites from the model reader through the checked value to both consumers. Name any remaining re-read and its removal owner. |
| Is there only one formal writer? | Inventory of production, comparison and test consumers. No independent old renderer required. Include the final module, configuration, selected checks and formal names. |
| Does it run the intended step? | Exercise a generated machine and replay a failing trace. Check initialization, identities, fields, branch selection, unchanged fields and outputs. A refusal differs from a trap. |
| Can exploration lose a legal choice? | Use nested finite choices, an empty domain, an early refusal and a failure on just one alternative. Catch both dropped and invented successors. Deduplicate identical snapshots without losing distinct labels. |
| Do both observations agree? | Where already authorized, compare full initial sets, canonical states, directed labeled edges and selected verdicts on completed finite cases. Compare traces or findings for early exits. Check fairness, stuttering and liveness separately. Keep independent hand-derived examples. |
| Is the result current? | Report exact head, remaining legacy callers, tests and mutations actually run, engine regeneration status, hosted CI and outstanding evidence. A local pass covers only its reported scope. |

## Shelved research

The [source study](SwiftTLA-Rattle-proof-study.md) is historical background only. No compiler proof milestone, Lean prototype, certificate infrastructure or revival of the old proof jobs belongs on the roadmap. Completion of the migration does not trigger a restart.
