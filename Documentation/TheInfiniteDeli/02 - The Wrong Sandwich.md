# Chapter 2 · The Wrong Sandwich

It takes longer to fry the bacon than it takes to say “BLT.”

You order one. I order a grilled cheese. You get buzzer 1 and I get buzzer 2. Just as yours goes off, you step outside to take a phone call. Mine goes off a minute later. By the time you come back, I’ve eaten half my sandwich.

Did I cut in line?

The cook made your BLT first. You can take as long as you like to come and get it.

## Two actors

Today the deli has two parts. The till takes orders and hands out buzzers. The kitchen cooks. Each one is a Swift actor, so each one has its own state, and no other code can touch that state while it works.

That is what Swift promises. Two actors never write the same memory at the same time. The compiler checks it for you, and you will never see a data race between the till and the kitchen.

Swift does not promise anything about the order in which their messages arrive. Actors stop data races, not race conditions. This chapter is about the second kind.

## A hundred lunches

Here is a kitchen with a [mistake](Sources/02/PileTill.swift) in it.

```diff
-        grill = .cooking(ticket: tickets[0])
+        grill = .cooking(ticket: tickets[tickets.count - 1])
```

The cook always takes the newest ticket. We [ordered our two sandwiches a hundred times](Sources/02/TryThePile.swift) on real actors, listened for the buzzers, and picked up my grilled cheese before your BLT. Here is [the tally](Reports/02/trials.txt).

```text
Both buzzers before the first call: 50 of 100
Called out of order: 1 of 100
Wrong sandwich at pickup: 0 of 100
```

We broke the kitchen and it went wrong once. [Another hundred lunches](Reports/02/trials-repeat.txt) didn’t go wrong at all. A bug like this gets into a release because it hides in exactly this way.

Here is the rule we wanted to test. While the cook is making a sandwich, the ticket on the grill must be the oldest ticket in the queue.

```swift
@Invariant var firstInFirstOut: Bool {
    grill == .empty || grill == .cooking(ticket: tickets[0])
}
```

Now give [the checker](Sources/02/VerifyCounterexamples.swift) the model behind those two actors, with the same two choices for lunch. The checker does not wait to get lucky. It tries every order in which the actors can take their turns.

```swift
try await #check(PileTill.self, configuration: .init(menu: [.blt, .grilledCheese]))
```

```text
PileTill violated kitchen.firstInFirstOut.
...
Reached
  Distinct states: 73
  Transitions: 94
  Depth: 6
```

Here are the last two steps of [the trace](Reports/02/number.txt). Watch the ticket numbers.

```text
  4. deliver to kitchen.accept (Chapter02/PileTill.swift:21:5): kitchen.inputs waiting: [accept(number: two, item: blt)] → [], kitchen.tickets: [Ticket(number: one, item: blt)] → [Ticket(number: one, item: blt), Ticket(number: two, item: blt)]
  5. kitchen.prepare (Chapter02/PileTill.swift:33:5): kitchen.grill: empty → cooking(ticket: Ticket(number: two, item: blt))
```

We both ordered BLTs. The cook took my ticket while yours was still at the front of the queue. If we only checked the filling, we would never catch me cutting in line.

The checker found it in five steps, every time. The actors you ship are made from the same model, so the five steps are five things your app can really do.

## The missing minute

When the cashier hands you a buzzer, your order has only reached the kitchen’s **inbox**. The kitchen still has to take the message out and add a ticket to the queue.

Suppose we both have buzzers. Your ticket is in the queue. My order is still in the inbox. The cook still takes the newest ticket.

**You get served first**

1. The cook starts on the only ticket in the queue, yours.
2. The kitchen takes my order out of the inbox.

**I cut in line**

1. The kitchen takes my order out of the inbox.
2. The cook starts on the newer ticket, mine.

