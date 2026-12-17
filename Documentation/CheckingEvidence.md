# What a check establishes

The [bounded counter](GeneratedMachines.md) increments once. Its `@Process`
awaits `advance()`, which checks the guard and writes the next value. The
compiler resolves that turn once. The macro generates the Swift machine and
its action visitor from the resolved program. The formal exporter renders
the program and a configuration for a separate TLC run.

## What ran

Calling `send(.advance)` asks the generated machine for a successor. For
this counter the first send commits both the increment and the change of
control position. A second send is disabled. Comparing just the public
integer would miss a bug that left the machine at the wrong position.

The native checker visits possible transitions through the same generated
machine. It can explore several alternatives where a public send would
have to choose between distinct outcomes. A path through a projected graph
can also join different complete snapshots. Replay the actions against the
complete starting snapshot and configuration before using a path as an
application reproduction. When `witness.replay(from:)` uses public send and
matches every recorded snapshot, its result provides `publicSendEvidence`.
A caller-supplied replay callback can reproduce the same snapshots and
still returns no public-send evidence.

For a temporal result, `graph.replayFairCycle(for:from:)` runs the recorded
prefix and one closed traversal through public send. It checks every complete
snapshot, including the closing edge, under the configuration of the original
check. An implicit stutter keeps the snapshot and performs no send. A checked
cycle can be available even when a public action has distinct successors and
send refuses to pick one. The report's checked cycle describes the checking
result. Public replay evidence requires a separate successful replay.

A separate TLC comparison checks the exported model under its configured
starts, action relation, properties, constraints and fairness. Matching one
configuration says nothing about an untested population or the external
effects delivered by an application.

## Fairness and scheduling

Weak fairness requires progress in a scope that remains continuously enabled.
Strong fairness also requires progress when the scope becomes enabled
repeatedly. For a retry that toggles eligibility, weak fairness can allow the
retry to run forever while a completion action is enabled on alternate turns.
Strong fairness of completion excludes that cycle. In the finite retry model,
the pending action changes `eligible` at the same process location. Completion
changes `completed` and a subsequent retry advances the location to `Done`.
The model applies weak fairness to `retry` and selects weak or strong fairness
for the enabled completion action. These scopes use complete snapshots to
identify nonstuttering steps.

With two retrying workers, weak fairness of `Next` permits one worker to take
every step. The per-process scopes require both continuously enabled workers
to take steps. A pending attempt toggles a worker's membership in `pulsing`
without moving its process location, so both can take turns forever without
adding either worker to `finished`. Completion requires a separate assumption
about which outcomes occur. The scheduler used by an application must provide
any scheduling and outcome assumptions on which the application relies.

## Three questions for a report

1. **What happened?** Inspect the observed result for each requested property.
   A concrete violation remains a violation if the search stopped there.
2. **Was that expected?** A regression case can expect a violation. Its
   expectation can be met even though the property failed.
3. **Was the search sufficient?** Inspect the starting population, state
   identity, comparison method, excluded candidates and stopping reason.
   An exhausted VIEW covers its retained representatives. An exhausted
   search from the current snapshot need not cover every legal start.

For example, consider a counter starting at either 0 or 1, incrementing
until 2. A parity VIEW can merge 2 with 0. Asking for exact comparisons
of those **view values** still merges the two. To establish a requirement
over complete snapshots, run the generated scenario without a VIEW,
request `stateComparison: .exact` in `checkReport`, then use
`report.coverage.exactExplorationEvidence(requiring:)`. Supply the properties
the caller requires, including any that the scenario might omit. A
`.complete` result carries definite observations from exact exploration.
Read its coverage to learn whether those observations met the expectations.
An `.insufficient` result explains the missing evidence. The report still
contains any observed violations.

A pair of machines bounds each message queue. A step that finds the queue full
waits, so the search can end without visiting states that need more waiting
messages. The report counts those rejections, and any rejection rules out exact
completion. A larger `queueCapacity` removes that limit when the count reaches
zero.

## State comparison

On a 64-bit host, generated full-snapshot searches use 64-bit fingerprints
by default. A fingerprint hit can merge distinct states and hide a
successor. The CLI's birthday estimate uses the number of retained
identities and assumes uniform, independent hashes. It cannot bound the
number of states missed. Exact comparison checks equality on hash hits.
Caller-supplied identities also use equality, so even a constant hash
can distinguish unequal values.

For an exhaustive port scenario, compare the same inputs with both policies.
The detailed report also shows starts, omitted checks, expectations and the
stopping reason.

```sh
tlc-validate native check --case token-ring --maximum-states 1000000 --comparison exact
tlc-validate native check --case token-ring --maximum-states 1000000 --comparison fingerprint64
tlc-validate native report --case token-ring --maximum-states 1000000 --comparison exact
```

Add `--require-exact` to make the detailed report command fail when the search
cannot establish exact completion or when the selected requirements are unmet.
Use `--require-property <formal-name>` with that flag to require a particular
property to have been selected. The command still prints the scoped report
and its observed outcomes before reporting the admission failure.

Read the comparison the run reports. A VIEW uses equality even when the
requested comparison was fingerprinting.

Omitting `--comparison` preserves the scenario's selection, except that
`--require-exact` selects equality. A strict request that names
`fingerprint64` runs that search and is then refused. To retain a graph
or decisive witness with an explicit policy, use `native run` with that option
and pass the same option to `compare run`. The latter verifies the retained
policy against the requested run, applying the checker defaults and the VIEW
equality rule. Reports written before scope was recorded require regeneration
for graph or decisive comparison.

`native check` and `native run` print the starting candidates and their source,
the excluded candidates, any queue capacity rejections, the expected violations
and whether the selected requirements were met. `native run` also writes them
under `coverage` in `report.json`, with the expected result of each selected
check. The starts, exclusions and expectations match `CheckReport.coverage`. The
requirement summary uses the verdicts in the same file, where `unavailable` and
`vacuous` are undetermined. "Search exhausted" in either command refers to that
scope. Only `native report --require-exact` decides
exact completion. Sampled evidence written before `coverage` was recorded must
be regenerated before it can be verified.

A native graph report records `search.identity` and `search.comparison` from
the traversal. `graphComplete` records exhaustion within that search scope.
A decisive witness also records the search scope. Simulation instead records
a trace stream and has no `search` field or comparison option. A successful
TLC graph comparison establishes equality of the retained graphs and carries
the native search scope into `comparison.json`.
