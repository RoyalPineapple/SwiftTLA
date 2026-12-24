# Thermostat

> Historical: the measurements and harness behaviour below are from the first hand-written pieces (old rules: a door
> harness holding the member `@Owned`). `Split/` now holds split-gen's output (DESIGN.md, "Pieces of one wall"); the
> current verdicts, premises and sizes are in `../../RESULTS.md`.

A thermostat (`Thermostat`, the holder) and the furnace it drives (`Furnace`, the member), one wall:
`@Linked(capacity: 1) var furnace = Furnace()`. Two heat levels. The furnace's flame (`burning`) and its warmth
(`warmth`, 0 to 2) are private; its two processes warm it one step at a time to the level it was lit for (one step
to low, two to high) and cool it back. It reports `reached(level:cycle:)` and `cold(cycle:)`. Each heating cycle
carries a bit that alternates, so the thermostat can tell a late report of the last cycle from this one's (without
it, the stand-in's free reports make `runningAtTheAskedLevel` fail on the thermostat's side for a run the system does
not have).

The stand-in keeps `target` and `cycle` (both are payloads) and drops `burning` and `warmth`. Every guard of the
furnace's actions and steps reads a dropped field, so all four are removed: the stand-in takes any message, and its
fair steps `heat` and `cool` are always enabled and may always do nothing. So `NoUnacceptedMessage` covers nothing on
this wall, and `backToOff` is not decided on the split (it fails on the thermostat's side: the stand-in may never
say `reached`).

## Claims

| Claim | Model | Says |
| --- | --- | --- |
| `fanOnlyWhileRunning` | Thermostat | the fan is on only while the thermostat is running |
| `runningAtTheAskedLevel` | Thermostat | while running, the level the furnace reached is the level asked for |
| `backToOff` | Thermostat | always eventually off (`satisfied` is `@Fair`) |
| `furnace.warmthInRange` | Furnace | warmth stays in 0...2 |

## Variants

| Folder | Kind | What changed |
| --- | --- | --- |
| `ThermostatBugFanStaysOn` | bug in H | `satisfied` leaves the fan on |
| `ThermostatBugPilotLight` | bug in M, seen only by H's claims | the furnace reads the dial only when it first lights its pilot (`if !pilotLit { target = level; pilotLit = true }`), so a second cycle at another level reports the first level |
| `ThermostatBugCancelStuck` | bug in H that the split misses | `satisfied` may cancel while igniting; a shutdown before any warm-up leaves the furnace cold but silent, and the thermostat waits in `stopping` for good: the system stops |
| `ThermostatBugEagerVent` | bug in M that the split misses | as CancelStuck, plus the furnace vents a step of heat at once on shutdown (`warmth -= 1`), so a shutdown before any warm-up takes warmth to -1 |
| `ThermostatHoldsCancelEarly` | must hold | as CancelStuck, but the furnace says `cold` at once when it is shut down before it has warmed |

## Measured (release, this container, shared CPUs)

M side: the literal DESIGN.md harness stops once it sets a refused message aside (`ignite` while burning,
`shutDown` while not). With `afterRefusal` (`Systems/HarnessAfterRefusal`) the furnace's side holds (80 states), and
the venting furnace's side also holds (76 states): it misses EagerVent's bug.

| System / variant | Full | H side (`ThermostatWithFurnaceStandIn`) | M side (`FurnaceHarness`) | Split verdict by DESIGN.md | Equals full? |
| --- | --- | --- | --- | --- | --- |
| Thermostat | held, 50 states, 0.04 s | violated `backToOff`, 124 states, 0.09 s (spurious; liveness, not used) | stopped, 15 states, 0.04 s | safety of H held (split); `backToOff` full: held; furnace's claim undecided (harness stops) | yes for what the split decides |
| BugFanStaysOn | violated `fanOnlyWhileRunning`, 10 states, 0.04 s | violated `fanOnlyWhileRunning`, 21 states, 0.04 s | stopped, 15 states | violated (replayed) | yes |
| BugPilotLight | violated `runningAtTheAskedLevel`, 29 states, 0.06 s | violated `runningAtTheAskedLevel`, 25 states, 0.05 s | stopped, 15 states | violated: the H-side run skips `target = level` on the first cycle, which the real furnace cannot, so the replay fails; checked in full: violated | yes, by the full fallback |
| BugCancelStuck | **stopped**, 15 states, 0.04 s | violated `backToOff` (liveness, not used), 252 states, 0.17 s; safety held, no stop | stopped, 15 states | safety held on the split; the stop is found only because `backToOff` goes to full | only through the liveness fallback; without a liveness claim the split would say held |
| BugEagerVent | violated `furnace.warmthInRange`, 9 states, 0.05 s | violated `backToOff` (liveness, not used), 252 states, 0.18 s | stopped, 15 states; with `afterRefusal`: **held**, 76 states | `furnace.warmthInRange` is decided on the M side: undecided (literal harness) or **held** (with `afterRefusal`) | **no** (with the stop fixed: a false held) |
| HoldsCancelEarly | held, 108 states, 0.06 s | violated `backToOff` (liveness, not used), 252 states, 0.20 s | stopped, 15 states | safety held (split); `backToOff` full: held | yes |

## The holes the Bug variants show

- **A stop is not covered** (`ThermostatBugCancelStuck`). The stand-in has more behaviours than the furnace, so a
  state where the real system can do nothing may have a successor on the thermostat's side. "No stop" is not a
  safety claim that more behaviours preserve. The split must check the stop (deadlock) in full, or the stand-in must
  keep what enables the member's steps.
- **The harness takes inputs at different times than a linked member** (`ThermostatBugEagerVent`, DESIGN.md hole
  (3)). The harness holds the furnace `@Owned`, and an owned member's enabled process step blocks the holder's
  inputs. So after `ignite` the harness cannot deliver `shutDown` until `heat` has run, while the real linked
  furnace can take it before. Every state where `shutDown` meets a burning furnace with warmth 0 is missing from
  the harness.
