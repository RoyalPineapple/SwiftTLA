# SwiftTLA proposals

This directory holds ideas we are trying. Designs, names and priorities can change as we learn from real models. For current behavior, start with the [project README](../../README.md).

**Train 11** · [Delivery plan and scoreboard](0011-delivery.md) · [Acceptance gates](0011-gates.md)

| Proposal | Status | Question |
|---|---|---|
| [0011 · Language and checking integrity](0011-language-and-checking-integrity.md) | Implementing | What does a successful check establish? |
| [0011a · Semantic core](0011a-semantic-core.md) | Implementing | Which decisions should survive from authored Swift to both outputs? |
| [0011b · Generated runtime](0011b-generated-runtime.md) | Implementing | What can we stop emitting for every model? |

## Reading a status

- **Exploring** means we are investigating a question.
- **Proposed** means we have a direction to try.
- **Implementing** means some work is underway. Individual experiments can still be rejected.
- **Adopted** means the change landed and its behavior was validated. Link the implementation and update the relevant product documentation.
- **Superseded** means a later design replaced this one. Link its successor.

Edit a proposal in place as the design changes. When an experiment settles a question, record what was tested, the revision and the result. A proposal alone makes no API or release commitment.

## Earlier proposals

- [Algorithms, second wave](AlgorithmsWave2.md)
- [Checking machines together](CheckingMachinesTogether.md) and [Bluetooth sketch](CheckingMachinesTogether.BluetoothSketch.md)
- [Engine graph types](EngineGraphTypes.md)

## Where decisions live

This is the repository's proposal directory. For Train 11 the [tracked acceptance gates](0011-gates.md) define what it takes to claim completion. The designs can change. Change a gate explicitly in review before relying on a different criterion. Working notes, experiment logs and CI dashboards provide evidence and scheduling only. These gates do not change GitHub branch protection.
