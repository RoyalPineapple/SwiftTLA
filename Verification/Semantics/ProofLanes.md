# Proof development lanes

Hosted admission checks one frozen integrated revision. Development continues in separate worktrees while those checks run.
Family diagnostics give early feedback. They do not replace integrated admission or prove universal `#spec` fidelity.

Ordinary CI proof coverage: `semantic-proof-workers` checks top-level modules in place, in seven parts
(`OrderedIntExpressionRule`, `OrderedIntInitializationComposition`, `NativeIntAssignmentListRule`, `composition`,
`remaining-a-m`, `remaining-n`, `remaining-o-z`). `semantic-proof-staged` checks every other theorem module with its
import closure staged (`scripts/check-staged-proof-modules.py`) and reports proved, failed or not attempted per module.
Both are diagnostic. See the status block in [README.md](README.md).

## Current local candidate

The current integration follow-up uses failed `bac1d6cd`, whose parent `2f0098a` was admitted.
Both hosted runs at `bac1d6cd` failed and their retained evidence is fully reconciled.
Unavailable provider comparisons remain explicit failures; they receive no historical pass credit.
The follow-up preserves production source and repairs only measured expectations, proof steps and receipt paths.
Current local checks passed 599 tests across all 55 selected suites.
The focused assignment proof passed 108 obligations without changing theorem premises.
All 158 snapshots, both runners and qualified tool/input hashes matched that check.
The seven affected legacy modules proved 2,450 obligations.
The full 26-row batch proved 3,530 obligations with exact source and runner receipts.
The expected hosted total is 101 modules and 8,020 obligations, including 68 unchanged legacy modules.
That expected inventory is not a fresh local run of every legacy module.
This follow-up requires new ordinary CI and full unfiltered admission after one reviewed publication.

The existing domain rule now includes an independent mathematical `Int` constructor and its membership predicate.
The initialization connection retains the complete logical relation after declared-type filtering.
Existing source, resolved, Swift-output, readiness, and public capability owners cover the measured implementation repairs.
Native enumeration of `Int.all` remains unavailable and throws a capability error.
The logical relation does not establish concrete enumeration or complete failure storage.

The finite integer-domain equality rule now avoids interval enumeration and preserves genuine operand failures.
Its source, actual Swift, and actual TLA+ owners reject the nine measured corruptions.
The native output check covers dictionary state reads with supported bounds.
Resolution, arbitrary function children, Boolean-query initialization and checking-specific links remain open.
Other capability errors, source/type extraction, concrete traversal, and checker/kernel soundness also remain open.
The earlier checkpoint sections retain their original evidence.
The original family revisions and the user-owned composition checklist remain unchanged.

## Ownership

| Lane | Branch and worktree | Owned changes |
| --- | --- | --- |
| Integration | published branch `codex/ordered-assignment-link`, worktree `proof-integration-lane/SwiftTLA` | CI routing, shared prerequisites, integrated revision, admission evidence |
| Critical connections | `codex/ordered-capture-rule`, worktree `ordered-initial-failure-record/SwiftTLA` | Ordered capture and binding connections, new mixed scoped-Int composition, `LexicalBindingTests.swift` |
| Independent Boolean family | `codex/proof-boolean-family`, worktree `proof-boolean-family/SwiftTLA` | Boolean expression rules and composition, `StraightLineRenderedActionCheck.swift`, `ShortCircuitFailureProofTests.swift` |
| Independent sequence family | `codex/proof-sequence-family`, worktree `proof-sequence-family/SwiftTLA` | Sequence rules, composition, checker extension, and existing lowerer/output test owners |

Worktree names refer to directories under `/Users/alex/.codex/worktrees/`.
The integration lane owns shared manifests and workflow files. Family branches own separate focused batch manifests and scope records.
The uncommitted user edit in `LanguageCompositionChecklist.md` remains separate from agent changes.

The critical lane owns `ScopedActionBindingComposition.tla`, `scoped-action-binding.batch`, and `ScopedActionBindingScope.md` for this batch.
The Boolean lane owns `BooleanExpressionConstructorRules.tla`, `BooleanExpressionComposition.tla`, `boolean-expression.batch`, and `BooleanExpressionFamily.md`.

The mixed-binding regression exposed a shared prerequisite: definition-root actions bypassed the existing failure-payload check.
The integration lane admitted that repair and the pinned-download prerequisite at `ecf3a762533134872baf1feea2e2622f84d537e2` before adopting either family.
The repair keeps the shared outcome schema unchanged. Family diagnostics can continue while the prerequisite checks run.
The regression remains in `LexicalBindingTests.swift`. Preserve one copy when the critical family is integrated.

