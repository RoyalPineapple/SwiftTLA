# SwiftTLA documentation

[← SwiftTLA](../README.md)

## Start here

| Guide | What it covers |
| --- | --- |
| [Getting started](GettingStarted.md) | Add the package, write a first model, check it in a test. |
| [Authoring guide](AuthoringGuide.md) | Every SwiftTLA word: what it means, the rule behind it, and a short example. Read this second. |
| [SwiftTLA in practice](SwiftTLAInPractice.md) | Real bugs found in the demo apps: a double booking, a lost camera clip, a merge that drops values. |

## Writing models

| Guide | What it covers |
| --- | --- |
| [Checking machines together](CheckingMachinesTogether.md) | Models that hold other models: owned and linked members, outputs, many copies, TLA+ export. |
| [Model authoring reference](ModelAuthoring.md) | The full rules of the checked Swift subset. |
| [Typed collections](ModelCollections.md) | `TotalMap`, records and collections in model state. |
| [Generated machines](GeneratedMachines.md) | The `Machine` and `Actor` a model generates, and how an app drives them. |
| [A counter and a clock in SwiftUI](CounterAndClock.md) | A small app that runs a checked model. |
| [Find a double booking in Ticket Office](TicketOfficeWalkthrough.md) | The Ticket Office story, step by step. |

## How it works

| Document | What it covers |
| --- | --- |
| [Compiler design](Design.md) | Why the checked subset is shaped the way it is. |
| [The compiler](Compiler.md) | Passes, modules and entry points. |

## For maintainers

These describe how SwiftTLA is checked against TLC and released. Model authors don't need them.

| Document | What it covers |
| --- | --- |
| [Production readiness](ProductionReadiness.md) | What a release qualifies and how. |
| [Independent validation pipeline](FiniteGraphComparison.md) | Comparing SwiftTLA's state graphs with TLC on the upstream TLA+ examples. |
| [Temporal and symmetry comparison](TemporalSymmetryConformance.md) | The hosted temporal and symmetry comparison. |
