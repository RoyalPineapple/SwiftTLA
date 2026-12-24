# Random runs prototype

A prototype for checking systems too big to check completely: random runs through a model, three ways of picking
the next step, and shortening of what they find. Design: [Checking big systems with random runs](https://claude.ai/artifact/VhVtAartQU6srwtiX5wERZ).

It is a tool, not part of the library. It drives the checker's public `StateMachine.successors()`, the same
function a complete check uses, so every finding is a real behavior of the model. The library version will run on the
one runtime with a random picker instead (step 10 of the engine map).

## The test model

`Sources/Bench/Deli.swift` is The Infinite Deli, Chapter 3, with one change: a configuration field `plant` switches on
one planted bug.

| plant | Bug | Breaks |
| --- | --- | --- |
| 1 | the hot dog on buzzer three goes out as a BLT | `rightSandwich` |
| 2 | a refused grilled cheese on buzzer two puts the buzzer back twice | `noBuzzerTwice` |
| 3 | a Reuben ready while two bags wait is never bagged | `everyBuzzerComesBack` (liveness) |
| 4 | with every buzzer out and two bags waiting, a BLT goes out as a grilled cheese | `rightSandwich` |
| 5 | a BLT ready while two grilled cheeses wait goes out as a grilled cheese | `rightSandwich` |
| 6 | a third Reuben, possible only after the van restocks, goes out as a BLT | `rightSandwich` |

## Running it

```sh
swift build -c release --product Bench          # about 25 minutes cold
B=.build/release/Bench
$B complete bgrh 6 5000000                      # breadth-first search over the whole menu
$B random bgrh 6 swarm 1 300 200 show           # picker, seed, seconds, steps per run; "show" prints the trace
$B live bgrh 3 1 50 200                         # the library's MachineSimulator on the liveness bug
./sweep.sh 6 300 200 10 2                       # 10 seeds of each picker, 2 at a time, into results/
python3 summ.py 6
```

Menu letters: b BLT, g grilled cheese, r Reuben, h hot dog.

## Pickers

- `uniform`: every enabled step equally likely.
- `swarm`: each run switches each step kind on or off with even odds the first time it meets it. When every enabled
  step is off, it takes any of them.
- `steered`: weight 1 / (1 + visits)², where visits counts how often this session reached that state.
- `fields`: half the time, the step whose fields take the rarest values so far; otherwise any step.

## Shortening

Loop cutting, then delta debugging where replay skips steps that are no longer enabled, then a breadth-first search
of at most 300 states from each state on the run. Every candidate is replayed and kept only if it still breaks the
same claim.