## Stable base and interfaces

The admitted base for both families is `d0419d84501e7043b1f67a184740d81ceb2ee3c6`.
The Boolean branch starts directly at that base. The critical branch retains dependent preparation from that same base.
The unpublished critical stack is not an admitted base for the independent family.
The integration lane must preserve the separate native-helper binding repair before the next admission candidate.
The Boolean source/output family from `20b20c31` is integrated and admitted at `c12091f70c025aa6050155439bd167e914a8711a`.
That revision also preserves the definition-stack and renderer repairs, native-helper repair, and pinned-download prerequisite.
The sequence integration uses this admitted revision as its dependency.
It transports only the sequence scope from `c7742346` to `d559041f`, then extends the existing source checker after an executed mutation baseline.
The extension preserves all Boolean cases and their identity checks.
The original Boolean and sequence family revisions remain frozen.
The sequence integration is admitted at `c582b81468a14f9678a43424385b59d09ccf420d` within the hosted regression/proof boundary.
The ordered-Int assignment extension uses that revision as its dependency.
It transports only the earlier assignment/expression rules, preserves current production checkers, and reuses the canonical output owners.
Its additive prefix-induction lemma is checked in the shared history module before constructor and composition users.
Its scope and remaining premises are recorded in `OrderedIntAssignmentFamily.md`.
It is admitted at `2d59884f3f31ca8e3c73dc5e2efdd0da06deb3a0` within the hosted regression/proof boundary.
The checking-selection follow-on uses that admitted dependency in the same integration lane.
Its source rules, conditional observation composition and actual-output boundaries are recorded in `CheckingSelectionFamily.md`.
It reuses the existing validation and CFG checkers and canonical test owners.
It is admitted at `0b7b61800c5eab69a2ae80525ed16909201ce2ae` within the hosted regression/proof boundary.
The initialization follow-on uses that dependency in the same integration lane.
Its fixed/domain/failure rules, complete prefix composition and remaining owned boundaries are recorded in `InitializationFamily.md`.
It reuses the existing source, output and initial-failure owners and adds no diagnostic selector.
It is admitted at `1fb1dde983c8b2eea7d06d026134390de761b5ba` within the hosted regression/proof boundary.
The arithmetic-elaboration repair uses that dependency and preserves its theorem inputs.
It distinguishes raw Swift values from formal arithmetic, retains guarded Int bounds, and repairs typed local decoding.
The existing native emitter and output checker also avoid redundant literal closures and a measured template-parser stack failure.
It is admitted at `3a0dda1b23af314c5255533ca177138d23f307bb` within the hosted regression/proof boundary.
Full source binding, child rules, concrete execution and checker/kernel soundness remain open.
The partial-prefix follow-on uses that admitted dependency in the same integration lane.
It connects literal/read/checked-add expression histories to reachable initializer prefixes and their complete state and failure sets.
`OrderedIntInitializationComposition.tla` follows both expression and initialization rules in the ordinary proof batch.
The source and output owners remain unchanged. Concrete dependency extraction and traversal still require proof.
It is admitted at `ba4c9bbf318ae13b0a5cf4a9b52947ca15710bca` within the hosted regression/proof boundary.

The read-dependency follow-on uses the same integration lane and requires hosted evidence for its exact revision.
It proves postorder read conservation, constructs a finite dependency walk and a complete stable scheduler, and connects them to partial initializer prefixes.
It preserves plan construction, layout/target identity, other-child and checking premises.
The scheduler uses a decreasing dependency rank.
A successful source schedule supplies such a rank. Actual compiler-step extraction, resolved effect rules and cycle-diagnostic correspondence remain open.

The existing canonical dependency-order owner reproduced four accepted resolved-order corruptions, including an observable first-failure change.
A scoped existing-validator scalar candidate passed that owner and its four rejecting controls.
A same-owner mutation-only follow-on then accepted exactly three ready range/set-literal/conditional-domain order corruptions, with all positive states intact.
The existing read certificate now includes those typed domain constructors.
Its focused owner passed all seven controls and the state and failure positives.
The related run passed 205 tests across all 22 selected suites.

The ordinary proof-input receipt includes the validator and canonical owner.
The earlier pinned batch passed 25 ordered rows and 3,019 obligations.
The expression, initialization and connection owners proved 934, 595 and 162 obligations respectively.
Four range rules separate logical membership from enumeration width without restricting logical source members.
The formal expression construction still covers literal/read/addition.
Independent domain read/evaluation correspondence remains open.

