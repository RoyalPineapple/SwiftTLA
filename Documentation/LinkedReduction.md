# Checking linked members

A linked member has its own execution and its own state. The parent can send it typed inputs and handle delivered outputs. Put a rule about the member’s private state inside that member. A parent can check a rule about requests and replies using state it updates when it sends or receives them.

For example, the chime checks that it counts each accepted ring once. The doorbell checks that each confirmation carries the next count and that confirmations never exceed presses. These are different promises. The doorbell can still have unanswered presses. A guarantee that every request eventually receives an answer needs a progress claim with the relevant scheduling assumptions.

## Where a shared member lives

The declaration determines the owner. If Checkout and Warehouse both ask Application to send a message to its Inventory, both messages enter the same inbox. The first delivered request can take the last unit. The reply handler must direct the answer to the caller identified by the protocol. A second Inventory declaration gives a second position and another pair of queues. A dictionary keeps a separate position for each active ID and retains the scheduler’s insertion, removal and queue cleanup rules.

An owned member participates in the enclosing specification. Its method and inline output handlers run in the calling step, including rollback on refusal. A link inside an owned member has its own path and its actual delivery steps.

## How a check runs

1. The check starts from the actual root configurations. It walks the declarations before exploring a member. It records full paths, input sites, output handlers, queue owners and capacities, compatible starts and the selected properties. Validation compares the declared layout with the generated boxes, wires and handler sites. Each linked receiver is explored with the complete finite candidate domain that its inbox accepts. A candidate in this local exploration never injects a message into the application.
2. Starting at the leaves, the checker records each enabled input, refused input, internal step, ordered output batch, selected claim result, queue and idle observation. A silent step still contributes an edge. A peer can send another request in response to a reply. All such interactions remain visible until the owner runs the real scheduler. Neither peer assumes the other’s success.
3. The LinkedPartition engine model groups initially equal observations. It repeatedly splits groups whose sets of labeled transitions to the previous groups differ. Validation then checks every source row against its class in both directions. Each original edge needs a matching class edge and every class edge must be possible from every member of that class. Starts must map exactly and every class needs a witness.
4. An enclosing search uses validated child mappings only in the dictionary of visited states. It runs the original generated machine on the first reachable concrete witness for each key. The owner keeps its own state, each unmerged member, addresses and ordered queues. A linked parent can itself be grouped once its immediate graph closes. A root reports findings from executions reachable under its actual wiring.
5. The report distinguishes explored parent keys from concrete state counts. Local counts measure the input graph at that level, including any child reductions already applied. Replay follows the actual turns from a legal start and checks the final claim. A missing projection or failed replay discards the dependent search. A concrete retry must fit the remaining budget.

## Limits and comparisons

An ordinary exhaustive safety or reachability check tries this automatically. A local exploration stops at 64 positions or 1,024 units of candidate and outcome work. An incomplete graph, unsupported observations, or a graph with one class per position leaves that member concrete. The selected temporal and fairness evidence, custom state limits, views, symmetry, constrained members and process scheduling can require concrete exploration. Full snapshot APIs and live actors retain their original semantics.

A comparison can supply validated classes for supported scalar records to the existing TLA+ writer. The writer decodes the chosen class witness when reading the role, executes the original guarded action and queue operations, and encodes the resulting record in the same variable. A table miss is an error. The source-only writer stays concrete. Compare projected starts, labeled transitions and findings against a separate concrete execution. A smaller graph alone establishes no speedup.
