# The compiler preservation argument

> **Status.** These modules are a conditional roadmap, not a proof of the
> compiler. `CompleteCompilerArgument` ([WholeLanguagePreservation.tla:699](WholeLanguagePreservation.tla))
> assumes `WholeLanguageLocalBindings` (`:650`); its first four conjuncts
> (`:614-617`: `FrontendRoutesCoverAccepted`, `AcceptanceRoutesFeedTheMilestones`,
> `CompilationIsTotal`, `EveryReturnBindsItsProducts`) are four of the five
> conjuncts of the conclusion `EveryAcceptedSpecPreservesMeaning` (`:542-547`).
> `ActualIR`, `ActualSwift`, `ActualTLAAndCFG` and `CompilerOutcome` are
> declared `CONSTANTS` (`:6-7`) that no module defines or instantiates. A whole-compiler proof
> remains the owner's long-term goal and is open.
>
> CI: the diagnostic job `semantic-proof-staged` (group `LanguageArgument`)
> stages each module here with its import closure and runs the pinned TLAPS on
> it. 17 of the 19 modules can be staged from committed files;
> `RenderedFoldTemplateEvidence` and `SeedAssignmentFrameHistory` need generated
> byte-page modules and are reported "not attempted". The job fails if an
> attempted module fails. Before that job existed no workflow checked this
> directory. The local receipts cited below are not in the repository, so CI
> cannot re-check them.

Start with [the English argument for M3 and M4](m3-m4-english-proofs.md). Its [two TLA+ parents](SeedCompilerPreservation.tla) compare each actual output with the same independently defined source semantics. The [whole-language parent](WholeLanguagePreservation.tla) consumes the seed results at the earlier compiler revision and joins the later milestones on the current revision. These are proof drafts. A theorem with open production premises specifies exactly what its callers can use **if those premises are established**.

[EachAcceptedInputConsumesItsOwnInitializationDomain](ArbitraryProgramPreservation.tla) specializes the composition to a free authored input. The keys come from that input’s declarations. The input can have any supported form or declaration count. The capstone chooses the domain once, before invoking its children. The per-input theorem directly consumes that capstone.

[The standalone builder consumer](SwiftBuilderPreservation.tla) applies the per-input theorem to one dynamic invocation. On a normal receiver return, its packet is the value of that invocation’s compiler outcome. If the builder diverges, its enclosing compile has no entry. The strict-call helper and consumer passed their selected bodies on matching inputs (`lines-33-86-irj728w_` and `lines-8-45-y3eyemq9`). The compiler-outcome interpretation and production contracts remain open. [Swift evaluation boundary](swift-builder-boundary.md)

The [production contract index](production-contracts.md) follows all 42 original contracts to their production owners, returned values and consuming parents. The baseline has 185 open clause groups.

## Follow one read through both compilers

Fix the authored program, configuration, component index, assignment index, RHS occurrence and valid entry before looking at the output. The frontend must return the declarations in those scopes. Count evaluations from the authored assignments. The scheduler substitutes in the pre-write scope, allocates a distinct binder and wraps the recursively returned suffix. A final assignment to the same field may replace a pending commit; it cannot delete an earlier evaluation. Follow the indexed LET's value through the actual lowerer, frame completion, type refinement, resolver and comparison. The resulting operand must carry the declaration of the latest strictly earlier write, or the entry field, along with the value obtained via its actual conversion. The program that writes 7 twice tests identity as well as value.

Each emitter then has a smaller job. Resolve the actual TLA reference in the emitted module under its CFG, or the actual Swift reference in its declaration scope. When addition is reached, check the operands at that call. When the left child fails, the right child is unreachable. On overflow compare the first failing occurrence, operation, ordered operands and preceding writes, including an unread write. The branch yields no successor. On success the last write per field supplies the final state and untouched fields keep their entry values. Lift this block postcondition through the action and control cases. When two arms yield the same complete snapshot without failure, public send commits it once. Branch reporting retains both arm occurrences.

