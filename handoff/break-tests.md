# Break-test reviews: state and how to continue (25 Dec)

Rule: anything that changes what a check claims, or what the app may do compared with the check, needs a non-author to try to break it before merge. Reports: `soundness/review-<name>/` in the project files (REPORT.md, RECHECK-<sha>.md, cases/).

## Method
1. Read the diff and state the exact claim.
2. Write small hostile `@TLAModel`s. Compare, per model: Swift check (`checkReport` / `#check`) vs TLC on the gate's export (`java -cp tla2tools.jar tlc2.TLC`) vs a hand count. States, edges, findings.
3. For runtime changes: enumerate the check graph, then drive the app (`send`, `step`, `MachineActor`, `SharedMachine`) with many seeds; every app state and step must be in the graph, and a refused send must leave the state unchanged.
4. Fast build path: `soundness/review-own-process/recheck-cases/cc.sh` (swiftc a model against a built tree's per-file objects). Holders need a gate record: `soundness/review-704/cases/cc704.sh`. A cold `swift build` is ~2 h on 4 cores; build once and reuse the tree. Don't let a reviewer sleep-wait on builds.

## Verdicts (latest head reviewed)
| Change | Head | Verdict |
|---|---|---|
| PR 704 first merge | 9029c16 (+ services, linked copies at 699ad4b) | PASS with notes |
| PR 689 asserts | 1690e2a | BLOCK: `extension Model { func assert }` hides an assert |
| PR 707 identity fixes | fa81fb7b | PASS |
| PR 677 in-place requests | e3836c87 | PASS |
| PR 695 judged builds | cf29f80 | PASS with notes (forging `_judged_` open by design) |
| PR 654 pending waits | a8f3074a | PASS with notes |
| PR 679 shadowing | 311ade4e | BLOCK: backticked `@_implements`/`@_exported`, `extension Result { func get }` |
| Struct as state | d0582096 | PASS with notes |
| Service fix | 197b9838 | PASS with notes |
| App entry points | d870a6e4 | BLOCK: refused send after silent turns recurses (WalkHall) |
| Owners' own turns | 546bd60f | BLOCK: StateMachine.check / static ReachabilityGraph.check / MachineSimulator.run skip the refusal |
| In-place #oneOf | 9f055c1e | BLOCK (app traps on picks; later heads not reviewed) |
| Linked copies | 66cd1e467 | PASS with notes, on hold for the room ruling |
| PR 704 final | 9a7c94af (d0887cd0 + room reserved before a step) | PASS with notes; gaps below go to a follow-up PR |
| PR 713 send counts | 5e1b5e1b | PASS with notes |
| PR 716 NoStuckMailbox | e47adf04 | BLOCK: export reserves a member delivery's static most, Swift/app use actual sends; Q_Quiet false alarm in TLC (soundness/review-716) |
| PR 710 moveAhead | 064e61148 (read only) | sends/requests in later can be reordered by an early handler (soundness/review-710) |
| Ready-turn rule page + driver-reply b983bcb5d | page; b983bcb5d | page not sound as written (3 fixes); code PASS with notes at e09d20d0b (soundness/review-ready-turn); @Fair with these requests unreviewed |
| Assert gate fix | 4731d184 | PASS with notes (imported modules not covered) |
| Strict shape comparison | PR 699 | built here; needs an outside reviewer |

Open notes on 704's line: `hasRoom` always true for copies (app halts where check waits); circular room wait missed over ordinary links; composer traps (index out of range, LinkedComposition.swift:309) on 9 listed-unsupported copies shapes; checkReport crashes on a process model with a false assert in an action.

## Gaps for the follow-up PR after 704 (smallest case each; all older than 704)
Under soundness/review-704/cases/. Each holds the model, a Probe.swift, a gate record and TLC output in tlc/.
- NoUnacceptedMessage: `#check` held, TLC violated: recheck-bd765b72/c/G_PingT.swift; G_Once is declared in the same file (TLC export in tlc/G_Once.tla).
- No NoStuckMailbox claim in Swift, circular room wait on a plain @Linked link: recheck-bd765b72/u/C_Circ.swift (held; TLC violated; app hangs 29/30).
- `_mostSends` undercount, `self.$m.send(...)`: recheck-bd765b72/u/U_Self.swift (Swift 10 states, TLC 9).
- `_mostSends` undercount, action sharing a helper's name: recheck-bd765b72/u/U_Shadow.swift (10 vs 9; SwiftBackend+System.swift:230 first match wins).
- Known gaps, one state more than TLC: recheck-bd765b72/u/K_Own.swift (send through an owned-member call), K_Port0.swift.

## Still to review
- **claude/service-reply-from-argument e176a5d2**: reply drawn from handed values; reply outside the values, empty collection, fair step whose only refusals depend on the reply; `#when` after a write accepted when proved by an earlier test (record fields, member calls, locals, a write in between).
- **claude/project-thread-zkwr8r-driver-picks 949842cae**: driven members (`try model.run(turn)`). Attack: run in one branch only, never-enabled action, helper; turn not ready; two members, one run; offering only some ready turns so a fair turn starves; run and take in one step with a refusal after a write. Claim: DrivenBell 12 states / 15 steps equal to TLC.
- **@In beyond checked sizes** (`_applyBeyondCheckedSizes`, claude/project-thread-if4ssk-refinement, when pushed): flag unreachable from app code, never leaks into nested steps or child tasks, off = still refused before writes, on = only the @In refusal changes, reports never say "proven" beyond @In sizes.
- Actor-picks entry points: next head from the entry-points owner.
