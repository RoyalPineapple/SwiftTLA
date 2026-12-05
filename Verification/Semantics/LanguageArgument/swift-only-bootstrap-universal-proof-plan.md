# Swift-only bootstrap to universal #spec preservation

**Make writing a verified state machine in Swift as ordinary as writing SwiftUI** A developer defines the rules once in `#spec`. Their app creates the generated typed Swift machine and sends it actions. When they prove a property for every execution of their model, SwiftTLA should give them a checked reason it holds for the machine they ship. **The machine you checked is the machine you run.**

In a ticketing app, the developer writes `reserve`, `cancel`, and `retry` and states that two customers can never hold the same seat at the same time. If a retry breaks that rule, SwiftTLA should show the action sequence and let the developer replay it against the generated Swift machine. A bounded check must say exactly what it covered. The app team owns its reservation policy and its assumptions about the database and network. The compiler team owns the certificates and proof that connect the model to the shipped Swift and the exported TLA+ and CFG. The ten milestones exist so each app team can inherit that connection.

M1 and M2 are closed under the approved reviewed Swift interpretation. M0 and M3–M10 remain open. Universal preservation remains unproved.
Planning date: 15 November 2026.
Planning baseline: active proof lane at `0b044a38d48168c9b02f4b22b179815f493cc2f6`.

## Plain-English proof arguments

Use the milestone checklist below for status. Use these arguments to choose the next production premise and its consuming parent. They are proof designs; a drafted step earns no completion credit.