The partial certificate does not certify unsupported constructors or the separate unresolved runtime/rendering path.
It adds no new family-dispatch name. A new integrated candidate requires ordinary CI and full unfiltered admission; historical family diagnostics cannot substitute for them.

The shared outcome schema remains frozen during each family batch.
These SHA-256 values identify the definitions at admitted c582, before the additive history lemma admitted at 2d59:

| File | SHA-256 |
| --- | --- |
| `ActionOutcomeInterface.tla` | `5f4ea93a8b3ca833e99f46b4ef5474eaf6845c99bc98c8b172694d7f1de0b994` |
| `IndexedHistoryRules.tla` | `6cba2afa391c95de54f0c790bb255e1072353e047c714ba39dc4781717e070a6` |
| `FrameActionRule.tla` | `5e046fd047994c438a9bf75d144db4d9b1fc2fb153afd8ba55847aae2142857e` |

The prepared critical stack adds general functional-history lemmas without changing the outcome schema.
The Boolean family must not depend on those unpublished additions.
The sequence branch also starts from the admitted base, not from either unpublished family.
The integration lane owns shared checker hooks and diagnostic routing for the sequence branch.
The sequence source-link repair depends on the Boolean source checker admitted at c120; it is not an independent shared-checker change.
If incompatible shared changes are necessary, treat them as dependencies. Integrate and admit the shared prerequisite first.

## Family deliverable

A ready family includes all of these links:

- Independent source and generated semantic rules, with a composition theorem.
- Connections to the real lowerer and both actual emitted outputs.
- Positive artifact checks and rejecting mutations at each claimed boundary.
- A scope record that lists remaining child, extraction, checker, kernel, and execution premises.

Keep each missing link open. Do not count a conditional composition theorem as a complete accepted-program theorem.
Keep selected-failure preservation distinct from complete branch-failure semantics.

## Focused family feedback

The existing `ci.yml` has a manual `proof_family` input:

| Family | Proof batch | Implementation and mutation owner |
| --- | --- | --- |
| `scoped-action-binding` | `scoped-action-binding.batch` | `LexicalBindingTests` |
| `boolean-expression` | `boolean-expression.batch` | `ShortCircuitFailureProofTests`, `BooleanBranchLoweringContractTests` |
| `sequence-expression` | `sequence-expression.batch` | `SequenceExpressionLoweringContractTests`, `GeneratedAtomicUpdateProofTests`, `CollectionCheckingTests` |

The routing script accepts only these family names.
Each family dispatch runs pinned proofs and implementation checks as separate jobs.
Each dispatch retains the exact source SHA, input hashes, tool identity, logs, and run context.
Separate concurrency groups prevent family dispatches from cancelling admission checks.
The default `none` selection preserves the existing ordinary CI path.

1. Apply the same reviewed CI-routing commit to each family branch.
2. Prepare every proof, output-check, and mutation input, then complete the scoped review.
3. Commit and freeze the family revision before its hosted diagnostic dispatch.
4. Dispatch `ci.yml` with the family branch and its allowlisted `proof_family` value.
5. Record the exact run ID and source SHA before further branch edits.

The family batch file must exist on the dispatched branch.
Draft family diagnostics can run before the local validation slot becomes available.
Record each local check as passed, failed, or pending. A draft dispatch does not make the family ready for integration.
The integration lane controls diagnostic dispatches and retains their results.
Local heavy checks remain serialized through `scripts/local-validation.sh`.
Authorized direct TLAPS commands also use one coordinator-assigned local validation slot.

## One integration lane

1. Wait until both exact admission runs for the current integrated SHA finish.
2. Reconcile every required job, artifact, source pin, tool pin, input pin, and provenance record.
3. If a check fails, repair that failure before adopting another family.
4. If admission passes, integrate one ready family and preserve all existing repairs.
5. Resolve shared changes and run focused proofs, implementation checks, mutations, and related regressions.
6. Push one integrated SHA to the existing draft PR with an exact lease against its observed head.
7. Freeze that SHA for ordinary CI and full unfiltered validation.
8. Continue development in the other family worktree.

Do not overwrite intervening repairs with stale family tips.
Do not merge the draft PR into `main`, add reviewers, or change branch protection.
Report established translation boundaries and remaining premises, not proof counts or fixture counts.
