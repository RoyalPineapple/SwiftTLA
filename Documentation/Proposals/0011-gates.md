# Train 11 acceptance gates

[Proposal index](README.md) · [Checking](0011-language-and-checking-integrity.md) · [Compiler](0011a-semantic-core.md) · [Runtime](0011b-generated-runtime.md)

This page owns the completion decision for this train. A design sketch, an implementation on a branch and an accepted result are different stages. **Open** as of [PR 504 at 974a1b11](https://github.com/RoyalPineapple/SwiftTLA/tree/974a1b11e8b38cf1bf142bf735104b9ccd4b1218). No row has final integrated sign-off. The gates apply at train close. Individual PRs use their own exit criteria in the [delivery plan](0011-delivery.md#landing-order).

| Gate | Required before marking complete |
|---|---|
| Compiler | Close all 14 [retirement rows](0011a-semantic-core.md#retirement-register) on one candidate. For each, identify the owner, last retired caller, passing original and rejecting mutation. Keep independent downstream checks. Justify any replacement that adds machinery. |
| Behavior | Compare starts, labeled outcomes, first failures and prefixes, complete snapshots, replay and selected verdicts on the generated machine and independent configured TLC where applicable. Include the four compiler examples and the VIEW and collision controls. An expected violation needs the actual violation. An interrupted or bounded result cannot establish exhaustion. |
| Evidence | Require typed exact evidence for exact claims. Test forced collisions, projected identity, partial starts, excluded candidates, traversal-dependent behavior and absent requirements through public consumers. Check expectations separately. |
| Clients | Compile a clean external package and app against the candidate. Exercise ordinary imports, actor isolation in Swift 6 language mode, authored diagnostic locations, supported initializers, replay and field aliases. No new required client imports or accidental public helpers. |
| Cost | Apply the [comparison decision](0011-language-and-checking-integrity.md#choosing-the-default) and [runtime measurement policy](0011b-generated-runtime.md#how-to-decide). Preserve existing project limits. Demonstrate regeneration stability and account separately for emitted, compiler, runtime and test changes. |
| Build checks | Show opt-in and disabled behavior, fresh and cached agreement, invalidation of relevant inputs, rejection of interrupted writes and a warm-cache reintroduced defect. A missing requested check or checker crash fails the build. |
| Integration | Link the tested SHA, inputs, tool versions, command or job, results, mutations and remaining limits for each gate. Recheck affected consumers together, keep existing CI requirements and record the landing revision. |

If a proposed optimization fails, retain the working implementation and record the decision and measurements. That can settle the experiment. It cannot waive a correctness requirement. The process continuation experiment in 11.8 is a separately measured follow-up. Release admission is a separate decision.
