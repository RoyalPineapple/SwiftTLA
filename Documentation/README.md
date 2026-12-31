# SwiftTLA documentation

[← SwiftTLA](../README.md)

## Start here

| Guide | What it covers |
| --- | --- |
| [Getting started](GettingStarted.md) | Add the package, write a first model, check it in a test. |
| [Authoring guide](AuthoringGuide.md) | Every SwiftTLA word: what it means, the rule behind it, and a short example. The main guide. |
| [SwiftTLA in practice](SwiftTLAInPractice.md) | What the checks find in the demo apps: an actor that sells one seat twice, a camera that keeps a clip it should discard, a merge that drops values, and Dijkstra's mutual exclusion. |

## Writing models

| Guide | What it covers |
| --- | --- |
| [Checking machines together](CheckingMachinesTogether.md) | Models that hold other models: owned and linked members, outputs, many copies, TLA+ export. |
| [Model authoring reference](ModelAuthoring.md) | The full rules of the checked Swift subset. |
| [Typed collections](ModelCollections.md) | `TotalMap`, records and collections in model state. |
| [Generated machines](GeneratedMachines.md) | How an app runs the model directly or through its `Actor`. |
| [A counter and a clock in SwiftUI](CounterAndClock.md) | A small app that runs a checked model. |
| [Find a double booking in Ticket Office](TicketOfficeWalkthrough.md) | The Ticket Office story, step by step. |

## How it works

| Document | What it covers |
| --- | --- |
| [Compiler design](Design.md) | The pipeline from Swift to checked machine and TLA+, the engine models, and what backs each check. |
| [The compiler](Compiler.md) | Passes, modules and entry points. |
| [Managed composition in the checker](ManagedEngineComposition.md) | How the checker's engine models run a search, replay a move and route linked calls. |
| [Checking linked members](LinkedReduction.md) | How a check explores linked members and merges their equal states. |

## For maintainers

These describe how SwiftTLA is checked against TLC and released. Model authors don't need them.

| Document | What it covers |
| --- | --- |
| [Production readiness](ProductionReadiness.md) | Which checks a release must pass, and the record kept for it. |
| [Independent validation pipeline](FiniteGraphComparison.md) | Comparing SwiftTLA's state graphs with TLC on the upstream TLA+ examples. |
| [Temporal and symmetry comparison](TemporalSymmetryConformance.md) | The hosted temporal and symmetry comparison. |
| [Testing guide](../Tests/TESTING.md) | The test targets and how to run them. |

The [demo apps](../Demo/) and the [upstream TLA+ ports](../Examples/) have their own READMEs.