| Part of the argument | Where to read its reasoning | TLA+ consumer and what it needs |
| --- | --- | --- |
| M0, observations and acceptance | [Endpoints](universal-proof-endpoints.md) | [Whole language](WholeLanguagePreservation.tla) needs an independently interpreted frontend decision, every accepted declaration and placement, and preservation of complete observations. |
| M1–M2, existing certificate implementation | [Recorded scope and foundations](swift-only-bootstrap-universal-proof-plan.md#milestone-checklist) | [Ordered integer expression rule](../OrderedIntExpressionRule.tla) is reused by M5. The reviewed Swift interpretation and distinct source/return bindings keep their stated scope. |
| S1–S2, frontend and expressions | [Seed declarations and expressions](m3-m4-english-proofs.md#shared-compiler) | [Shared compiler](SeedSharedCompiler.tla) needs total lowering, declaration allocation, reached children and scopes. The [seed primitive rules](SeedPrimitiveBindings.tla) specify the reached operations and their physical adapters. |
| S3–S5, scheduler, resolver and assignment histories | [Authored block argument](m3-m4-english-proofs.md#shared-compiler) | [Shared compiler](SeedSharedCompiler.tla) carries the pre-write declaration and value. [Existing parent handoff](SeedAssignmentFrameHistory.tla) calls the production-bound frame and compared-history theorems on their supported route. Byte inputs and normal verifier returns are explicit obligations. |
| S6, initial states and control | [Seed IR machine](m3-m4-english-proofs.md#shared-compiler) | [Shared compiler](SeedSharedCompiler.tla) compares finite labeled behavior, with additional obligations for compatible infinite runs, hidden control and fairness. |
| T1–T3 and W1–W3 | [Configured TLA+ and generated Swift](m3-m4-english-proofs.md) | [Backend returns](SeedBackendOutputs.tla) consume the common read result. [Seed parents](SeedCompilerPreservation.tla) keep CFG selection and Swift public dispatch as distinct guarantees. |
| M5, bootstrap | [Production certificate pass](production-certificate-pass.md) | [Driver theorem](ProductionCertificatePass.tla) needs the actual input adapter, tick correspondence, first halt and four returned arrays. StraightLineAssignmentCheck still calls orderedIntCertificate. The replacement production caller must consume the driver return. The pass cannot justify its own seed translator. |
| M6, arithmetic initialization | [Initialization](arithmetic-initialization-preservation.md) | [Initialization parent](ArithmeticInitializationPreservation.tla) needs dependency order, typed slot, reached evaluator and terminal collector on the same packet. When the aggregate failure set is absent, identify the emitted declarations that expose the complete event history. When present, decoding the set into an ordered history requires injectivity on reachable histories. A zero-or-one event bound suffices when the event encoding retains the complete payload. |
| M7, expressions beyond the seed | [Expression families and placements](expression-outcome-preservation.md) | [Expression parent](ExpressionOutcomePreservation.tla) uses only reached operands. [Constructor execution](ExpressionConstructorExecution.tla) relates finite and infinite evaluations for remaining queries. Actual typed constructors, primitive operations and evaluation order still need bindings. For Fold, right-to-left accumulation of Int.max, 1 and −1 from zero succeeds. Applying the Int.max and 1 updates first overflows. The typed sequence renderer now emits a descending suffix recurrence. The physical proof still has to relate evaluation of every reached combiner, including overflow, to the actual returned expression. |
| M8, actions and control | [Action composition](action-control-preservation.md) | [Machine parent](ActionControlPreservation.tla) consumes complete initialization and expression outcomes. Its public-send consumer selects among distinct complete snapshots. Its branch report retains each authored arm occurrence. Infinite executions need a compatible lift from each actual representative. |
| M9, selected checking | [Selected checks](selected-checking-preservation.md) | [Checking parent](SelectedCheckingPreservation.tla) distinguishes exhaustive conclusions, witnesses, partial runs and run-wide errors. Its exhaustive branch consumes queue batches. Each completed visitor must supply its entire labeled edge row and the exact fresh targets appended at that expansion. Binding those batches to the real run is open. A cycle in a phase-only view can revisit an identity whose concrete representative has no continuation. A concrete-witness verdict requires a lift of the whole path. |
| M10, all accepted programs | [Same-input milestone handoffs](whole-language-handoffs.md) | [CompleteCompilerArgument](WholeLanguagePreservation.tla) requires successful output for every accepted input and the specified meaning of every actual return. |

## Checks against the production implementation

The [paired wrong-writer control](../../../Tests/SwiftTLATests/GeneratedAtomicUpdateProofTests.swift#L418) compiles a three-write action, retains the original resolved definitions, and changes the third physical operand in both outputs to use the first binder. Both matchers accept the original and reject their own changed output. The fresh run also checked a converted integer read. The generic parent still needs to derive the supplying declaration at every actual emitted occurrence. Its plain-Int proof exporter currently rejects a resolved conversion at the operation switch in [OrderedRHSTLAProof](../../../Sources/UpstreamParity/Conformance/OrderedRHSTLAProof.swift#L17).

For sequence folds, the [typed renderer](../../../Sources/SwiftTLA/CompiledTLARenderer.swift) emits a recurrence over sequence positions. The [regression](../../../Tests/SwiftTLATests/TypedCollectionOperatorTests.swift#L640) distinguishes right from left and keeps duplicates. The [template proof](RenderedFoldTemplateEvidence.tla) identifies the renderer bytes, while [the expression rule](ExpressionOutcomePreservation.tla) derives descending evaluation for a total combiner. An arbitrary failing combiner still needs its emitted call bound to the corresponding source evaluation.

## Checked handoffs

The following local receipts identify the proof bodies checked during integration. Each directory is under `swifttla-proof-evidence/focused-initialization` in the common Git directory of the checkout that ran the checks. These receipts are not tracked by Git: a clone does not contain them, and a reviewer cannot inspect them. Checking a handoff again means re-running its proof on a stated revision. Its `result.json` identifies the candidate, retained imports and source packet. The proof packet used for these selections records compiler revision `611e0866`. The fresh Swift regression runs exercise the working compiler separately.

| Derivation | Consuming check | Production obligation still open |
| --- | --- | --- |
| The latest earlier writer or entry declaration and its scoped origin are common to both backends. | [Configured TLA and generated Swift parents](SeedCompilerPreservation.tla) · `lines-14-45-pxepi5__`, `lines-46-77-ilkxr3qw` | Establish the scheduled return and physical declaration at each emitted occurrence on an arbitrary block, including conversions. |
| The returned failure record supplies its site, operands and named preceding bindings in schedule order under the collector equations. | [Arithmetic initialization parent](ArithmeticInitializationPreservation.tla) · `lines-643-652-ahjt44z3` | Bind the physical slots and every terminal collector, including hidden control and branches with no aggregate failure operator. |
| A total sequence combiner uses the rendered descending suffix. Matching reached calls preserve the accumulator or the first failure. | [Fold induction and its case in the expression parent](ExpressionOutcomePreservation.tla) · `lines-784-819-raacg25m`, `lines-926-1051-dc8sxcs_` | A strict or failing physical combiner still needs its own emitted call and trace correspondence. |
| Completed queue batches yield the exhausted traversal used by the selected-checking parent. | [Exhaustive checking handoff](WholeLanguagePreservation.tla) · `lines-375-433-jc7rq2ne` | Derive complete visitor edge rows and exact appended targets from every actual expansion. |
| The composition can use the initialization domain of one arbitrary accepted input. | [Whole-language parent](WholeLanguagePreservation.tla) and [its per-input consumer](ArbitraryProgramPreservation.tla) · `lines-674-691-6o27vt89`, `lines-4-29-lacdg_t2` | `CompilationIsTotal`, `EveryReturnBindsItsProducts` and the remaining local operation contracts still appear as hypotheses. |

## Checking the argument

1. Freeze the modules **together**, their imports, compiler revision, byte inputs and tool pins. Compile the two seed parents and the whole-language parent with their named instances. A parse, name or arity error is a draft defect. The production-bound frame adapter also needs the scheduler's matching compiler-source pages and the lane-local DirectAssignmentFrame and NormalVerifiedAssignmentHistory modules. Include those modules when freezing the batch.
2. Check independent module bodies using the guarded proof queue, then their consumers over the same frozen inputs. Compiling a named instance checks its interfaces. Each imported theorem needs its own proof receipt. Report an unproved obligation with its assumptions, conclusion and first production operation implicated.
3. Keep the original input as a positive control. Hold it fixed while changing both backends to use the same earlier equal-valued binder. Also drop an overwritten overflowing evaluation, suppress an unread preceding write, duplicate a callback, and omit an edge to an already discovered state. Each change should fail at the owner that can still observe the difference. An incomplete run cannot earn an exhaustive checking result.
4. For physical closure, discharge the named production bindings from the actual compiler operations under the documented foundations. Regenerate the artifacts and check both parents and dependencies on those bytes. A passing conditional theorem, a finite test case and a hosted CI result each answer a different question.

The historical milestone plan records local receipt IDs beneath the common Git directory. Look them up with `git rev-parse --git-common-dir` in the checkout that retained them. Evidence from a different revision needs a new input binding before reuse. The canonical argument lives in this directory; the main checkout’s `.context` files are the original drafts.

## Reproduce the composition check

From the repository root, set `PACKET` to a retained, validated arithmetic proof packet of the kind produced by `scripts/local-validation.sh proof-prepare`. For the third-dependent-write packet, these are the extra modules the whole-language parent imports. The wrapper checks the packet hashes, rejects shadowed imports, retains the selected bytes and records the obligations it attempted.

```sh
sem=Verification/Semantics
arg="$sem/LanguageArgument"
stage=$(mktemp -d)
parent=WholeLanguagePreservation
cp "$arg/$parent.tla" "$stage/"
mkdir "$stage/$parent.imports"
for mod in ActionControlPreservation ArithmeticInitializationPreservation ExpressionConstructorExecution \
  ExpressionOutcomePreservation ProductionCertificatePass PublicSendSelection SeedBackendOutputs SeedCompilerPreservation \
  SeedFrontendRegistration SeedPrimitiveBindings SeedSharedCompiler SeedTranslationComposition SelectedCheckingPreservation
do
  cp "$arg/$mod.tla" "$stage/$parent.imports/"
done
cp "$sem/BooleanTreeOutcomeComposition.tla" "$sem/LazyExpressionFailureRule.tla" "$stage/$parent.imports/"
first=$(awk '/^THEOREM CompleteCompilerArgument ==/{print NR}' "$stage/$parent.tla")
last=$(awk '/^====/{print NR-1}' "$stage/$parent.tla")
scripts/local-validation.sh proof-step "$PACKET" "$first" "$last" "$stage/$parent.tla"
```

A passing selection establishes the final implication using the imported theorem statements. Checking a child requires selecting its own proof body. A source-byte check additionally uses that child's actual compiler file and byte namespace. A fresh generated-output claim requires the matching compiler invocation and retained output.
