# SwiftTLA proposals

This directory holds ideas we are trying. Designs, names and priorities can change as we learn from real models. For current behavior, start with the [project README](../README.md).

| Proposal | Status | Question |
|---|---|---|
| [0011 · Language and checking integrity](0011-language-and-checking-integrity.md) | Implementing | What does a successful check establish? |
| [0011a · Semantic core](0011a-semantic-core.md) | Implementing | Which decisions should survive from authored Swift to both outputs? |
| [0011b · Generated runtime](0011b-generated-runtime.md) | Proposed | What can we stop emitting for every model? |

## Reading a status

- **Exploring** means we are investigating a question.
- **Proposed** means we have a direction to try.
- **Implementing** means some work is underway. Individual experiments can still be rejected.
- **Adopted** means the change landed and its behavior was validated. Link the implementation and update the relevant product documentation.
- **Superseded** means a later design replaced this one. Link its successor.

Edit a proposal in place as the design changes. When an experiment settles a question, record what was tested, the revision and the result. A proposal alone makes no API or release commitment.
