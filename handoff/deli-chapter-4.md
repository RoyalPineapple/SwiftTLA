# Handoff: Infinite Deli chapter 4, Swift and TLC disagree on the state count

Status (25 Dec, ~09:55 UTC): cause found, and PR 704 introduced it. The ruling belongs to the soundness thread. PR 704 waits on it.

## What differs
Branch `claude/project-thread-hvng2x` at fe94cf1e, chapter `Documentation/TheInfiniteDeli/Sources/04`, check `#check(Street.self, configuration: .init(menu: [.reuben]), copies: [\.customers: 2])`.
Swift counts 18,362 states and TLC counts 17,162. Both reach depth 43 and give the same verdicts.

## Cause
A linked member's action whose branches send different numbers of messages. In `Kitchen.accept`, only the in-stock branch sends to the van, and the van's mailbox has capacity 1.
- The TLA+ export requires room for the MOST the action can send before it starts (`Len(van_inbox) + 1 <= 1`). So it refuses the "86" branch too, even though that branch sends nothing.
- The Swift checker checks room only for what the step actually sends. So it lets the "86" go through while the van's `call` is still waiting.
- Proof: delete that one conjunct from `deli_kitchen_receive` in the exported Street.tla, and TLC counts exactly 18,362.
- The first extra state is reached by: walkIn C1, walkIn C2, nextPlease, deliver, deliver, nextPlease, deliver, deliver, prepare, call, deliver, C1 collect, handOver, C1 leave, walkIn C1, nextPlease, then the kitchen delivery that answers "86". TLC's successors from the state before that last step are only the van's receive and the kitchen's prepare.

## Small model (2 models, 11 vs 10 states)
`Desk` holds `@Linked(capacity: 1) var bell = Bell()`. Its only action is `press(@In(0...1) loud: Int)`: `#when(log.count < 2); log.append(loud); if loud == 1 { try $bell.send(.ring) }`. `Bell.ring()` just counts.
- Hand count, room checked per send: 11 states. The extra one is log [1, 0] with the ring still waiting.
- Hand count, room for the most checked first: 10 states.
- Swift on the shared branch: 11. TLC on the export: 10.
- Files: project folder `soundness/deli-ch4-1200/small/`.

## On main (98798ab4)
Swift counts 11 and TLC counts 11. Main's export checks room per send, so it agrees with the checker. On the shared branch, commit 531d8222 ("Gate: room checked before the step") changed the export to room-for-the-most-first. The Swift checker wasn't changed to match. So PR 704 introduced the disagreement.

## Which side matches the app
The runtime's linked actor checks `hasRoom(most)` before a step (`Sources/SwiftTLA/Runtime/Links/LinkedActor.swift`, "room for the most the step may send"). So the app refuses a quiet press while the bell's mailbox is full. The export matches the app. The Swift checker allows steps the app never takes, so it over-approximates. That's within "the checker can do a bit more", but it breaks agreement with TLC, and a `@Reachable` witness could be one the app can't follow.

## Next step
The soundness thread rules on it. The likely fix is in the Swift checker's linked step: check room for the most before the step, as the runtime does. Then Chapter 4 should count 17,162, and its prose is requoted (`Reports/04/street.txt` and the chapter's Reached block). Don't quote a count until then.

## Reproduce
- Swift: `cd Documentation/TheInfiniteDeli && swift build --build-tests && swift test --skip-build --filter Chapter04.checkTheStreet`.
- Export: `swifttla-export --output OUT --record OUT/rec.swift --module Chapter04 --library-source DeliMenu Sources/DeliMenu/Menu.swift --library-source MenuPlugin Sources/MenuPlugin/Plugin.swift Sources/04/*.swift`.
- TLC: set `menu = {"reuben"}` and `CustomerIDs = {Customer1, Customer2}`, then `java -cp tla2tools.jar tlc2.TLC -config Run.cfg Street.tla`.
- Scripts that diff the two state sets: `soundness/deli-ch4-1200/{tla.py,cmp.py}`.