The two buzzers in our hands tell us nothing about how many tickets the cook had to choose from. Each possible order of those steps is an *interleaving*. On real actors, the scheduler picks one. The checker tries them all.

## Five buzzers

Yesterday, calling your number and handing you your sandwich happened in one step. Then you stepped outside to take that phone call.

The cashier can give you any of [five buzzers](Sources/DeliMenu/Menu.swift). There is no buzzer 6.

```swift
@TLAShared
public enum Buzzer: Int, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case one = 1, two, three, four, five
}
```

You can place an order and you can pick it up. In between, the deli has something to tell you. Two actions, three outputs.

```swift
@TLAModel
struct Till {
    @Outputs
    enum Counter: Hashable, Sendable {
        case buzzer(number: Buzzer)
        case ready(number: Buzzer)
        case sandwich(item: MenuItem)
    }

    // The till's state and actions come next.
}
```

Look behind the counter. The buzzers sit in a stack on the rack. When you hand one back, the cashier puts it on top, and the next customer gets that one. Every buzzer that is not on the rack is out with a customer who ordered something. Sandwiches wait in the to-go window, each one wrapped with a number written on it.

The [till](Sources/02/Till.swift) keeps those three things.

```swift
enum BuzzerState: Hashable, Sendable {
    case onRack
    case out(ordered: MenuItem)
}

struct Sandwich: Hashable, Sendable, FormalCollectionElement {
    let number: Buzzer
    let item: MenuItem
}

private(set) var rack: [Buzzer] = [.one, .two, .three, .four, .five]
private(set) var buzzers: TotalMap<Buzzer, BuzzerState> = TotalMap(repeating: .onRack)
private(set) var toGoWindow: Set<Sandwich> = []
```

A `TotalMap` has an entry for every key. Our keys are the five cases of `Buzzer`. The window is a `Set` because the sandwiches in it are in no order. You find yours by its number.

Here is what the cashier sees while you are on the phone.

| | |
|---|---|
| Rack | 3, 4, 5 |
| Buzzer 1 | out, BLT |
| Buzzer 2 | out, grilled cheese |
| Window | BLT for 1 |

## Order

The bakery van has been bringing us fresh rolls all morning. We can take orders as long as there is a buzzer on the rack.

```swift
@Linked(capacity: 5) var kitchen = Kitchen()

@Action mutating func order(@In(\Self.menu) _ item: MenuItem) throws {
    try #when(!rack.isEmpty)
    let number = rack[0]
    rack.remove(at: 0)
    buzzers[number] = .out(ordered: item)
    try $kitchen.send(.accept(number: number, item: item))
    outputs.buzzer(number: number)
}
```

`@In` tells the checker which [menu items](Sources/DeliMenu/Menu.swift) we can order. `@Linked` makes the kitchen a separate actor with its own turns, and gives it room for five messages in each direction. The cashier can give you your buzzer as soon as the order is in the inbox.

Here is the kitchen’s side. It keeps the deli’s only queue of tickets. Nobody calls the cook. The cook is a process: it watches the queue, and when there is a ticket, it gets to work.

```swift
@Action mutating func accept(number: Buzzer, item: MenuItem) throws {
    try #when(!tickets.contains { ticket in ticket.number == number })
    tickets.append(Ticket(number: number, item: item))
}

@Process private static func cook() async throws {
    while true {
        try await prepare()
        try await call()
    }
}
```

The `#when` in `accept` is the kitchen’s one rule for the till: never send a number that is still in the queue.

The cook has two jobs. Start the oldest ticket and, once the sandwich is ready, call the number on it.

```swift
@Step private mutating func prepare() throws {
    try #when(!tickets.isEmpty)
    grill = .cooking(ticket: tickets[0])
}

@Step private mutating func call() {
    switch grill {
    case .cooking(let ticket):
        tickets.remove(at: 0)
        outputs.ready(number: ticket.number, item: ticket.item)
        grill = .empty
    case .empty: break
    }
}
```