| Milestone | Argument and handoff |
| --- | --- |
| M0 | [Complete observations and source domain](universal-proof-endpoints.md#m0--the-observation-and-domain-contract) feed every parent. |
| M1–M2 | The [expansion branch](#m1--close-the-actual-expansion-branch) and [certificate construction](#m2--prove-actual-certificate-construction) sections retain their original arguments, scoped foundations and evidence. |
| M3–M4 | [Shared compiler, configured TLA+ and generated Swift](m3-m4-english-proofs.md) establish the seed contracts. |
| M5 | [Bootstrapped certificate pass](production-certificate-pass.md) replaces the producer behind the M2 expression parent. |
| M6 | [Arbitrary arithmetic initialization](arithmetic-initialization-preservation.md) supplies complete initial states and failure events. |
| M7 | [Expression and initializer families](expression-outcome-preservation.md) supply typed child outcomes to expression, initialization and action parents. |
| M8 | [Action and control composition](action-control-preservation.md) supplies the labeled machine relation and reached failures. |
| M9 | [Selected checking outcomes](selected-checking-preservation.md) consume the selected machine, predicates, exploration and actual report. |
| M10 | [Whole-language composition](universal-proof-endpoints.md#m10--every-accepted-spec-preserves-meaning) consumes the same-revision frontend, machine and checking results. |

**Contract changes.** Later proofs can proceed under named child contracts. A producer-only change requires checking the replacement against the same contract and rebinding the integration evidence. A change to domain, outcome order, failure payloads, termination, hidden steps or fairness can change what callers can prove. Follow the consuming-parent links and repair those uses rather than assuming the change is local.

## Current M3/M4 handoff

29 November 2026. Follow the [M3/M4 proof skeleton](m3-m4-proof-skeleton.md) for the root statements, named open contracts, existing consumers and first implementation checkpoint. Derive the verifier entry from authored placement before proving operand agreement.

**25 November checkpoint.** Keep the M0–M10 milestones. This week connected three pieces that the next proof can reuse.

| Work already checked | Where it carries forward |
| --- | --- |
| M2 supplies a certificate for finite supported literal/read/add expressions under the reviewed Swift interpretation. The initialization pilot consumes it. | Use that expression result for assignment right-hand sides. Arbitrary initialization sequences remain M6. |
| The direct-copy scheduler proves capture order for finite well-bound copy lists. The configured assignment catalog consumes the checked histories for the emitted copy and repeated-write actions. | Reuse the list reasoning. The next frontend obligation concerns conditional arms with arithmetic and reached failures. |
| At `8b0c2c12`, `ActualConditionalHistoryMatchesTheAuthoredArms` supplies `NormalConditionalConfigurationUsesTheAuthoredArms` on fresh generated Swift, TLA+ and CFG. | This establishes branch behavior for all typed states of **one emitted conditional**, including the preceding writes on overflow. The reviewed decoding boundary still applies. Checked child and parent (`swifttla-proof-evidence/m34-authored-conditional-8b0c2c12.json`) |

At local revision `f6c087e0`, `PhysicalNativeCapturePlansUseTheCertifiedAssignmentHistory` constructs the native capture history from the shared assignment history. It requires supported rows, typed entry bindings, and the correct writer route for every physical capture. TLAPS checked the complete theorem body against the retained imports. The checked consumer `PhysicalNativeCaptureResultUsesTheCertifiedTerminal` now derives the terminal native value from that history. The generated action proof calls it at its native-result step. Its read-route premise still has to be established for the emitted arm. Checked terminal consumer (`swifttla-proof-evidence/focused-initialization/lines-366-385-7wyeyzp8/result.json`) Focused capture-history result (`swifttla-proof-evidence/focused-initialization/lines-250-303-8u52p2e3/result.json`)

**Conditional arm binding.** Each integer RHS read must name its last preceding writer on the selected arm. In the fresh `f6c087e0` packet, the selected `<2>targets` step of `ActualConditionalHistoryMatchesTheAuthoredArms` passed for both arms. Every certified integer row targets the corresponding authored field in order, including repeated targets. The focused result uses the imported row projections. The existing wrong-writer control also passed in the separate compiler run. Target-order proof (`swifttla-proof-evidence/focused-initialization/lines-282-309-osgbjyr8/result.json`) · Compiler packet and control (`swifttla-proof-evidence/m34-conditional-matched-f6c087e0c977-fresh/result.json`)

The common payload repair discharges the formerly failing `NodePayloadMatchesSource` application in each arm. When both arms directly extend the same arithmetic domain, the parent’s selected support step accepts their emitted row certificates. On fresh compiler output at `de16d53f`, the entire emitted source range of both arm certificates passed with the retained imports. First fresh arm (`swifttla-proof-evidence/focused-initialization/lines-1-264-sy_rkkq8/result.json`) · Second fresh arm (`swifttla-proof-evidence/focused-initialization/lines-1-264-t87fhugr/result.json`) First arm payload (`swifttla-proof-evidence/focused-initialization/lines-208-230-b38_9ink/result.json`) · Second arm payload (`swifttla-proof-evidence/focused-initialization/lines-208-230-xkiua_z7/result.json`) · Shared domain (`swifttla-proof-evidence/focused-initialization/lines-189-196-ly5jw9rq/result.json`) · Parent support step (`swifttla-proof-evidence/focused-initialization/lines-209-211-v2xarmsm/result.json`)

`DirectCopyRoutesAgreeWithRecordedPrefixes` now proves prefix alignment for an arbitrary finite write list and a recorded table that starts with the entry routes and updates the written key at every position. The full theorem passed on retained imports. The generated arm still has to establish those table premises for the captured reads and apply the rule. The fresh action parent now applies the rule to a recorded writer table. Both selected index steps passed after separating the table recurrence from its application. The row-length step consumes the lengths already proved by both arm certificates. Writer alignment (`swifttla-proof-evidence/focused-initialization/lines-315-320-9dkrf_ni/result.json`) · Row proof (`swifttla-proof-evidence/focused-initialization/lines-196-256-o_m_a0ta/result.json`)

At local `1dd4ce6c`, fresh compiler output contains the byte-exact checked proof of `PhysicalAssignmentOperandsMatch` for both arms. It connects the actual RHS node count, kind, literal and child indices to the authored row columns. All 90 other TLA/CFG inputs in the packet match the earlier packet. At local `870cc218`, the fresh action proof derives `PhysicalAssignmentReadsMatchRoutes` from the emitted operands and last-writer maps for both arms. All 118 obligations in the selected read route and its consumer passed, with imported dependencies unchecked. The physical root step passed on a retained diagnostic candidate. On fresh compiler output at `2495c141`, `RenderedRhsTerms` derives the literal, read and addition equations from the actual terms in both arms. `RenderedRhsGuards` derives the overflow test at each addition from its emitted child operands. The complete term and guard selections passed with imported dependencies unchecked. The full action run reported timeouts at lines 176 and 182 comparing each emitted branch with its guard table and next-state frame. Its final step at line 1325 also needs the state-level consequence that the selected check passes exactly when the source failure history is empty. The configured parent awaits the repaired action theorem. Terms (`swifttla-proof-evidence/focused-initialization/lines-429-648-rad0rjdv/result.json`) · Overflow guards (`swifttla-proof-evidence/focused-initialization/lines-649-779-jo5jx438/result.json`) Fresh read-route consumer (`swifttla-proof-evidence/focused-initialization/lines-329-428-nxtz0uda/result.json`) · Root step (`swifttla-proof-evidence/focused-initialization/lines-433-468-09hzu6rx/result.json`) Operand proof (`swifttla-proof-evidence/focused-initialization/lines-280-327-l6rckss1/result.json`) · Fresh packet (`swifttla-proof-evidence/m34-operand-columns-1dd4ce6c090a-fresh/result.json`) Reusable writer rule (`swifttla-proof-evidence/focused-initialization/lines-281-342-9_fwauas/result.json`)

- [ ] **M3, frontend and TLA.** The emitted conditional now binds each integer read to its writer on the checked arms. For arbitrary arms, derive this from `scheduleAtomicStatements`: each assignment rewrites its RHS with the incoming replacements before installing the new binder. Connect each returned LET binder and RHS to the actual compiled binder ID and emitted read occurrence. A successful check of one returned arm leaves the production coverage theorem open.
- [ ] **M4, generated Swift.** Connect those same rows to the actual Swift captures and updates. Apply `CertifiedOrderedAssignmentListConstructsCompleteActionOutcome` and `OrderedAssignmentHistoriesRetainTheExactFirstFailurePrefix`. Carry the ordered completed writes, including repeated targets, into the observed result. Map a failing row to its action, arm, site, target, operands and preceding bindings. Execute the remaining Boolean update only on success.
- [ ] **Shared parent.** Make `ActualConditionalHistoryMatchesTheAuthoredArms` consume the derived history and check `NormalConditionalConfigurationUsesTheAuthoredArms` on freshly emitted outputs. Verify success, overflow with no successor, and the configured stuttering behavior.
- [ ] **Decision after one engineering day.** Vary the number and order of writes using the same rule and parent proof. On a passing baseline, redirect one read to an earlier write of the same numeric value. The identity check must reject it. If another action requires a handwritten proof, or the wrong writer passes, fix the row representation before extending to another family. These controls diagnose reuse and binding. Family coverage still requires a proof for arbitrary supported arms.

## Objective and completion rule

**Existing architecture.** The app and native checker use the same generated Swift machine type. The app sends a typed action. The checker enumerates actions and explores successors. Both reach the generated per-action visitor. M3 connects authored seed rules through the typed IR to the emitted TLA+ and CFG. M4 proves the shared Swift action implementation against that IR. M9 must establish what the checker covers when it explores that machine. Use the existing typed-machine example to judge the effect of a milestone on authors and callers.

For every program accepted by the actual `#spec` frontend, establish preservation of its independently defined source meaning through the compiler IR and actual generated Swift, TLA+ and CFG. Observations must include complete initial states, labeled transitions, hidden control, every reached model failure with payload and preceding bindings, and selected checking semantics.

Build a small independently verified Swift/TLA translation first. Use that subset of `#spec` to implement and prove larger compiler components. Preserve the working product throughout.

**A milestone closes only when an algorithmic/compiler premise is derived under the explicitly approved foundations and its checked result is consumed by the parent.** A newly authorized trusted connection is reported as trust, never as a mechanically discharged theorem. Moving any other missing premise into a helper or child theorem does not discharge it.

Track **soundness** and **coverage** separately for each family. Soundness relates a checked translation to independent source meaning. Coverage quantifies over the family accepted by the production frontend and establishes that the translation and its evidence are produced for every member.

For a certificate-based milestone, name the checked result that shows a valid certificate preserves the independent source meaning. Name the checked result that shows the actual compiler returns a valid certificate for every supported input under the stated bounds. The parent theorem must apply the first result to the certificate supplied by the second.

Universal preservation does not mean every model-checking run terminates. For bounded, interrupted or sampled execution, prove sound results and explicit incompleteness. Do not require identical exploration order between engines or silently remove semantic states because execution cannot enumerate them.

## Workspace and tracking

- Main repository: `/Users/alex/Development/SwiftTLA`.
- Existing implementation lane: `/Users/alex/.codex/worktrees/proof-integration-lane/SwiftTLA`.
- Existing local branch: `codex/ordered-int-range-link-2f`.
- This file is the active bootstrap checklist. Earlier plans and receipts remain historical evidence; do not inherit their completion claims without checking their scope.
- Recheck the current lane, revision, working changes and active validation processes before implementation. Preserve other work. Do not create a replacement lane merely to avoid understanding the current one.
- Never edit, stage or overwrite `Verification/Semantics/LanguageCompositionChecklist.md`.
- Use GPT-6.2 Sol agents for disjoint work. One coordinator owns shared integration and the guarded validation queue. Preserve the existing host limits and authorization for each command.
- Saving this plan and its companion goal does not activate a goal or start implementation.

For each completed milestone, add a short receipt beneath that milestone naming:

1. The exact implementation assumption discharged.
2. The code revision and checked replacement theorem.
3. The consuming parent and its checked result.
4. The remaining owned and external assumptions.
5. Separate regression and hosted-admission evidence, if available.

Do not check a milestone complete on the strength of examples, mutation tests, source hashes, obligation counts, CI success or abstract models with assumed implementation connections.

## Architecture and foundations

### Product, proof suite and provenance

Keep one checkout with a one-way dependency. SwiftTLA owns the DSL, compiler, generated machine and developer-facing checker. An application can build and use them with the proof suite and evidence store absent. The proof suite consumes an exact product revision. The validation evidence repository records which product and proof revisions passed, with tool pins, input hashes, results and scope.

SwiftTLA owns an optional interface for validation. Use the existing CLI and packet exporters as the starting point. When invoked, the interface exposes the actual compiler outputs and the inputs needed to check them. Application code continues to use the ordinary typed machine API. Private compiler types stay inside the product. The proof suite consumes the exported data and checks its correspondence to the pinned source and actual outputs. The validation evidence repository retains the resulting receipts.

**Portability criterion.** The same guarded proof invocation must work when the product checkout, proof sources and evidence destination have unrelated paths. Only those locations and revision pins may change. The theorem, selected obligations, input digests and checking limits must match the co-located run. Today the batch runner resolves proof sources relative to its working directory and records one Git HEAD. Use the next scheduled run of an existing parent to demonstrate this criterion before claiming extraction is trivial.

### What a Swift author needs to understand

Track product experiments, reader feedback and API decisions in the product ergonomics checklist (product workstream). Its E identifiers refer back to M milestones when a proposed feature changes semantics.

Keep the developer's workflow short: declare the rules once, send a typed action, check a named property, then inspect or replay a failure. Each step should speak in the author's state, action and property names. Certificates, proof scripts and compiler binding IDs belong behind the validation interface. The checking report must still say which starting states, properties and bounds it used.

Use the current standalone examples as design controls. In `BoundedCounter`, the call site already reads `try machine.send(.advance)` and returns typed before and after values. Writing that same one-step rule requires a one-case process domain, a step enum, an algorithm scope and `Each`. A process can affect termination, enabledness and hidden control, so first test whether it is implicit in an existing simpler form. The README clock illustrates a different cost: readers must trace nested `Either` branches to understand a single rollover. Swift's ordered `if/else` is suitable for mutually exclusive branches. It would change the meaning of an `Either` whose guards overlap. Preserve explicit choice wherever the machine permits several outcomes.

| Developer decision | Product behavior to aim for | Proof that must support it |
|---|---|---|
| What does this action do? | Read the guard and state updates together. See which values an update reads and where the atomic action ends. | The frontend derives binding identities and update order. Both emitters preserve the same action, including reads after writes and failures before commit. |
| What happens when I send it? | Use the generated action and state directly. Distinguish a disabled action, an ambiguous choice and an evaluation error. | The application wrapper and explorer use the shared visitor correctly for their respective purposes. Exploration covers each eligible alternative. |
| What did my check establish? | Name the property, starts, assumptions and completion mode. For a violation, show the first actionable source location, before-state and path. Expose choice details when a label alone cannot reproduce the path. | Checking preserves selection and scope. A displayed witness can be realized by the generated machine. Retain the full ordered failure history behind the concise report. |

**First design experiment.** Walk an unfamiliar Swift developer through the existing counter and clock before explaining the DSL. Ask them to predict the second `.advance`, the result of ticking at 23:59:59, and which starts the documented native checker explores. Then ask them to change the counter limit and check a named property without rewriting the transition. Record where the source or API forced a guess. Try a documentation or example improvement first when it resolves the guess. If syntax is the obstacle, sketch one alternative against the existing typed IR. Accept a shorthand only when it preserves state, labels, choices, failures and hidden control, and its lowering feeds the existing parent theorem. An extra assignment should reuse that theorem. This experiment informs product design and gives no milestone proof credit.

### Retain

- The public `#spec` language and every currently accepted form.
- The typed compiler IR, layouts and binding identities.
- Generated Swift suitable for iOS; no executable proof-language dependency is introduced into the implementation.
- Independent native and TLC execution, upstream examples and meaningful regression tests.
- Existing mathematical results whose premises match the implementation.
- Existing guarded, focused proof diagnostics and retained source-bound packets.

### Change

- Use the user-approved, narrowly reviewed source-to-formal interpretation of the Swift constructs used by proof-critical code. Mechanically check the resulting algorithmic preservation obligations; do not extend the SIL interpreter.
- Simplify our implementation into that subset where this makes verification easier. Restricting implementation syntax must not restrict accepted `#spec` programs.
- Reuse the existing IR rather than creating another competing expression representation.
- Progressively replace expected-output templates with sound interpretation of actual outputs.
- Establish one complete observation contract across source semantics, IR, generated programs and checkers.
- Move suitable compiler passes into `#spec` after their required subset is verified; their generated Swift must become the implementation actually invoked.

### Explicit foundations

**16 November user decision (supersedes earlier M1 interpretation gates):** Trust documented Swift language and standard-library semantics, their faithful implementation by the Swift toolchain, and a small explicitly reviewed interpretation of the actual compiler constructs and source bindings. The intended result is checked expansion preservation under the reviewed Swift interpretation. This does not trust the entire reduced SIL interpreter, parser, lowering, emitters, selection logic, or compiler correctness. Existing proof-system and exact-byte-loading foundations remain. Stop SIL allocation/borrowing/register and whole-dump punctuation work; preserve its completed receipts as historical results.


Trust documented Swift language, compiler, standard-library and runtime behavior, and explicitly named, pinned external parsing and proof-tool contracts. SwiftSyntax supplies parsing, not a proof of repository-owned extraction or normalization. TLC's documented checking contract is an external foundation; correct construction of its inputs and interpretation of its outputs remain owned obligations.

Apart from the explicitly scoped reviewed source interpretation, every repository-owned parser adapter, builder, serializer, lowering pass, decoder, helper algorithm and checking algorithm needs a proof or an explicitly open obligation. Resource availability and machine-capacity conditions must be stated; resource exhaustion is not a model failure and must not become a silent restriction of the accepted language.

No general Swift verifier, new public DSL, prover migration or wholesale product rewrite is planned. No new library, rule checker or interpreter may quietly become an additional trusted compiler.

## Milestone checklist

### M0 — Establish the complete observation contract and dependency map

**Assumption targeted:** “The representations being compared contain everything the preservation claim requires.”

- [ ] Record accepted source routes by syntax, type and placement, with their actual parser, builder and compiler owners. An enum or corpus inventory is not accepted-language coverage.
- [ ] Define canonical observations for complete states, labels, hidden control, ordered reached failures, preceding bindings and checking selections.
- [ ] Keep semantic results, exploration completeness and operational failures distinct.
- [ ] Identify every information-losing projection. First-failure APIs may remain convenience projections but cannot define complete observations.
- [ ] Connect initialization, action and checking parents to the shared observation contract and list their unresolved implementation premises.

**Result/consumer:** Shared observation definitions and explicit projection obligations for initialization, action and checking composition.

**Exit:** Every required observation has an owner and every known lossy projection is named. This is bounded enabling work, not compiler-proof credit. Do not turn the inventory into a prerequisite research campaign before M1; expand it alongside implementation.

### M1 — Close the actual expansion branch

**Active source-level route, 16 November:** Earlier SIL and mechanically proved interpretation requirements below are historical and superseded by the user decision above. The source mapping is trusted; the helper effect, caller safety and traversal preservation are proof obligations. M1 has passed under this revised foundation; receipts and exact remaining assumptions follow.

Reviewed source identity: lane base `0b044a38d48168c9b02f4b22b179815f493cc2f6`, uncommitted `Sources/SwiftTLA/StraightLineAssignmentCheck.swift` SHA256 `9dc886404fa0b901254582079511b1e7f122a6a8c99313058cdb24e7e82a8a9d`. The mapping covers `orderedIntCertificate` lines 46–58 and `appendOrderedIntExpansion` lines 76–81. This is a human-authorized interpretation, not a source hash theorem.

| Actual source/binding | Reviewed formal meaning | Obligation checked rather than assumed |
|---|---|---|
| local `pending: [(origin: Int, expanded: Bool)]`, `popLast()` tuple binding | `SwiftPendingArray`; take last element and `SwiftArrayRemovingLast`; zero-based Swift indices map to one-based ghost frames | Nonempty stack, origin range and representable subtraction follow from traversal/tree invariants and stated machine bounds. |
| `source[origin - 1]`, `.add(let left, let right)`, `if !expanded` | `SwiftSourceArray`, enum payload selection, Boolean branch selection in `ReviewedSwiftExpansionIteration` | Index safety, child identities and branch conditions derived from the source view and current frame; allocation establishing that view stays M2. |
| exact private call labels `origin:left:right:to:&pending` | bind three Int values and the sole inout array to `ReviewedSwiftExpansionHelper` | Helper gets the post-pop array, not the pre-pop array; no caller-supplied execution history. |
| helper appends `(origin,true)`, `(right,false)`, `(left,false)` | three sequential `SwiftAppendPendingFrame` applications using general `SwiftArrayAppending` | Derive the resulting array and each capacity precondition, then prove equality with `ExpandedVisitFrames`/`ReplaceTopVisitFrame`. |
| helper returns, then `continue` | return the updated value-array through inout; skip remaining emission/guard code and re-enter loop | Derive continue control and preservation of `completed`, `nodes`, `origins`, `indices`, `source`, `expressions`, `position` (the `untouched` projection). |

`frame.prefix`, `opened`, `done` are ghost data; erased from actual arrays. `current` relates `nodes/origins/indices`, and `completed` relates the actual completed-root sequence. This step assumes that pre-state representation and `CompilerOccurrenceTree`, not their establishment by the allocation loop. The helper has no escaping closures, user-defined element operations, extra inout aliases or other writes. Swift value semantics and the exact lexical/type/method binding above are reviewed foundations.

General contracts: [Array append](https://developer.apple.com/documentation/swift/array/append(_:)), [popLast](https://developer.apple.com/documentation/swift/array/poplast()), [Swift control flow](https://raw.githubusercontent.com/swiftlang/swift-book/main/TSPL.docc/LanguageGuide/ControlFlow.md), [inout parameters](https://raw.githubusercontent.com/swiftlang/swift-book/main/TSPL.docc/LanguageGuide/Functions.md). Trust these documented contracts and the toolchain implementation, not compiler-version equivalence inferred from current documentation. Sufficient storage/normal execution is explicit; allocation failure is not a model failure or a silent restriction of accepted syntax. Existing machine-capacity premises remain unchanged. The old quotation is retained only for historical mathematical results and is removed from the expansion parent's dependencies.


**M1 result — checked expansion preservation under the reviewed Swift interpretation (16 November):**

- [x] Review and identify the exact production helper and caller, with documented operation contracts and a narrow trusted source mapping.
- [x] Derive the parent/right/left sequence update from three general append operations (`ReviewedHelperDerivesThreeAppends`).
- [x] Derive post-pop arguments, selected children, branch/control and unchanged caller storage (`ReviewedExpansionDerivesPendingReplacement`).
- [x] Derive source-index/Int/append-capacity safety from the existing traversal invariant, occurrence-tree contract and machine bounds.
- [x] Replace the old quotation in `ExpandingACompilerFramePreservesAllLoopInvariants`; check the complete changed parent.
- [x] Check its unchanged consumer `CompilerTraversalStepPreservesInvariantsAndMakesProgress` against the new parent.
- [x] Preserve and reuse the actual source child-order mutation control; complete guarded static and cleanliness checks.

Fresh uncached pinned receipts under `.git/swifttla-proof-evidence/focused-initialization/`: helper `lines-3833-3859-g0r9oyyg/result.json`; caller `lines-3863-3903-dc5maia_/result.json`; requested parent `lines-3970-4002-drs649p5/result.json`; next consumer `lines-4049-4104-mfbaw30c/result.json`. All use rule SHA256 `40881a1baec75ef6e5027972c61f0069141659b5f26fbe6e086d0f1fedb09152`. Individual receipts honestly remain `FOCUSED_PASS_DEPENDENCIES_UNCHECKED`: early dependency proof `lines-1-2847-52i4s3tj` has identical first 2,845 lines; occurrence/invariant dependency proof `lines-3091-3893-e5ob0hbu` has identical first 3,626 lines. Required prior results are reused, not attributed to the fresh parent invocation.

The real-source reversal remains retained at `compiler-expansion-named-helper-reversed-01/`: its Swift source differs from the current positive capture only by swapping the left/right child append statements. Its original-operand rejection passed in `lines-1-31-zxduaiyw/result.json`. The current production source exactly matches `compiler-expansion-named-helper-01/compiler-source.swift`. These are consistency/regression receipts, not proof of the trusted mapping. No new compiler build or CI run was needed. Guarded static and diff checks passed; the protected checklist is unchanged.

**Removed algorithmic premise:** the branch's pending update, caller bindings/control, safety and invariant preservation are derived, not supplied as a successful trace or asserted helper correctness. **Explicitly trusted connection:** the exact reviewed Swift source and its lexical/type bindings denote the listed formal operations. That interpretation was not mechanically verified. The old quotation and completed SIL proofs remain preserved historical assets and are not dependencies of the new expansion result.

**Next unresolved premise (M2):** derive `CompilerOccurrenceTree(view,count)` from the actual allocation loop and establish the traversal pre-state representation. Then connect emission/guards and completion to the actual implementation. This branch result does not establish complete certificate production, initialization preservation or generated Swift/TLA equivalence. Resource sufficiency remains explicit; other accepted forms remain accepted and open.

<details>
<summary>Historical M1 work and superseded interpretation gates</summary>

**Current bounded experiment — no M1 assumption discharged:** The previous 140 structural sections and complete 697-obligation composition finished successfully on their retained bytes (`focused-initialization/lines-1-564-7t4o4xcy/result.json`). Stop extending whole-dump scope proofs. The pinned compiler now captures an exact named production function after `MandatoryInlining`, with raw diagnostics retained unchanged. The real three pushes moved into private `appendOrderedIntExpansion`; its actual caller still supplies origin/left/right/pending and performs `continue`. The helper capture is 7,116 bytes with one observed function body; matching caller/helper captures have identical compiler and module-source inputs. The obsolete unbound SwiftSyntax quotation producer, its CLI and its three retention tests were retired, with snapshots retained; the mathematical results remain. Existing `OrderedAssignmentLoweringTests.repeatedIntSubtreesRetainTheirOccurrences` remains the behavioral owner.

Current checked sub-result (16 November): `CapturedHelperBodyHasACompleteExecutionHistory` now consumes a derived complete 37-step history for the captured byte span `[4057, 6932)`, including debug instructions, three ordered appends, cleanup and normal return. Histories are derived from `HelperExecutionInputs`, not assumed completed. The reusable append rule, three-append parent, whole-helper execution theorem, edge-instruction source binding and complete source consumer passed on their current inputs. A named-instance operand-binding obstruction was repaired by replacing the interpreter's local operand `LET` with explicit `SILOperands`; both preservation of the original uninstantiated definition and correct imported binding were checked. Lexical decoder definitions and actual Swift source are unchanged. Receipt: `.git/swifttla-proof-evidence/compiler-expansion-helper-proof-01/helper-body-checkpoint.json`.

Current entry-binding sub-result (16 November): `ActualEntryBindsTheHelperParameters` checks the captured entry bytes `[3928, 4057)` and their five distinct typed parameter registers. `EntryBindingEstablishesHelperExecutionInputs` derives register lookup and freshness conditions from positional binding, for arbitrary integer arguments under the existing array-capacity premises. `CapturedEntryAndBodyHaveACompleteHelperHistory` consumes both entry decoding and the checked helper-body result; it assumes neither `HelperExecutionInputs` nor completed execution history. All three complete candidates passed with imported dependency status recorded separately. Receipt: `.git/swifttla-proof-evidence/compiler-expansion-helper-proof-01/entry-binding-checkpoint.json`.

Current declaration-framing sub-result (16 November): `DeclaredHelperSpanHasACompleteExecutionHistory` passed after its failed composition leaf was repaired with an explicit entry/body-history cut. Its source checks derive the actual declaration symbol and signature, matching footer, five complete intervening comments, and contiguous boundaries through the checked entry/body to the final newline and EOF. The local span is `[3273, 7116)`; selection from the diagnostic prefix before byte 3273 is not established. Receipt: `.git/swifttla-proof-evidence/compiler-expansion-helper-proof-01/declaration-framing-checkpoint.json`.

Current whole-helper-capture sub-result (16 November): `SelectedHelperCaptureHasACompleteExecutionHistory` passed after consuming the checked prefix grammar and previous declaration-to-EOF result. All 22 diagnostic records and both comments before byte 3273 are checked against exact source bytes, with contiguous coverage from offset zero. The existing loader now admits the actual caller capture under separate `CallerInput` byte facts; its isolation control caught and then rejected a filename collision, guarded static passed after repair, and a proof-only diagnostic consumed both actual files without conflating their bytes. This input-boundary diagnostic is not compiler-proof credit. Receipt: `.git/swifttla-proof-evidence/compiler-expansion-helper-proof-01/selected-helper-checkpoint.json`.

Current caller-to-helper sub-result (16 November): `ActualCallerOperandsSupplyTheCheckedHelper` passed after consuming the complete source-bound `function_ref` and adjacent five-argument `apply` checks, the operand-preservation proof, and the checked whole-helper history. The callee symbol matches the independently loaded helper declaration; operand order is derived from actual caller bytes. `CallerSuppliesExpansionOperands` still explicitly supplies predecessor register values and the pending pointer. This is a local syntax/operand-to-history result, not direct-call operational refinement. Receipt: `.git/swifttla-proof-evidence/compiler-expansion-helper-proof-01/caller-helper-checkpoint.json`.

Current borrow-to-helper sub-result (16 November): `ActualBorrowedCallSuppliesTheCheckedHelper` passed as a complete candidate after its failed theorem-application leaf passed in isolation. Actual caller bytes `[36570, 36641)` decode to `begin_access`; the following comment is checked through the adjacent reference. The existing `SILExecute` rule derives the pending operand `%382`, preserves array/memory/stack and establishes its local access scope. The consumer derives the helper history from that state, rather than assuming the post-borrow operand or a completed history. The earlier `%218` address and other operand/control/capacity conditions remain explicit. The proof statement and assumptions are byte-exact; the application uses the existing pinned Zenon tactic after SMT timed out. Receipt: `.git/swifttla-proof-evidence/compiler-expansion-helper-proof-01/borrowed-caller-checkpoint.json`.

Current call/return sub-result (16 November): `DecodedBorrowAndCallHaveAReturningExecution` passed as a complete candidate. It consumes the checked borrow/source/helper result and the checked call-frame rule, deriving a returning execution and the updated inout array rather than assuming a completed history or returned result. Reference/result names may be rebound; their newly introduced freshness premises were removed. Caller register, memory and stack preservation is explicit outside those writes. That checkpoint preceded the register-rebinding repair: the artificial borrow freshness premise is now removed, and the affected dependencies and returning consumer passed again in `focused-initialization/lines-1-36-u42ln2nk/result.json`. This remains a result in the restricted semantics, not a checked adequacy theorem for actual Swift. Receipt: `.git/swifttla-proof-evidence/compiler-expansion-helper-proof-01/returning-caller-checkpoint.json`.

This is not M1 closure. The actual caller must still supply predecessor address/argument values and capacity preconditions; caller function/block selection, pop/source-child selection/condition, cleanup/continue and the requested expansion parent remain open. Call/return is checked within the restricted semantics; its adequacy to actual Swift remains open. Documentary adequacy of the restricted SIL primitive semantics remains manually reviewed, not a checked Swift-to-formal theorem. The requested parent still consumes its old quotation, so no compiler assumption has been removed from that parent and no checkbox is closed. Imported dependency status is recorded explicitly; whole-candidate passes do not silently certify every imported module.

Current append-refinement sub-result (16 November): `CompilerExpansionAppendRefinement.tla` states an independent normal-return contract over logical storage and proves the reduced append call matches every return allowed by that contract. The relation covers the full array, injective local-storage identities, consumed argument, invocation-local stack/access state, unit result and unaffected registers. It also constructs a contract-satisfying post-state; that is contract consistency, not a proof that allocation succeeds. The primitive contract is an explicitly manual formalization of the authorized Swift/SIL foundation, not a mechanically proved translation of English documentation or a pin-equivalence claim. Initial representation, exclusive access and enclosing call-frame interpretation remain open.

`AppendAddsFrame` now derives and consumes the refinement inputs without adding premises to its existing theorem. `ThreeAppendsHaveConnectedExecutionHistories` and `HelperInstructionsHaveACompleteExecutionHistory` consume the strengthened append histories. `HelperExecutionHistory` carries the refinement at actual helper instructions 13, 23 and 33. The existing `CapturedHelperBodyHasACompleteExecutionHistory` passed against the retained 7,116-byte compiler capture with these exact changed imports. Production Swift is unchanged. No assumption has yet been removed from the requested traversal parent; M1 remains open.

Checked candidates (all are `FOCUSED_PASS_DEPENDENCIES_UNCHECKED`, with the changed dependencies checked separately): `.git/swifttla-proof-evidence/focused-initialization/lines-1-204-2eg9km1i/result.json` (refinement), `lines-1-304-80km2hvy/result.json` (append parent), `lines-1-135-kobsvnvi/result.json` (three appends), `lines-1-175-giobul2r/result.json` (helper), and `lines-1-51-y4ccuypl/result.json` (source-bound helper-body consumer). The last receipt binds the exact new imports and capture. Other downstream candidate import directories have not been upgraded or rechecked by this work.

Next: complete semantic adequacy for the remaining helper operations and call-frame representation before extending caller-path proofs. Derive initial representation and operation preconditions, then compose the instruction rules with the existing source-bound helper result. After that, derive predecessor address/origin/child values, enclosing control and capacity from actual instructions and the traversal invariant. Make `ExpandingACompilerFramePreservesAllLoopInvariants` consume the complete branch connection before closing M1. Keep primitive-contract formalization, checked repository abstraction, regression evidence and hosted admission separate. No checklist milestone closes from the append refinement alone.

Historical M1 demanded mechanically verified source interpretation; that demand was explicitly replaced by the 16 November reviewed-interpretation foundation above. No historical receipt is relabeled as a proof of that foundation.

**15 November execution checkpoint — dependency work, no compiler assumption discharged:**

- Active lane remains based on `0b044a38d48168c9b02f4b22b179815f493cc2f6`; this checkpoint describes uncommitted work.
- Added actual Swift syntax quotation and a proof-input producer. The statement interpretation reads operands from syntax and handles pop, indexing, add-case bindings, append order and `continue`; its supported grammar is independent of the captured program record.
- `ExpandingACompilerFramePreservesAllLoopInvariants` now consumes the interpreted pending-state correspondence. Its original invariant conclusion and premises remain; the additional conclusion states array-capacity conditions explicitly. The selected modified section and downstream traversal parents passed the pinned, uncached check on exact current rule bytes. This is **not** a complete-module or implementation-link result: earlier dependencies remain outside this selection.
- Receipt: `/Users/alex/Development/SwiftTLA/.git/swifttla-proof-evidence/focused-initialization/lines-3628-4084-filx98te/result.json`.
- Regression only: `CompilerExpansionSourceTests` passed 3 tests; static checks passed. No CI/admission claim, commit or push. The protected language checklist is unchanged.
- **Next unresolved premise:** the quotation denotes the compiled Swift function with complete enclosing case selection, lexical/method bindings and correct encoding; the interpretation must be justified against the authorized Swift semantics. The reader currently proposes syntax rather than proving this premise. The freshly emitted standalone quotation proof also needs integration checking. Source mutation retention tests are not mathematical rejection evidence.
- Keep every M1 box open. Close the source-binding/interpretation boundary before allocation, further traversal results or new constructor families.

**Typed-source diagnostic checkpoint — no compiler assumption discharged:**

- The existing guarded `proof-prepare` path now accepts `compiler-expansion` and typechecks the actual certificate-builder file with all 89 actual SwiftTLA module sources supplying declarations. It does not rebuild the test suite or substitute a facade. The capture completed with exit 0, no diagnostics, and unchanged source inputs; static checks passed. The protected language checklist remains unchanged.
- Retained input: `/Users/alex/Development/SwiftTLA/.git/swifttla-proof-evidence/compiler-expansion-typed-ast-02/`. `capture.json` binds the compiler executable, command, module source hashes and complete 4,845,152-byte text AST. Its `interpretationProved` and `compilerAssumptionRemoved` fields are both false.
- The JSON experiment in `compiler-expansion-typed-ast-01` cannot supply local declaration identity: local `decl_usr` fields are empty. The text AST retains exact declaration locations. In the actual expansion branch, the three receivers resolve to `pending` declared at 43:13; operands resolve to `origin` at 48:20, `right` at 53:37, and `left` at 53:27; callees resolve to Swift's Array append. These are inspected compiler data, not a checked interpretation result.
- Next implementation boundary: consume the resolved statement tree and enclosing case/loop context in the restricted interpretation, with a checked connection from retained AST to proof input. Do not infer local identity from names, drop preceding cases, or turn the AST reader/serializer into a trusted repository-owned translator. The current token-based parent has not consumed this typed input. Do not add traversal lemmas or mark M1 complete while that gap remains.

**Source-binding gate checkpoint — no compiler assumption discharged:**

- Canonical SIL from the actual Swift compiler is retained in `.git/swifttla-proof-evidence/compiler-expansion-sil-02/`; the proof-only experiment is in `compiler-expansion-sil-interpretation-01/`. The text-AST checkpoint above is historical. Canonical SIL exposes resolved SSA operands, callees and control edges; this does not prove our interpretation of them.
- The exact unchecked path is `compiler_sil_function` (function selection), `sil_tokens` (tokenization and trivia removal), `sil_tla_token` (ASCII/UTF-8 token encoding), JSON retention, and a diagnostic `bb21` selection/insertion into `ActualSILExpansionInstruction1..40`. Enclosing control and entry bindings have not been derived. The earlier SwiftSyntax quotation path is separate and does not close these gaps.
- `check-initial-proof-step.py` copies the historical initialization packet and the candidate TLA module. Its current input manifest contains no current compiler SIL. The prover therefore cannot establish that its instruction constants denote that compiler output. Another source hash or round-trip check alone would not repair this semantic boundary.
- Useful dependency checks are retained: the first literal/Bool containing theorem and temporary-allocation containing theorem passed, followed by focused address/store/access/callee checks. The last actual call check, `focused-initialization/lines-4578-4581-1io6dknh/result.json`, is **NOT PROVED** (backend timeouts); the complete first-append theorem remains unfinished. All sessions are terminal. No new SIL result is consumed by `ExpandingACompilerFramePreservesAllLoopInvariants`.
- A pinned-backend UTF-8 string rejection was diagnosed and removed by preserving non-ASCII token bytes explicitly. The existing preparation helper and guarded static controls were updated; this is encoding engineering, not verified serialization or compiler-proof credit. The prototype also now represents argument consumption before stack deallocation, following the documented calling convention; adequacy remains open.
- **Stop extending the instruction interpreter.** The next gate is an authoritative raw-compiler-input boundary plus a checked certificate that validates relevant instruction selection, every token, ordering, enclosing control and resolved bindings against that input. The extractor/exporter must remain untrusted. Merely copying their output into another TLA constant is not this check. The raw-byte input contract and the pinned compiler's canonical-SIL semantic contract must be explicit; the repository-owned decoder and interpreter must be justified against them rather than treated as new trusted foundations.
- Acceptance remains outstanding: correct actual branch, reversed actual child pushes rejected, containing theorem and traversal parent checked on the same bound inputs. No source-binding experiment has passed these criteria. Preserve the existing proofs, accepted forms, pins and limits; no broader parser, traversal lemmas, new families, CI work or admission work until this gate is resolved.

**Input foundation explicitly accepted by the user:** “Accept exact-byte loading as an explicit foundation; prove every semantic transformation.” The foundation is limited to exposing the actual file bytes, length and absolute byte addresses to the existing pinned proof path. It does not cover function/block selection, tokenization, normalization, bindings, parsing into instructions or SIL interpretation. Those remain repository-owned proof obligations. No tool pin or checking limit changed.

**Source-bound store checkpoint — no traversal-parent assumption discharged:**

- The existing guarded `proof-step` runner now accepts a byte-input file. It retains the entire actual file and materializes only explicitly referenced fixed 16-byte pages as TLA input. Page N, element j denotes file offset `(N - 1) * 16 + j - 1`; no function/token selector runs in this ingress. Missing or out-of-range pages cannot supply default bytes. The input boundary is the explicitly accepted foundation, not a newly proved semantic translator.
- Actual retained canonical SIL SHA `5111e88a524d79ba927897223b12d70e97a5734e30948c5385ef337c3a5137aa`, 2,506,669 bytes, is now an input to the proof. All 89 current compiler module source inputs still match that capture at `0b044a38d48168c9b02f4b22b179815f493cc2f6`.
- `SILExpansionSourceBinding.tla` checks the full text of the store at byte offset 77,377 against a declarative store-spelling relation: operand, address, keyword bytes, all intervening whitespace and comment. Untrusted proposed operands are checked against loaded bytes; there is no `ExtractionMatchesSource` or `CorrectSerialization` premise. A concatenation leaf timed out; changing the representation to consecutive indexed spans passed at the same pinned limits.
- `ActualRightChildStoreHasSourceSpelling` and its consumer `ActualRightChildStoreDecodesFromInput` both passed together, selected lines 1–102, in `focused-initialization/lines-1-102-0vd780b_/result.json`. This is the complete small store-syntax experiment, not the complete expansion or initialization proof. The role “right child” still requires the enclosing binding proof.
- A separate one-byte raw-input corruption changed `%293` to `%292`; the negation of the original spelling predicate was proved in `focused-initialization/lines-73-78-zgfr2lh7/result.json`. This is neither a setup-failure rejection nor the required freshly compiled Swift child-push reversal control.
- **Next:** establish function/block selection and context, then the complete actual instruction sequence and entry bindings. The identical store text also occurs at line 9,422 in another function: matching one line cannot discharge selection. Do not resume general SIL instruction-interpreter expansion until the source-binding gate closes. The existing expansion parent consumes none of these new results yet; M1 remains open.
- Exact local receipt: `.git/swifttla-proof-evidence/compiler-expansion-sil-interpretation-01/source-binding-first-result.json`. Guarded static checks passed. No full initialization/traversal proof, Swift rebuild, CI, commit or push occurred; the protected language checklist is unchanged.

**Structural source-binding checkpoint — M1 remains open:**

- Exact-byte loading is the user-approved external foundation. Repository-owned span classification and composition remain checked obligations, not loader assertions.
- The actual SIL prefix `[0, 578)` now has a checked, gap-free structural parse with brace stack `<<109>>`. `DecodedScopeUnits1Through41` consumes the checked `CheckedStructuralUnitSuppliesScopeRange` and `CheckedScopeRangesCompose` rules. The generated proposal is untrusted; raw byte spelling, interval boundaries and stack transitions are proved.
- Receipt: `.git/swifttla-proof-evidence/compiler-expansion-sil-interpretation-01/source-scope-prefix-result.json`. The 41-unit generated proof passed after explicit type premises repaired theorem-application timeouts; this is not a complete-module or compiler-correspondence result.
- The prefix has **not reached the target function**. Complete source/function/block binding, the restricted grammar's SIL adequacy, actual entry bindings and instruction semantics, expression-parent consumption and the freshly compiled child-reversal control remain open. No compiler assumption or milestone was discharged.
- Next: extend this same checked source-prefix chain to the actual function and block; avoid a monolithic thousands-of-units proof until generation/application costs are controlled. Do not resume the unbound instruction interpreter or broaden the traversal proof.

**Source-binding feedback-path repair — M1 remains open:**

- All 140 original bounded structural sections were checked, but their flat aggregate could not prepare a selected obligation promptly. Those historical passes do not establish the new proof layout or compiler correspondence.
- Exact-byte ingress now exports one byte-fact conjunction per fixed block. Proposed literal pages and intermediate steps stay local to each section, and each used page is checked against the loaded file offsets. No source-selection or interpretation fact is supplied by the loader.
- The first aggregate leaf, importing all 140 sections, passed in 29.44 seconds (`focused-initialization/lines-4-6-4atltl9u/result.json`), versus an intentionally stopped prior diagnostic with no obligation event after 280 seconds. This is a preparation/consumption diagnostic; imported dependencies remain unchecked in that invocation.
- Fixed an actual proof-generator bug: proof-level renumbering had also changed singleton numeric tuples. The corrected first complete section passed; static regression now protects scope offsets. A changed proposed input page fails its file-offset matching leaf, rather than failing setup (`lines-65-67-42_bl7_t`).
- The next serial check stopped at section eight on two hash-token timeouts. Separating concrete byte reads from structural-rule application repaired the selected leaf (`lines-479-483-5_v2q7x1`) and its complete section (`lines-1-648-l008ugju`, 11.71 seconds), without changing statements, backends or limits.
- Current proposed packet: `.git/swifttla-proof-evidence/compiler-expansion-sil-interpretation-01/page-binding-scope/`. The serial recheck stopped on section 17 page-range timeouts. Explicitly proving each proposed page equal to the loaded bytes repaired the binding (`lines-93-94-_ao_ojkc`), range leaf (`lines-541-543-zsb5m450`) and complete section (`lines-1-685-l6u70ki9`). The aggregate composition leaf also passed (`lines-8-10-2mjmixbu`); a changed proposed page fails its intended equality obligation (`lines-93-94-uxsroyt7`). Byte-fact hiding stays inside section proofs; a rejected parent-level hiding optimization was removed. Remaining: check every section in this layout, check their structural composition, then establish actual function/block selection and decoding, entry bindings, statement interpretation and consumption by `ExpandingACompilerFramePreservesAllLoopInvariants`. No compiler assumption or M1 checkbox is closed. No Swift rebuild or hosted admission claim.

</details>

### M2 — Prove actual certificate construction

**Closed on 21 November 2026 at `1e48fccf`.** For any supported finite literal/read/add tree within the machine and resource bounds, the reviewed allocation and traversal determine the returned source, nodes, origins and indices. The compiler proof producer checks the captured arrays against the independent pre-call input using the same rule for every tree. The initialization parent consumes the result through `ActualInitializerExpressionCertificates` and `InitializerPlansInvokeCheckedExpressionParent`. The source-to-operation interpretation of Swift remains explicitly trusted.

The fresh compiler packet passed all 2,305 obligations in the generated module, including `CompleteInitializationMatchesActualOutputs`. The eight reusable rules passed all 875 selected obligations in their defining module. Each of the seven workflow corruptions has a checked refutation on the fresh bytes. Each original corrupted obligation timed out. The positive proof covers the concrete initialization pilot, and the certificate-construction rule covers arbitrary supported trees. Earlier imported results retain their previous checks. Hosted admission is separate. Local M2 evidence (`swifttla-proof-evidence/team-m2/integration/fresh-ranks-1e48fccf/m2-result.json`)

**Assumptions removed:** “The allocation loop establishes `CompilerOccurrenceTree`”; “traversal completes and covers every occurrence”; “the returned certificate is valid”; and “internal rejection guards cannot fire on supported inputs.”

- [x] Extend the same interpretation only as needed for the allocation loop, emission branch and final guards.
- [x] Simplify production code where this exposes an invariant directly.
- [x] Derive distinct source occurrence identities, including repeated subtrees, and correct child relationships from the allocation code.
- [x] Derive child-before-parent order, valid emitted indices, exactly-once emission, complete coverage and root-last ordering.
- [x] Prove termination and the relevant Swift array and integer preconditions. Account explicitly for operational resource limitations.
- [x] Derive certificate construction and validity from the implementation rather than an assumed completed trace.
- [x] Connect the derived result through `OccurrenceTreeTraversalConstructsAValidCertificate` and `ActualInitializerExpressionCertificates` to `InitializerPlansInvokeCheckedExpressionParent`.

<details>
<summary>Earlier M2 checkpoints</summary>

**16 November team integration — M2 remains open:** The shared rule now derives the reviewed Swift emission iteration and its rejection/index/capacity guards (`ReviewedEmissionDerivesTraversalStep`), consumed by the checked `EmittingACompilerFramePreservesAllLoopInvariants` and common step/progress parent. It also derives final return success (`TerminatedCompilerInvariantDerivesEveryReturnGuard`), consumed by `TerminatedCompilerTraversalSuppliesTheCertificate`. Integrated rule SHA256: `38c5e5832bd4dc7571cba26ea2b1d82d14586ed5843d4cf87a40d86ea8ca47a4`. Focused receipts: `lines-4140-4451-0t8kxvba`, `lines-4497-4550-ndbbfewt`, `lines-4553-4599-3fss3_a9`, `lines-4470-4521-gblimlnd`, `lines-4697-4714-cxmt0_m1`. These are dependency-scoped checks; unchanged prerequisites are retained results, not freshly rechecked imports. The updated expansion mapping and parent also pass (`lines-3865-3910-lgns_sdu`, `lines-3977-4009-damasutm`). The reviewed source interpretation remains explicitly trusted. Allocation ownership and traversal storage bounds have checked candidate proofs, but allocation completion, whole reviewed execution, and the actual initialization-producer consumer remain open. No new build, CI or admission claim.

**Traversal composition integrated:** `ReviewedCompilerIterationDerivesTraversalStep` and `CompilerTraversalPrefixesExecuteTheReviewedSwiftLoop` pass, and the fallback-free `OccurrenceTreeTraversalExecutesTheReviewedSwiftAndReturnsAValidCertificate` now derives complete reviewed execution and successful return from the retained termination theorem. Receipts: `lines-4909-5022-j9dgkeec`, `lines-5033-5082-ybfbowag`, `lines-5084-5135-y6m26ze9`; current integrated rule SHA256 `284aa0647517e4fb0431f4cee66a784a68af180b96198101d5dc4506b43af0ae`. It assumes the occurrence tree and typed source view, not completed execution, certificate validity, or a dummy read key. Allocation must still derive those source premises, and the real initializer producer must consume the resulting invocation theorem. Existing expression-plan fallback remains a separate layout-derived premise. No M2 checkbox closes yet.

</details>

**Result:** Actual construction produces a valid certificate for arbitrary supported finite literal/read/add trees under the stated machine/resource contract.

**Exit:** Under the agreed Swift interpretation and resource bounds, the expression parent uses one checked construction result for the actual return of `orderedIntCertificate` on every supported tree. For example, changing `x + x` to `(x + 1) + x` changes the input and certificate data. The same theorem and parent application must suffice; neither the author nor the proof maintainer should need a new handwritten traversal case. The separate integration check uses fresh compiler output: `CompleteInitializationMatchesActualOutputs` must pass and the existing corruption controls must reject the intended changes. Arbitrary-length initialization belongs to M6.

### M3 — Establish the independently verified #spec-to-TLA seed

**Assumptions removed:** “The seed parser/builder preserves authored meaning”; “binding and lowering establish IR invariants”; and “actual TLA/CFG emission preserves the IR.”

- [ ] Fix the minimal deterministic seed needed by certificate construction: typed scalar/identity values, finite sequences, reads, assignments, conditionals, loops and termination, plus only the required sequence operations.
- [ ] Define seed source semantics independently of the compiler implementation.
- [ ] Refactor the actual seed parsing, binding, lowering and emission path into proof-friendly Swift, reusing the existing IR.
- [ ] Prove accepted seed syntax maps to the intended source objects and typed IR, including names, scopes and layout identities.
- [ ] Prove actual TLA output, identifier/literal printing and CFG selection implement that IR, including control and failures.
- [ ] Establish `SeedTLATranslationPreservesMeaning` for arbitrary well-formed seed programs.
- [ ] Route covered production cases through the verified path; preserve all other accepted routes, explicitly unproved.

- [x] First emitted action, 21 November, local commit `9b20e83e`. Starting from the macro's retained source-action witness, TLAPS checked the actual TLA `stay` equivalence for every before/after valuation, including its complete frame and control transfer. The proof supplies a successor at each enabled entry. `ActualNextComposesTheCompleteLabeledActions` consumes it and the actual terminating action. Changing the emitted read from `last` to `first` provably changes the successor when the two values differ at entry. Source parsing, independent IR denotation, CFG selection and arbitrary action composition remain open. Fresh action proof (`swifttla-proof-evidence/focused-initialization/lines-1-71-wcbazlpm/result.json`) · Changed-read proof (`swifttla-proof-evidence/focused-initialization/lines-1-14-9j4pjui5/result.json`)

- [x] The actual authored declaration, raw label and assignment operands of the existing copy pilot now supply its source action. A reusable rule proves ordered copies for arbitrarily many captures given a valid plan. The concrete action consumes it, and the normal CFG selects the proved stuttering behavior. Fresh compiler packet (`swifttla-proof-evidence/team-m34/fresh-0dc98e3f/result.json`) · Authored bindings (`swifttla-proof-evidence/focused-initialization/lines-1-60-225obgro/result.json`) · Generic copy rule (`swifttla-proof-evidence/focused-initialization/lines-1-147-wt02ucae/result.json`) · Labeled Next (`swifttla-proof-evidence/focused-initialization/lines-1-136-fphh1u9q/result.json`)

- [x] Shared M3/M4 direct-copy result, 21 November. The production scheduler reads the previous route before recording a new capture. For every finite list of well-bound direct copies, `DirectCopySchedulerConstructsTheCompleteCapturePlan` derives `CopyPlan` under the reviewed Swift loop and binding interpretation. The emitted action proof equates the real receipt with that construction and applies `OrderedScalarCopyPlanPreservesTheCompleteBranch`. On two fresh compiler packets, adding `Assign(first, to: last)` changed both outputs to read capture 1 and write `first` from capture 2. The construction, action proof body and configured parent were byte-identical. `NormalConfigurationAndNativeDispatchPreserveSourceSteps` passed on both packets, including labeled transitions, stuttering and the normal CFG selection. General source extraction and arbitrary seed programs remain open. One-copy parent (`swifttla-proof-evidence/focused-initialization/lines-1-45-3iuu1yvz/result.json`) · Two-copy parent (`swifttla-proof-evidence/focused-initialization/lines-1-45-r2pcgzn5/result.json`) · Compiler-output comparison (`swifttla-proof-evidence/team-m34/fresh-4f7dd176/two-input-comparison.json`)

- [x] Literal/read/add assignment RHSs, local commit `914fb557`. For any finite list of certified RHS trees, one rule derives the ordered assignment history, the first overflow and its operands, the completed values, and the bindings before failure. For the freshly emitted `advance`, `ActualNativeAndTLAAdvanceAgreeOnTypedInput` equates the successor relations and failure sets on every typed entry. The shared parent `ConfiguredNativeAndTLAUseTheCertifiedCopyAndOverflowOutcomes` consumes it alongside the copy result. At the actual initial entry, assignment 1 writes `Int.max`, assignment 2 fails with operands `[Int.max, 1]`, and the action has no successor. The full TLA, native, CFG and shared-parent modules passed on this packet (826, 459, 19 and 40 obligations). Interpretation of authored and emitted Swift syntax remains reviewed. General physical correspondence for arbitrary seed programs and the overall M3/M4 milestones remain open. Generic assignment rule (`swifttla-proof-evidence/focused-initialization/lines-1-445-z1wsecgq/result.json`) · Fresh compiler packet (`swifttla-proof-evidence/team-m34-rhs/fresh-11/result.json`) · TLA action (`swifttla-proof-evidence/focused-initialization/lines-1-852-7zm_xx0w/result.json`) · Native agreement (`swifttla-proof-evidence/focused-initialization/lines-1-526-8q9jkb04/result.json`) · CFG (`swifttla-proof-evidence/focused-initialization/lines-1-32-v04sveb1/result.json`) · Shared parent (`swifttla-proof-evidence/focused-initialization/lines-1-74-7gz48an6/result.json`)

- [x] Production frontend for registered bare scalar copies and immutable aliases, local commit `68a16cd3`. The parser captures source locations at registration. The checked lexical rule derives each alias from the names visible at its declaration. The action proof takes its fields, labels, ordered reads and targets from the authored rows and matches them to the typed builder and scheduler. On the fresh copy packet, `NormalConfigurationAndNativeDispatchPreserveSourceSteps` and `ConfiguredNativeAndTLAUseTheCertifiedCopyAndOverflowOutcomes` consume this result. The generic rules cover finite well-bound copy lists. The actual packet exercises one bare copy, and a separate compiler test exercises an alias and rejects a stale capture. Which other authored spellings reach this frontend, including projected reads, remains open. Fresh packet and checked dependency chain (`swifttla-proof-evidence/direct-copy-frontend-20261122/m3-configured-parent.json`)

- [x] On local `6b3513ae`, `MasterAssignmentsAreSupported` gets each RHS constructor, read name and literal from the authored expression, with the returned source array supplying occurrence addresses. The checked child covers the exact source-proof bytes regenerated by the compiler. On that fresh packet, `ConfiguredNativeAndTLAUseTheCertifiedCopyAndOverflowOutcomes` consumes the actual TLA assignment history and native agreement, including the failure payload and preceding bindings. This closes the input connection for the checked straight-line assignment pilot. General translation for arbitrary seed programs remains open. Regenerated packet (`swifttla-proof-evidence/m3-next-seed-20261122/fresh-6b3513ae/result.json`) · Authored occurrence proof (`swifttla-proof-evidence/focused-initialization/lines-1-186-6isfhmgm/result.json`) · TLA (`swifttla-proof-evidence/focused-initialization/lines-1-852-xfmx634y/result.json`) · Swift (`swifttla-proof-evidence/focused-initialization/lines-1-582-jp46_iqe/result.json`) · Shared parent (`swifttla-proof-evidence/focused-initialization/lines-1-74-84u4ih4b/result.json`)

**Consumer:** Contracts of algorithms subsequently written in the seed.

- [x] The configured parent uses the actual generated Swift switch to select the copy or arithmetic visitor. For a supported finite catalog, one rule connects its visitor indices and action names to labeled steps. At local `59018ef2`, the fresh copy proof derives the full frame, including hidden control, and the arithmetic parent derives the selected visitor’s successful writes or reached overflow. The shared parent checked the exact operands, preceding `count = Int.max` binding, and absence of a successor. The copy and arithmetic backend modules were checked individually before the shared parent. Coverage of arbitrary seed programs remains open. Fresh packet (`swifttla-proof-evidence/m34-m9-configured-59018ef2/result.json`) · Copy dispatch (`swifttla-proof-evidence/focused-initialization/lines-1-396-m20zxz4a/result.json`) · Arithmetic (`swifttla-proof-evidence/focused-initialization/lines-1-605-hhab6g1p/result.json`) · Shared parent (`swifttla-proof-evidence/focused-initialization/lines-1-74-on3qs5jm/result.json`)

- [x] On local `fe5d5565`, the copy and overflow programs use one action-catalog rule. The generated TLA supplies each action's ordinal, the complete `Next` disjunction and the stuttering frame. The arithmetic program also selects the intrinsic evaluation check. The shared Swift/TLA parent consumes both programs' actual catalogs and the existing ordered success/failure proof. All 40 obligations in the shared parent passed on its freshly generated packet, using both actual CFG files. Seed-wide source binding, physical lowering and generated Swift execution remain open. Fresh outputs (`swifttla-proof-evidence/m34-both-catalogs-fe5d5565/result.json`) · Copy catalog (`swifttla-proof-evidence/focused-initialization/lines-1-240-eiowqshz/result.json`) · Arithmetic catalog (`swifttla-proof-evidence/focused-initialization/lines-1-116-19z9r6hn/result.json`) · Shared parent (`swifttla-proof-evidence/focused-initialization/lines-1-82-y2jc_h8u/result.json`)

- [x] Shared M3/M4 ordered-assignment result, 23 November, local commit `01877763`. For the authored `copy` and `repeatWrites` actions, the same assignment rule identifies the last writer of each read and the preceding bindings at overflow. `ActualNextAndFailuresUseTheCertifiedAssignmentHistories` joins the generated Swift visitor and emitted TLA for each label. `ConfiguredAssignmentCatalogUsesTheCertifiedHistories` consumes that result and proves that the invariant selected by the emitted CFG holds exactly when both action failure sets are empty. The complete parent passed on freshly regenerated output under the reviewed Swift interpretation. Coverage of arbitrary seed control and public `send` remains open. Fresh compiler packet (`swifttla-proof-evidence/m34-configured-selector-01877763/result.json`) · Shared histories (`swifttla-proof-evidence/focused-initialization/lines-1-132-cafpwp79/result.json`) · Fresh configured parent (`swifttla-proof-evidence/focused-initialization/lines-1-105-obbii6hh/result.json`)

- [x] On fresh output at `3fe9f1ab`, `ConfiguredCallWhileUsesTheAuthoredContinuations` consumes the saved and restored worker frames, continuations, and complete authored-body coverage for all 11 candidate slots of `ProcessProcedureFrame`. Every state satisfying this model’s input predicate is covered. Erasing required body coverage failed the negative control. The scalar owner and mixed guarded owner also passed their complete configured modules on fresh output at `479273f2`. The mixed owner retains an explicit uncovered-slot set. Scalar procedure (`swifttla-proof-evidence/focused-initialization/lines-1-364-1p006zgx/result.json`) · Guarded procedures (`swifttla-proof-evidence/focused-initialization/lines-1-435-_cosqi9v/result.json`). The proof for arbitrary authored control programs remains open. Configured parent (`swifttla-proof-evidence/focused-initialization/lines-1-428-e9748di2/result.json`) · Coverage control (`swifttla-proof-evidence/focused-initialization/lines-359-361-3rsj7hll/result.json`)

**Exit:** Proofs about generated TLA transport back to authored seed programs without an assumed repository-owned translation. One example is not this result.

- [x] On fresh compiler output at `154bacbb`, the authored initial bindings and declared start label now determine the configured initial control of the existing FinishingLoop model. `NormalConfigurationUsesOnlyAuthoredSequentialControl` proves that, at `value = 0`, emitted `Init` holds exactly at `pc = "advance"`. The same checkout derives the three returned pending-array slots from generated Swift. `ConfiguredSeedUsesTheTypedExpansion` consumes them with the emitted TLA under the reviewed Swift interpretation. Both local parent checks retain their imported dependencies. The arbitrary-program M3/M4 theorems remain open. Compiler inputs (`swifttla-proof-evidence/m34-shared-prefix-and-returned-slot-154bacbb06b8/result.json`) · Configured initial control (`swifttla-proof-evidence/focused-initialization/lines-1-30-lnzok310/result.json`) · Configured expansion (`swifttla-proof-evidence/focused-initialization/lines-1-47-tc9wzzen/result.json`)

- [x] On the retained `154bacbb` input, the two branchwise consumers resolve an authored read to the latest write on its own arm and derive that every later capture guard is false after a reached failure. The finite continuation rule is now committed at `97f3a61e`. The scoped physical checks used repaired proof bodies against the retained output. The canonical packet has an empty shared prefix. Finite continuation rule (`swifttla-proof-evidence/focused-initialization/lines-1-162-qzvp7ff_/result.json`) · Physical arm routes (`swifttla-proof-evidence/focused-initialization/lines-243-297-3r0s3z1v/result.json`) · Physical failure guards (`swifttla-proof-evidence/focused-initialization/lines-263-324-_bm6h_4p/result.json`)

### M4 — Establish the seed's generated Swift implementation

- [x] On fresh output at `479273f2`, `ActualInitialEventRecordsTheExactOverflowAndPrecedingBindings` consumes the equality derived from the actual native event and emitted TLA probes. Every initial state of `OrderedOverflow` reaches the second assignment with operands `Int.max` and `1` and preceding binding `count = Int.max`. The selected evaluation invariant fails and the configured action has no successor. The complete arithmetic backend and `ConfiguredNativeAndTLAUseTheCertifiedCopyAndOverflowOutcomes` passed on this packet. The shared parent uses the emitted configurations for `CheckedAdditionPrefixInitialModel` and `OrderedOverflow`. Backend (`swifttla-proof-evidence/focused-initialization/lines-1-943-sqpo0wnv/result.json`) · Shared parent (`swifttla-proof-evidence/focused-initialization/lines-1-136-s6wbd8xp/result.json`). The seed-wide generated Swift translation theorem remains open. Containing theorem (`swifttla-proof-evidence/focused-initialization/lines-293-452-7a122kfz/result.json`) · Consuming parent (`swifttla-proof-evidence/focused-initialization/lines-454-464-7_asxaro/result.json`)

**Assumption removed:** “The generated Swift machine executes the seed program proved through TLA.”

- [ ] Interpret actual generated Swift shapes and their runtime helpers through the restricted Swift semantics.
- [ ] Prove initialization, stepping, update materialization and action dispatch. For the same state, configuration and action, prove that every successful `send` commits a successor produced by the shared visitor. Account for the checking context and for how the wrappers handle disabled actions, ambiguous actions and evaluation failures.
- [ ] Prove required sequence operations, arithmetic, failure transport and hidden-control behavior.
- [ ] Discharge scope, helper resolution, indexing and overflow obligations; template equality alone is insufficient.
- [ ] Establish `SeedSwiftTranslationPreservesMeaning` and compose it with M3.

- [x] First parallel experiment, 21 November. In a diagnostic version of the initializer parent, the actual Swift initializer and switch tokens supply the hidden entry seed previously taken from the failure report. The complete `ActualInitializerEvaluatorsAreTypedAndAgree` theorem passed on that candidate. A one-byte initializer mutation selects `Done` under the same decoder. Token locations, lexical binding and Swift operation interpretation remain reviewed. Integrating this derivation into the normal proof producer and proving the generated Swift action remain open. Diagnostic parent (`swifttla-proof-evidence/focused-initialization/lines-2128-2229-tln7ubct/result.json`) · Changed-control proof (`swifttla-proof-evidence/focused-initialization/lines-28-103-ih0mu5mp/result.json`)

- [x] The generated Swift visitor and dispatch supply both labeled actions for the copy pilot under the reviewed Swift operation interpretation. The full native proof and its configured-behavior consumer were checked against the same fresh output. The checked proof bodies are in local commit `19d4a82e`. The labeled result quantifies over arbitrary before/after valuations independently of this pilot’s failing initializer. Native parent (`swifttla-proof-evidence/focused-initialization/lines-1-139-_j_7bf7w/result.json`) · Configured native/TLA consumer (`swifttla-proof-evidence/focused-initialization/lines-1-51-xf2ibecc/result.json`)

**Consumer:** Production compiler components implemented in the seed.

- [x] Generated Swift failure-buffer append, local `f09c132f`. The actual visitor catches and appends the bound error at two sites and returns that array. Under the reviewed Swift operation interpretation, `ActualNativeAndTLAAdvanceAgreeOnTypedInput` derives its returned reason from those sites for every typed entry of the emitted straight-line action. The configured parent consumes the result with the failure payload and preceding bindings. This action has at most one reached failure per invocation. Seed-wide translation and multiple-failure histories remain separate obligations. Actual compiler packet (`swifttla-proof-evidence/m6-prefix-20261122/fresh-f09c132f/result.json`) · Native parent (`swifttla-proof-evidence/focused-initialization/lines-1-582-c4vcl137/result.json`) · Shared parent (`swifttla-proof-evidence/focused-initialization/lines-1-74-7s3hae3a/result.json`)

**Exit:** Arbitrary seed programs have both actual-output connections. M5 can then use the seed as its independently checked bootstrap foundation.

### Parallel work and handoffs for M5–M10

**Current priority.** Close the conditional integer-arm connection in the [M3/M4 handoff](#current-m3m4-handoff). Its action result feeds M8. M9 still needs the selected predicates and complete machine observations. The dependencies below remain in force.

| Milestone | Work that can start independently | What the parent must receive before closure |
| --- | --- | --- |
| M5 — compiler pass | Use the actual M2 certificate call site to specify the seed pass's typed input and four returned arrays. Identify which seed operations this pass exercises. Give any missing operation to its M3 or M4 owner. | Once M3 and M4 cover those operations for the seed, prove the pass terminates, prove both adapters, and switch the production caller. The M2 expression parent must consume the new return under the same contract. Check the replacement with the independently established seed. |
| M6 — initialization | Use M2 now. Generalize the native-prefix argument from one failing initializer to an arbitrary declaration sequence. Work on the actual TLA failure and preceding-bindings connection against the same observation type. | The frontend supplies each ordered declaration and binding. The expression proof supplies typed outcomes. `CompleteInitializationMatchesActualOutputs` consumes these results for arbitrary sequence length, including successful completion and reached failure. M6 can proceed against M2 while M5 changes the producer behind that contract. |
| M7 — remaining expressions and initializers | As soon as the relevant value and binding contract is stable, divide by constructor family. For example, short-circuit Boolean operations and finite-set operations can have separate owners. Each starts from an accepted production route. | Each family supplies a reusable child theorem to the expression or initialization parent. Compose evaluation order, skipped operands, failure observations, and the distinction between a semantic value and the engine's ability to enumerate it. |
| M8 — actions and control | With an expression child available, work on assignment/update semantics and sequential control in parallel. Use the existing framed-action parent for writes and the actual dispatch path for labels and control. | The machine parent needs all source actions in both directions, with matching labels, state, disabledness and reached failures. Close each control route when its expression and action children supply those facts. |
| M9 — selected checking | Selection wiring can proceed before the whole machine proof: derive one real selection from its authored declaration through the native checker and emitted CFG. Keep exhaustive and bounded runs distinct. | For exhaustive checks, feed the actual selection, complete initials, transitions, failures and predicates into `ExhaustiveSelectedCheckingObservationsCompose`. Other modes need their own advertised outcome and completeness conditions. M6–M8 supply the machine facts for each covered route. |
| M10 — whole-language composition | As each production frontend route closes, attach its checked result to the accepted-program induction. Use the existing language checklist to find the next missing case. | `EveryAcceptedSpecPreservesMeaning` must cover all accepted forms on one compiler revision, including generated declarations and placement rules. Bind the final implementation and run hosted admission separately. |

**Parallel ownership.** One owner derives the authored rows and emitted TLA bindings. A second binds generated Swift operations to those rows. The coordinator owns the configured parent and integrates both results against the same fresh inputs.

**First shared M8/M9 goal**

At handoff, name the behavior already established for the shared visitor and the premise the parent still needs from action enumeration, failure recording or property selection.

- [ ] For one existing action route, have the action parent derive the labeled successors, disabledness, and full ordered history of reached failures from the actual lowering and outputs. Preserve repeated events, payloads, and preceding bindings.
- [ ] For one authored invariant-selection route, derive the property catalog and bindings from the actual frontend, native checker selection, and emitted CFG. Use `SelectionConstructorsComposeWithAnObservation` to establish that both backends select the authored invariant.
- [ ] On a fresh compiler packet, have `ExhaustiveSelectedCheckingObservationsCompose` consume both results for the covered routes. Derive its set of action-failure records from M8’s full history and prove exact membership. Keep the ordered history available for replay. The same rules must apply to the next occurrence of the action and to another supported invariant name without a handwritten proof. Record any remaining initial-state, predicate, or traversal premises separately.

### M5 — Bootstrap a real compiler pass through #spec

**Assumption removed:** “The separately handwritten certificate implementation matches the proved certificate algorithm.”

- [ ] Express certificate construction as a deterministic production `#spec` program, not an additional validation fixture.
- [ ] Prove its algorithmic contract and termination through the justified TLA translation, for arbitrary supported inputs.
- [ ] Transfer that result to its generated Swift using M4.
- [ ] Prove necessary typed input/output adapters, including source occurrence and binding identities.
- [ ] Make generated Swift the certificate-construction implementation production actually invokes.
- [ ] Keep the independently verified seed fixed while checking the new component; do not bootstrap a compiler version using its own unproved translation.
- [ ] Migrate callers and remove the redundant handwritten implementation after the replacement passes its gate.
- [ ] Preserve consumption by the expression and initialization parents from M2.

**Exit:** A real compiler pass shares implementation and specification through `#spec`. This must reduce duplicate implementation correspondence work.

### M6 — Close arbitrary literal/read/add initialization

**Assumptions removed:** “Extracted plans satisfy the expression premises”; “actual evaluators are typed and agree”; “native observations supply initialization history”; and “TLA retains every reached initial failure and preceding binding.”

- [ ] Connect accepted source expressions, binding/layout resolution, verified certificate construction and actual output decoding.
- [ ] Generalize beyond the fixed pilot's values, names and declaration count.
- [ ] Derive complete ordered initial observations, including overflow, preceding bindings and hidden control.
- [ ] Discharge `InitializerPlansInvokeCheckedExpressionParent` and `ActualInitializerEvaluatorsAreTypedAndAgree` from the implementation-linked child results.
- [ ] Discharge `ActualNativePrefixSuppliesTheSourceInitializerOutcomes` and construct the required histories.
- [ ] Make `CompleteInitializationMatchesActualOutputs` consume the complete chain on freshly generated, source-bound inputs.

- [x] At local commit `f09c132f`, the generic prefix rule derives each reached failure from the prior successful bindings, declaration ordinal and failing outcome. On fresh compiler output the initialization parent no longer constructs a history from the reported native before-map. It proves that the captured before-map equals the independently computed unique prior state. The physical packet covers one terminal failure at initializer four. Other lengths and multiple physical failure occurrences still need implementation linkage. Generic rule (`swifttla-proof-evidence/focused-initialization/lines-1595-1696-kkoadge9/result.json`) · Fresh physical membership (`swifttla-proof-evidence/focused-initialization/lines-2603-2642-rto_f8cm/result.json`) · Fresh consuming parent (`swifttla-proof-evidence/focused-initialization/lines-2644-2810-6owiaswe/result.json`)

**Exit:** Preservation for arbitrary supported expression trees and arbitrary initialization length. The concrete pilot is a regression instance, not the final domain.

### M7 — Close all values, expressions and initialization forms

**Assumption removed:** “Uncovered expression and initializer children agree between source and outputs.”

- [ ] Prove value identity, representation, equality and ordering across all accepted value types.
- [ ] Prove remaining arithmetic, comparisons, Boolean operations and conditional evaluation.
- [ ] Prove binding, calls, conversions, `CASE`, `LET` and recursion, including applicable divergence semantics.
- [ ] Prove collections, functions, queries, quantification, choice, folds and random operations.
- [ ] Prove parameterized and membership initialization, constraints and initial invariants.
- [ ] For each accepted syntax/type/placement route, derive the typed outcome contract at the actual compiler call site and consume it in its parent.
- [ ] Preserve evaluation order, skipped evaluation and all reached failures.
- [ ] Keep mathematical domains distinct from execution capability. Non-enumerable domains must not lose semantic states merely because native exploration cannot enumerate them.

**Consumers:** General expression and initialization preservation.

**Exit:** No unexplained leaf-agreement placeholders remain for these accepted routes.

### M8 — Close actions and algorithm control

**Assumptions removed:** “Normalization preserves branch and continuation behavior”; “actual helpers implement update rules”; “required source actions are emitted without omissions or extras”; and “generated control implements source control.”

- [ ] Prove that the shared action parent preserves the complete ordered failure history for any supported history length, including each reached failure's payload and preceding bindings. Use an existing action route with two reached failures to check that the parent distinguishes histories that agree on the first event but differ on the second.
- [ ] Prove actual normalization, update merge, materialization and action routing.
- [ ] Close assignment, unchanged, guard, existential binding, conditional, definition, conjunction and alternative constructors under arbitrary composition.
- [ ] Prove sequential control, processes, procedures, calls, returns and hidden stacks.
- [ ] Establish complete labeled transition preservation, including disabledness, failures and control-state correspondence.
- [ ] Justify any internal-step abstraction explicitly, preserving observable labels, failures and fairness.
- [ ] Consume these results in action composition and a general machine-preservation parent.

**Exit:** M6 supplies the initial states and initialization failures. For every accepted action or control route, M8 proves that the generated route reaches the shared visitor and that its labeled successors, hidden control, disabledness and ordered failures match the authored behavior. The machine parent consumes those facts and reuses M4’s wrapper result.

### M9 — Close selected checking

**Assumptions removed:** “Native traversal computes the claimed reachable behavior”; “actual selections denote source checks”; “verdicts and witnesses are sound”; and “symmetry/views preserve relevant observations.”

- [ ] Connect complete machine observations to actual native checking algorithms and TLA/CFG selection.
- [ ] For exhaustive safety checks, prove that traversal covers every execution of the shipped machine from the covered initial states under the same configuration and constraints. Prove that the selected predicate has the same meaning in the authored rules, the Swift check and the emitted TLA+ model. Include failure-only and empty initialization.
- [ ] For a reported counterexample, prove that the generated machine can realize its initial state, labeled steps and reported violation. Retain the choices needed to reproduce a nondeterministic step. Establish the guarantee for a decisive witness even when exploration stops early.
- [ ] Prove explicit guarantees for sampling, bounded runs and incompleteness without requiring engine exploration-order equality.
- [ ] Prove assumptions, temporal/refinement selection, fairness, symmetry, views and postcondition connections.
- [ ] Discharge `ExhaustiveSelectedCheckingObservationsCompose` from derived machine facts.
- [ ] Establish and consume corresponding results for the other accepted checking modes.
- [ ] Retain the existing parity pipeline as independent regression evidence; do not substitute engine agreement for checker correctness.

**Exit:** Complete runs establish advertised guarantees; incomplete runs remain explicitly incomplete. External TLC behavior is used only under its stated trusted contract and proved input/output connections.

### M10 — Close the entire accepted language

**Assumption removed:** “Every accepted program happens to belong to the proved domain.”

- [ ] Finish the accepted grammar, builder, type and placement coverage argument against the actual frontend.
- [ ] Account for synthesized forms, parameters, imports, bindings and all accepted routes; distinguish formal-core-only constructs.
- [ ] Prove every accepted route enters the verified constructor machinery without strengthening acceptance to require prior certificate success.
- [ ] Compose expression, initialization, action, control and checking results by whole-program induction. Each accepted route must supply its facts to the same-revision proof for the shipped Swift machine and the exported TLA+ and CFG.
- [ ] Establish `EveryAcceptedSpecPreservesMeaning` for actual generated Swift, TLA+ and CFG.
- [ ] Inspect the complete dependency chain for circular agreement assumptions and unexplained repository-owned trust.
- [ ] Remove superseded compiler paths and temporary adapters only after their replacements are proved and callers migrated.
- [ ] Bind the theorem and all implementation connections to one exact revision.
- [ ] Complete the separate hosted-admission gate for that revision without treating it as mathematical proof.

**Exit:** No unexplained repository-owned interpretation premise remains. All accepted programs are covered by the theorem; concrete tests and corpus models are instances only.

## Verification and execution discipline

- [ ] Before choosing proof work, ask: “If we skip this, which compiler assumption survives, and which parent needs it?” If neither a specific parent obligation nor a required integration failure depends on the work, defer it.
- [ ] Fix a blocking diagnostic at its failing step. Share the repair where the same step recurs. If each new input needs a handwritten proof of the same algorithm, revisit the interface before adding another case. Record a diagnostic pass as a repair; count milestone progress when the parent consumes a derived result.
- [ ] Keep proof editing separate from compiler rebuilding: diagnose against retained exact source-bound packets first.
- [ ] Check one failing leaf in its original context, then its containing theorem and consumer.
- [ ] Regenerate actual artifacts and run the complete parent only after focused dependencies pass. A focused pass does not establish unchecked dependencies.
- [ ] Preserve pinned tools and checking limits. No speculative full-run iteration without a demonstrated dependency repair.
- [ ] Use existing guarded local validation commands and their exclusive lock; await terminal results before edits. Observation timeouts do not authorize restart.
- [ ] Use meaningful corruption controls: changed reads, swapped operands, wrong helper binding, omitted failures, altered preceding bindings, skipped branches and changed CFG selections.
- [ ] Require correct-output baselines, exact occurrence guards where applicable and demonstrably changed inputs for those controls.
- [ ] Review each implementation phase for minimality, duplicate witnesses, obsolete paths, compatibility shims and test-only seams; apply existing Ponytail and Test Audit rules.
- [ ] Keep regression, mathematical verification and hosted admission separate.
- [ ] Continue independent source/proof work during CI or archive delays.
- [ ] Report only meaningful changes: assumption discharged, checked replacement, consuming parent, exact remaining gap; label diagnostic or enabling work honestly.

No shadow implementation may persist without a concrete migration purpose. Covered routes move to the verified replacement after its gate passes. No source hashes, theorem names, obligation totals or checklist counts may be used as a semantic-completion percentage.

## Original implementation unit (completed in M1)

The first unit tested whether the expansion branch could reach its actual invariant parent. Its original scope was:

1. Add restricted interpretation and source binding beside existing compiler support and formal rules.
2. Interpret the actual expansion branch and its context.
3. Check the leaf in isolation.
4. Make the existing invariant parent consume it.
5. Check the containing proof and existing focused regressions.
6. Record whether the implementation assumption actually disappeared.

Starting owners in the active lane:

- `Sources/SwiftTLA/StraightLineAssignmentCheck.swift`, `orderedIntCertificate`.
- `Verification/Semantics/OrderedIntExpressionRule.tla`, `ExpandingACompilerFramePreservesAllLoopInvariants`.
- Existing `Sources/SwiftTLACompilerSupport` boundaries.

The [current M3/M4 handoff](#current-m3m4-handoff) gives the next implementation unit.