The ticket stays at the front until the cook finishes it. More orders can come in while the bacon fries. That is why `firstInFirstOut` can compare the ticket on the grill with the one at the front of the queue.

The kitchen never touches a buzzer. It reads the number off the ticket and writes it on the wrapper.

The two actors share [`MenuItem` and `Buzzer`](Sources/DeliMenu/Menu.swift). Sharing those types takes a [compiler plugin](Sources/MenuPlugin/Plugin.swift) and a [macro declaration](Sources/02/MenuModel.swift) in the target that uses it. The [example package](Package.swift) wires them together.

## Ready

The cook’s call goes back to the till. The cashier puts the sandwich in the window and sets off your buzzer.

```swift
@Outputs(of: \Self.$kitchen)
private mutating func receive(_ call: Kitchen.Call) {
    switch call {
    case .ready(let number, let item):
        toGoWindow.insert(Sandwich(number: number, item: item))
        outputs.ready(number: number)
    }
}
```

We have the cook taking tickets in order. Now let’s give you my grilled cheese.

In [this kitchen](Sources/02/MixedTill.swift) the cook reads your number off the ticket on the grill and the filling off the newest ticket in the queue.

```swift
let filling = tickets[tickets.count - 1].item
tickets.remove(at: 0)
outputs.ready(number: ticket.number, item: filling)
```

The right buzzer goes off. The ticket on the grill was yours all along. Our first rule is satisfied.

Every sandwich in the window must be what the holder of that buzzer ordered.

```swift
@Invariant var rightSandwich: Bool {
    toGoWindow.allSatisfy { sandwich in buzzers[sandwich.number] == .out(ordered: sandwich.item) }
}
```

`claims:` picks the rule. `failing:` tells Swift Testing we expect the checker to break it.

```swift
let bad = try await #check(MixedTill.self, configuration: .init(menu: [.blt, .grilledCheese]),
                           claims: \.rightSandwich, failing: \.rightSandwich)
```

```text
MixedTill violated rightSandwich.
...
Reached
  Distinct states: 302
  Transitions: 530
  Depth: 8
```

This time it takes [seven steps](Reports/02/mixed.txt), including the trip back from the kitchen.

```mermaid
sequenceDiagram
    participant T as Till
    participant K as Kitchen inbox
    participant G as Kitchen
    T->>K: 1 · Order 1, BLT
    T->>K: 2 · Order 2, grilled cheese
    K->>G: 3 · Queue ticket 1
    K->>G: 4 · Queue ticket 2
    G->>G: 5 · Start ticket 1
    G->>G: 6 · Call 1 with the filling from ticket 2
    G-->>T: 7 · Grilled cheese for 1
```

The trace ends with the sandwich in the window.

```text
  7. handle self.receive (Chapter02/MixedTill.swift:90:5) for kitchen.ready(number: one, item: grilledCheese) → self: kitchen.outputs waiting: [ready(number: one, item: grilledCheese)] → [], self.toGoWindow: [] → [Sandwich(number: one, item: grilledCheese)]
```

There is our opening lunch with one change. Buzzer 1 goes off, and the sandwich with a 1 on it is a grilled cheese. You ordered a BLT.

The fix is one line. Read both parts of the order from the same ticket.

```swift
outputs.ready(number: ticket.number, item: ticket.item)
```

## Pickup

You are still on the phone. I hand over number 2. The cashier takes the sandwich marked 2 out of the window and puts my buzzer on top of the rack.

```swift
@Fair(.each) @Action mutating func pickup(_ number: Buzzer) throws {
    try #when(toGoWindow.contains { sandwich in sandwich.number == number })
    let sandwich = #choose(from: toGoWindow) { sandwich in sandwich.number == number }
    toGoWindow.remove(sandwich)
    buzzers[number] = .onRack
    rack.insert(number, at: 0)
    outputs.sandwich(item: sandwich.item)
}
```

`#choose` picks the one sandwich in the window with your number on it. There is never more than one, because nobody else holds your buzzer.

The rack is a stack. [Hand back 2 and then 5](Sources/02/Service.swift), and the next two customers get 5 and then 2.

```text
Back: 2, then 5
Out: 5, then 2
```

Now try to collect your BLT too early, just after you order. `step` takes exactly one turn. You have the buzzer and the kitchen has not touched the ticket.

```swift
try till.step(.order(item: .blt))
let before = till.snapshot
```

```swift
try till.send(.pickup(number: .one))
```

```text
noMatchingSuccessor: the machine cannot take this action now. A #when does not hold, an argument is outside its values, or a queue that the action writes to is full.
```

That is [what Swift threw](Reports/02/refusal.txt). The test catches the error and compares the entire machine with the snapshot we took before you tried.

```swift
#expect(till.snapshot == before)
```

Nothing changed. Once the sandwich is in the window, the same call succeeds. Try it a third time and it fails again, because the window is empty.

Now [run the two actors](Sources/02/Service.swift) through our opening lunch.

```swift
try await till.send(.order(item: .blt))
try await till.send(.order(item: .grilledCheese))
try await till.settle()
try await till.send(.pickup(number: .two))
let counter = try await till.model
#expect(counter.toGoWindow == [Till.Sandwich(number: .one, item: .blt)])
#expect(counter.rack == [.two, .three, .four, .five])
try await till.send(.pickup(number: .one))
```

`settle()` waits until the actors have finished the work they can do on their own. We still have to walk up to the counter. [The output handler](Reports/02/reverse.txt) heard this.

```text
buzzer(number: DeliMenu.Buzzer.one)
ready(number: DeliMenu.Buzzer.one)
buzzer(number: DeliMenu.Buzzer.two)
ready(number: DeliMenu.Buzzer.two)
sandwich(item: DeliMenu.MenuItem.grilledCheese)
sandwich(item: DeliMenu.MenuItem.blt)
```

The cook called you first. I ate first. Your BLT was still in the window when you came back.

You have seen this shape in your own code. A download manager works through a serial job queue. The buzzers are reusable request IDs. Finishing the work and letting the caller collect the result are two different moments. Give the ID to somebody else in between and they might get your file.

## What we owe you

Yesterday we waited for the whole line to empty. Now we can follow your buzzer. In [this version](Sources/02/PatientTill.swift) we have taken the `@Fair(.each)` off `pickup`. You can stay on the phone as long as you like.

```swift
var holdingOne: Bool { buzzers[.one] != .onRack }

@LeadsTo(from: \Self.holdingOne) var lunchReady: Bool {
    toGoWindow.contains { sandwich in sandwich.number == .one }
}
@AlwaysEventually var buzzerOneReturns: Bool { buzzers[.one] == .onRack }
```

Read `@LeadsTo` as “whenever this is true, that must be true now or later.” Start the clock the moment the cashier hands you number 1. Will your BLT ever be in the window?

The second claim takes us back to `@AlwaysEventually`. Pick any moment. Either number 1 is on the rack already, or somebody has to bring it back. Pick the moment just after you order, and that somebody is you.

Let’s [check them separately](Sources/02/VerifyCounterexamples.swift). Everybody orders BLTs.

```text
PatientTill held: every checked claim holds.

Checked
  Claims: lunchReady held
```

```text
PatientTill violated buzzerOneReturns.
...
  5. handle self.receive (Chapter02/PatientTill.swift:41:5) for kitchen.ready(number: one, item: blt) → self: kitchen.outputs waiting: [ready(number: one, item: blt)] → [], self.toGoWindow: [] → [Sandwich(number: one, item: blt)]  ← the cycle starts here
  6. the state stays: no field changed
  From state 5 on, nothing happens: the state stays as it is forever.
```

There is [your BLT](Reports/02/prepared.txt), in the window. [You never came back](Reports/02/waiting.txt).

Now put `@Fair(.each)` back on `pickup`. We are assuming that once a customer’s sandwich is waiting and stays waiting, that customer comes back for it. The word `each` matters. Watching other people come and go tells us nothing about you.

When you hand back number 1 and the cashier gives it to me, the same promise applies to my lunch. We write it once in [the till](Sources/02/Till.swift), with one answer for each buzzer.

```swift
@AlwaysEventually var everyBuzzerComesBack: TotalMap<Buzzer, Bool> {
    TotalMap { number in buzzers[number] == .onRack }
}
```

SwiftTLA checks it five times, once for each buzzer. Each buzzer has to come back. They never have to be on the rack at the same time.

## Five buzzers, two fillings

We’ll [check the whole deli](Sources/02/VerifyBuzzers.swift) with all five buzzers. Everyone can choose between your BLT and my grilled cheese.

```swift
let report = try await #check(Till.self, configuration: .init(menu: [.blt, .grilledCheese]))
```

```text
Till held: every checked claim holds.

Checked
  Claims: NoQueueOverfill held, NoUnacceptedMessage held, allBusy reached, bothReady reached, everyBuzzerComesBack held, kitchen.firstInFirstOut held, rackIsTheFreeBuzzers held, rightSandwich held
  Left out: none
  Constraints: none
  Fairness: weak deliver_kitchen_outputs, weak deliver_self__send_kitchen, weak self.pickup(1), weak self.pickup(2), weak self.pickup(3), weak self.pickup(4), weak self.pickup(5), weak kitchen.prepare or call
  State limit: 1000000
...
Reached
  Distinct states: 393992
  Transitions: 1290400
  Depth: 46
```

In the [five-buzzer run](Reports/02/five.txt), `allBusy reached` gives us a moment when every buzzer is out. `bothReady reached` gives us one where our two sandwiches wait in the window together. Every sandwich in the window matches its buzzer, the rack holds exactly the buzzers nobody has, and on every fair run each buzzer comes back.

That is every order in which five customers, a till and a kitchen can take their turns, for two fillings. No run of real actors could cover that much.

Now put the Reuben and the hot dog back on the menu. Five people can order 1,024 different combinations of sandwiches. We [tried them all](Reports/02/deli.txt) on the plain machine. Each time we took all five orders, made all five sandwiches and let everyone pick up in reverse order.

```text
Five orders, four fillings: 1024 combinations
```

That test covers every choice of lunch, in one order of events. The two-filling check covers every order of events, for two choices of lunch. Neither one covers both. Be clear with yourself about which one you ran.

## Customer six

For the [lunch rush](Sources/02/LunchRush.swift) we put all five buzzers out and kept the full menu. We took 150 orders in groups of five. The customers always came up in the order 2, 5, 3, 1, 4. Because the rack is a stack, the next group got their buzzers in the opposite order: 4, 1, 3, 5, 2. We checked every sandwich against the order for that buzzer.

```text
Outputs: 450
Rack: [4, 1, 3, 5, 2]
```

That is [three outputs per customer](Reports/02/rush.txt). When the sixth customer walks in, the till hands over a buzzer that someone has already used. Yesterday we would have needed a number the checker had never seen. Today the rack is always some order of the same five buzzers. Once the kitchen is quiet and every buzzer is back, the deli is in a state the checker has already seen, and SwiftTLA already knows everything that can happen next.

The bakery van has kept up with us all day. The corned beef is another matter.

[Chapter 3 · Sorry, We’re Out of Reubens](03%20-%20Sorry%2C%20We%E2%80%99re%20Out%20of%20Reubens.md)

---

[Swift files](Sources/02/) · [Checker reports and test output](Reports/02/) · [Shared menu](Sources/DeliMenu/Menu.swift) · [Run the examples](01%20-%20The%20Infinite%20Deli.md#run-the-examples)
