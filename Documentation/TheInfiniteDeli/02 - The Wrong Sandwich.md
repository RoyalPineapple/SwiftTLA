# Chapter 2 · The Wrong Sandwich

It takes longer to fry the bacon than it takes to say “BLT.”

You order one. I order a grilled cheese. You get buzzer 1 and I get buzzer 2. Just as yours goes off, you step outside to take a phone call. Mine goes off a minute later. By the time you come back, I’ve eaten half my sandwich.

Did I cut in line?

The cook made your BLT first. You can take as long as you like to come and get it.

## Two actors

Today the deli has two parts. The counter takes orders, hands out buzzers and hands over bags. The kitchen cooks. The kitchen is a Swift actor of its own, so it has its own state, and no other code can touch that state while it works.

That is what Swift promises. The deli and the kitchen never write the same memory at the same time. The compiler checks it for you, and you will never see a data race between the counter and the kitchen.

Swift does not promise anything about the order in which their messages arrive. Actors stop data races, not race conditions. This chapter is about the second kind.

Here is the deli as a drawing. Solid arrows are things you do. Dotted arrows are messages that come back later.

```mermaid
flowchart LR
    You(["Customer"])
    subgraph Deli["Deli (no state of its own)"]
        direction LR
        subgraph Counter["Counter"]
            Rack[("rack of buzzers<br/>last back, first out")]
            Window[("to-go window<br/>bags, slip stapled on")]
        end
        subgraph Kitchen["Kitchen (an actor)"]
            Rail[("order rail<br/>oldest first")]
            Grill["grill"]
        end
    end

    You -- "order(item)" --> Counter
    Counter -- "accept(number, item)" --> Kitchen
    Counter -. "buzzer" .-> You
    Rail --> Grill
    Kitchen -. "ready(number, ordered, made)" .-> Window
    Window -. "buzz" .-> You
    You -- "pickup(buzzer)" --> Window
    Window -. "sandwich" .-> You
```

## A hundred lunches

Here is a kitchen with a [mistake](Sources/02/PileDeli.swift) in it.

```diff
-        grill = .cooking(slip: rail[0])
+        grill = .cooking(slip: rail[rail.count - 1])
```

The cook always takes the newest slip on the rail. We [ordered our two sandwiches a hundred times](Sources/02/TryThePile.swift) on real actors, listened for the buzzers, and picked up my grilled cheese before your BLT. Here is [the tally](Reports/02/trials.txt).

```text
Both buzzers before the first call: 74 of 100
Called out of order: 0 of 100
Wrong sandwich at pickup: 0 of 100
```

We broke the kitchen, and in a hundred lunches the buzzers never once went off in the wrong order. In [another hundred lunches](Reports/02/trials-repeat.txt) it happened once. Not once did anyone get the wrong sandwich. A bug like this gets into a release because it hides in exactly this way.

Here is the rule we wanted to test. While the cook is making a sandwich, the slip on the grill must be the oldest slip on the rail.

```swift
@Invariant var firstInFirstOut: Bool {
    grill == .empty || grill == .cooking(slip: rail[0])
}
```

Now give [the checker](Sources/02/VerifyCounterexamples.swift) the model behind those two actors, with the same two choices for lunch. The checker does not wait to get lucky. It tries every order in which the actors can take their turns.

```swift
try await #check(PileDeli.self, configuration: .init(menu: [.blt, .grilledCheese]))
```

```text
PileDeli violated kitchen.firstInFirstOut.
...
Reached
  Distinct states: 45
  Transitions: 62
  Depth: 6
```

Here are the last two steps of [the trace](Reports/02/number.txt). Watch the slips.

```text
  4. deliver to kitchen.accept (Chapter02/PileDeli.swift:28:5): kitchen.inputs waiting: [accept(number: two, item: blt)] → [], kitchen.rail: [Slip(number: one, item: blt)] → [Slip(number: one, item: blt), Slip(number: two, item: blt)]
  5. kitchen.prepare (Chapter02/PileDeli.swift:40:5): kitchen.grill: empty → cooking(slip: Slip(number: two, item: blt))
```

We both ordered BLTs. The cook took my slip while yours was still at the front of the rail. If we only checked the filling, we would never catch me cutting in line.

The checker found it in five steps, every time. The actors you ship are made from the same model, so the five steps are five things your app can really do.

## The missing minute

When the cashier hands you a buzzer, your order has only reached the kitchen’s **inbox**. The kitchen still has to take the message out and clip a slip on the rail.

Suppose we both have buzzers. Your slip is on the rail. My order is still in the inbox. The cook still takes the newest slip.

**You get served first**

1. The cook starts on the only slip on the rail, yours.
2. The kitchen takes my order out of the inbox.

**I cut in line**

1. The kitchen takes my order out of the inbox.
2. The cook starts on the newer slip, mine.

The two buzzers in our hands tell us nothing about how many slips the cook had to choose from. Each possible order of those steps is an *interleaving*. On real actors, the scheduler picks one. The checker tries them all.

## Three buzzers

Yesterday, calling your number and handing you your sandwich happened in one step. Then you stepped outside to take that phone call.

The cashier can give you any of [three buzzers](Sources/DeliMenu/Menu.swift). There is no buzzer 4. Three buzzers that keep coming back are simpler than a ticket machine that needs a new roll every hundred customers. They are simpler for the checker too: the numbers stop growing, so the search can end.

```swift
@TLAShared
public enum Buzzer: Int, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case one = 1, two, three
}
```

You can place an order and you can pick it up. In between, the deli has something to tell you. Two actions, three outputs.

```swift
@TLAModel
struct Deli {
    @Outputs
    enum Output: Hashable, Sendable {
        case buzzer(number: Buzzer)
        case ready(number: Buzzer)
        case sandwich(item: MenuItem)
    }

    @Linked(capacity: 5) var kitchen = Kitchen()
    @Owned private(set) var counter = Counter(kitchen: \Self.$kitchen)

    // The deli's actions come next.
}
```

The [deli](Sources/02/Deli.swift) keeps nothing of its own. It holds the counter and the kitchen. `@Linked` makes the kitchen a separate actor with its own turns, and gives it room for five messages in each direction. `@Owned` puts the counter in the deli's own turn: when you walk up to the counter, you get your answer right there. The counter holds a link to the same kitchen, `@Linked var kitchen: Kitchen`, so it can pass orders back.

Look behind the counter. The buzzers sit in a stack on the rack. When you hand one back, the cashier puts it on top, and the next customer gets that one. A buzzer is a piece of plastic with a number on it. It knows nothing about sandwiches.

What you ordered goes on a slip, which the cashier clips to the kitchen rail. The kitchen keeps the rail. The [counter](Sources/02/Deli.swift) keeps only the rack and the to-go window.

```swift
struct Bag: Hashable, Sendable, FormalCollectionElement {
    let number: Buzzer
    let ordered: MenuItem
    let contents: MenuItem
}

private(set) var rack: [Buzzer] = [.one, .two, .three]
private(set) var toGoWindow: Set<Bag> = []
```

A bag in the window has its slip stapled on: the number, and what was ordered. Inside is what the cook actually made. The window is a `Set` because the bags in it are in no order. You find yours by its number.

The number on a slip says whose bag it is. It doesn’t say whose turn it is. Because the rack is a stack, after a few pickups the rail might read 3, 1, 2. The only order is the order of the slips on the rail.

Here is the deli while you are on the phone.

| | |
|---|---|
| Rack | 3 |
| Rail | 2, grilled cheese |
| Window | bag 1: BLT ordered, BLT inside |

## Order

The bakery van has been bringing us fresh rolls all morning. We can take orders as long as there is a buzzer on the rack.

```swift
// The deli
@Action mutating func order(@In(\Self.menu) _ item: MenuItem) throws {
    try counter.order(item)
}

// The counter
@Action mutating func order(_ item: MenuItem) throws {
    try #when(!rack.isEmpty)
    let number = rack[0]
    rack.remove(at: 0)
    try $kitchen.send(.accept(number: number, item: item))
    outputs.buzzer(number: number)
}
```

`@In` tells the checker which [menu items](Sources/DeliMenu/Menu.swift) we can order. The cashier can give you your buzzer as soon as the order is in the kitchen's inbox.

Here is the kitchen’s side. It keeps the rail, the deli’s only record of orders. Nobody calls the cook. The cook is a process: it watches the rail, and when there is a slip, it gets to work.

```swift
@Action mutating func accept(number: Buzzer, item: MenuItem) throws {
    try #when(!rail.contains { slip in slip.number == number })
    rail.append(Slip(number: number, item: item))
}

@Process private static func cook() async throws {
    while true {
        try await prepare()
        try await call()
    }
}
```

The `#when` in `accept` is the kitchen’s one rule for the counter: never send a number that is still on the rail.

The cook has two jobs. Start on the oldest slip and, once the sandwich is ready, bag it with the slip stapled on and call the number.

```swift
@Step private mutating func prepare() throws {
    try #when(!rail.isEmpty)
    grill = .cooking(slip: rail[0])
}

@Step private mutating func call() {
    switch grill {
    case .cooking(let slip):
        rail = rail.filter { other in other.number != slip.number }
        outputs.ready(number: slip.number, ordered: slip.item, made: slip.item)
        grill = .empty
    case .empty: break
    }
}
```

The slip stays on the rail until the cook finishes it, and then the cook takes that slip down. More orders can come in while the bacon fries. That is why `firstInFirstOut` can compare the slip on the grill with the one at the front of the rail.

The kitchen never touches a buzzer. It only reads the number off the slip.

The two actors share [`MenuItem` and `Buzzer`](Sources/DeliMenu/Menu.swift). Sharing those types takes a [compiler plugin](Sources/MenuPlugin/Plugin.swift) and a [macro declaration](Sources/02/MenuModel.swift) in the target that uses it. The [example package](Package.swift) wires them together.

## Ready

The kitchen doesn’t know the counter exists. It calls the number into the room. The deli passes the call to the counter. That is the one line of wiring in the deli.

```swift
// The deli
@Outputs(of: \Self.$kitchen)
private mutating func kitchenSaid(_ call: Kitchen.Call) throws {
    switch call {
    case .ready(let number, let ordered, let made):
        try counter.bag(number: number, ordered: ordered, made: made)
    }
}

// The counter
@Action mutating func bag(number: Buzzer, ordered: MenuItem, made: MenuItem) {
    toGoWindow.insert(Bag(number: number, ordered: ordered, contents: made))
    outputs.ready(number: number)
}
```

The bag goes in the window and your buzzer goes off. The deli passes the counter’s outputs out to you unchanged.

We have the cook taking slips in order. Now let’s give you my grilled cheese.

In [this kitchen](Sources/02/MixedDeli.swift) the cook makes the filling from the newest slip on the rail, and staples on the slip from the grill.

```swift
let filling = rail[rail.count - 1].item
rail = rail.filter { other in other.number != slip.number }
outputs.ready(number: slip.number, ordered: slip.item, made: filling)
```

The right buzzer goes off. The slip on the grill was yours all along. Our first rule is satisfied.

Every bag in the window must hold what its slip says.

```swift
@Invariant var rightSandwich: Bool {
    toGoWindow.allSatisfy { bag in bag.contents == bag.ordered }
}
```

`claims:` picks the rule. `failing:` tells Swift Testing we expect the checker to break it.

```swift
let bad = try await #check(MixedDeli.self, configuration: .init(menu: [.blt, .grilledCheese]),
                           claims: \.rightSandwich, failing: \.rightSandwich)
```

```text
MixedDeli violated rightSandwich.
...
Reached with swaps
  Swapping blt, grilledCheese, reuben, hotDog, keeping prepare, call, Done: 68 states, one for each family of swapped states · 117 transitions · depth 8 · for rightSandwich
  Every claim above is unchanged by these swaps, so each result covers every state.
```

This time it takes [seven steps](Reports/02/mixed.txt), including the trip back from the kitchen.

```mermaid
sequenceDiagram
    participant T as Counter
    participant K as Kitchen inbox
    participant G as Kitchen
    T->>K: 1 · Order 1, BLT
    T->>K: 2 · Order 2, grilled cheese
    K->>G: 3 · Slip 1 on the rail
    K->>G: 4 · Slip 2 on the rail
    G->>G: 5 · Start slip 1
    G->>G: 6 · Bag 1 with the filling from slip 2
    G-->>T: 7 · Grilled cheese for 1
```

The trace ends with the bag in the window.

```text
  7. handle self.kitchenSaid (Chapter02/MixedDeli.swift:138:5) for kitchen.ready(number: one, ordered: blt, made: grilledCheese) → self → handle self.counterSaid (Chapter02/MixedDeli.swift:146:5) for counter.ready(number: one) → self: counter.self.toGoWindow: [] → [Bag(number: one, ordered: blt, contents: grilledCheese)], kitchen.outputs waiting: [ready(number: one, ordered: blt, made: grilledCheese)] → []
```

There is our opening lunch with one change. Buzzer 1 goes off. The slip on bag 1 says BLT. Inside is a grilled cheese.

The fix is one line. Make what the slip on the grill says.

```swift
outputs.ready(number: slip.number, ordered: slip.item, made: slip.item)
```

## Pickup

You are still on the phone. I hand over number 2. The cashier hands me bag 2 and puts my buzzer on top of the rack. Buzzer in, sandwich out.

```swift
// The deli
@Fair(.each) @Action mutating func pickup(_ number: Buzzer) throws {
    try counter.pickup(number)
}

// The counter
@Action mutating func pickup(_ number: Buzzer) throws {
    try #when(toGoWindow.contains { bag in bag.number == number })
    let bag = #choose(from: toGoWindow) { bag in bag.number == number }
    toGoWindow.remove(bag)
    rack.insert(number, at: 0)
    outputs.sandwich(item: bag.contents)
}
```

`#choose` picks the one bag in the window with your number on it. There is never more than one, because nobody else holds your buzzer.

The rack is a stack. [Hand back 2 and then 3](Sources/02/Service.swift), and the next two customers get 3 and then 2.

```text
Back: 2, then 3
Out: 3, then 2
```

Now try to collect your BLT too early, just after you order. `step` takes exactly one turn. You have the buzzer and the kitchen has not touched the slip.

```swift
try deli.step(.order(item: .blt))
let before = deli.snapshot
```

```swift
try deli.send(.pickup(number: .one))
```

```text
noMatchingSuccessor: toGoWindow.contains { bag in bag.number == number } does not hold
```

That is [what Swift threw](Reports/02/refusal.txt). It names the `#when` that failed. The test catches the error and compares the entire machine with the snapshot we took before you tried.

```swift
#expect(deli.snapshot == before)
```

Nothing changed. Once your bag is in the window, the same call succeeds. Try it a third time and it fails again, because the window is empty.

Now [run the two actors](Sources/02/Service.swift) through our opening lunch.

```swift
try await deli.send(.order(item: .blt))
try await deli.send(.order(item: .grilledCheese))
try await deli.settle()
try await deli.send(.pickup(number: .two))
let counter = try await deli.model.counter
#expect(counter.toGoWindow == [Counter.Bag(number: .one, ordered: .blt, contents: .blt)])
#expect(counter.rack == [.two, .three])
try await deli.send(.pickup(number: .one))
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

The cook called you first. I ate first. Your bag was still in the window when you came back.

You have seen this shape in your own code. A download manager works through a serial job queue. The buzzers are reusable request IDs. Finishing the work and letting the caller collect the result are two different moments. Give the ID to somebody else in between and they might get your file.

## What we owe you

Yesterday we waited for the whole line to empty. Now we can follow your buzzer. In [this version](Sources/02/PatientDeli.swift) we have taken the `@Fair(.each)` off `pickup`. You can stay on the phone as long as you like.

```swift
var holdingOne: Bool { !counter.rack.contains(.one) }

@LeadsTo(from: \Self.holdingOne) var lunchReady: Bool {
    counter.toGoWindow.contains { bag in bag.number == .one }
}

@AlwaysEventually var buzzerOneReturns: Bool { counter.rack.contains(.one) }
```

Read `@LeadsTo` as “whenever this is true, that must be true now or later.” Start the clock the moment the cashier hands you number 1. Will your bag ever be in the window?

The second claim takes us back to `@AlwaysEventually`. Pick any moment. Either number 1 is on the rack already, or somebody has to bring it back. Pick the moment just after you order, and that somebody is you.

Let’s [check them separately](Sources/02/VerifyCounterexamples.swift). Everybody orders BLTs.

```text
PatientDeli held: every checked claim holds.

Checked
  Claims: lunchReady held
```

```text
PatientDeli violated buzzerOneReturns.
...
  5. handle self.kitchenSaid (Chapter02/PatientDeli.swift:32:5) for kitchen.ready(number: one, ordered: blt, made: blt) → self → handle self.counterSaid (Chapter02/PatientDeli.swift:40:5) for counter.ready(number: one) → self: counter.self.toGoWindow: [] → [Bag(number: one, ordered: blt, contents: blt)], kitchen.outputs waiting: [ready(number: one, ordered: blt, made: blt)] → []  ← the cycle starts here
  6. the state stays: no field changed
  From state 5 on, nothing happens: the state stays as it is forever.
```

There is [your bag](Reports/02/prepared.txt), in the window. [You never came back](Reports/02/waiting.txt).

Now put `@Fair(.each)` back on `pickup`. We are assuming that once a customer’s bag is waiting and stays waiting, that customer comes back for it. The word `each` matters. Watching other people come and go tells us nothing about you.

When you hand back number 1 and the cashier gives it to me, the same promise applies to my lunch. We write it once in [the deli](Sources/02/Deli.swift), with one answer for each buzzer.

```swift
@AlwaysEventually var everyBuzzerComesBack: TotalMap<Buzzer, Bool> {
    TotalMap { number in counter.rack.contains(number) }
}
```

SwiftTLA checks it three times, once for each buzzer. Each buzzer has to come back. They never have to be on the rack at the same time.

The kitchen makes the same kind of promise about its rail, and it keeps the claim itself.

```swift
@AlwaysEventually var everySlipIsCalled: TotalMap<Buzzer, Bool> {
    TotalMap { number in !rail.contains { slip in slip.number == number } }
}
```

## Three buzzers, two fillings

We’ll [check the whole deli](Sources/02/VerifyBuzzers.swift) with all three buzzers. Everyone can choose between your BLT and my grilled cheese.

```swift
let report = try await #check(Deli.self, configuration: .init(menu: [.blt, .grilledCheese]))
```

```text
Deli held: every checked claim holds.

Checked
  Claims: NoQueueOverfill held, NoUnacceptedMessage held, allBusy reached, bothReady reached, everyBuzzerComesBack held, kitchen.everySlipIsCalled held, kitchen.firstInFirstOut held, noBuzzerTwice held, rightSandwich held
  Left out: none
  Constraints: none
  Fairness: weak deliver_kitchen_outputs, weak deliver_self__send_kitchen, weak self.pickup(1), weak self.pickup(2), weak self.pickup(3), weak kitchen.prepare or call
  State limit: 1000000
...
Reached
  Distinct states: 1694
  Transitions: 4248
  Depth: 26
```

In the [three-buzzer run](Reports/02/whole.txt), `allBusy reached` gives us a moment when every buzzer is out. `bothReady reached` gives us one where our two bags wait in the window together. Every bag holds what its slip says, no buzzer is on the rack twice, and on every fair run each slip is called and each buzzer comes back.

That is every order in which three customers, a counter and a kitchen can take their turns, for two fillings. No run of real actors could cover that much.

Now put the Reuben and the hot dog back on the menu. Three people can order 64 different combinations of sandwiches. We [tried them all](Reports/02/deli.txt) on the plain machine. Each time we took all three orders, made all three sandwiches and let everyone pick up in reverse order.

```text
Three orders, four fillings: 64 combinations
```

That test covers every choice of lunch, in one order of events. The two-filling check covers every order of events, for two choices of lunch. Neither one covers both. Be clear with yourself about which one you ran.

## Customer six

For the [lunch rush](Sources/02/LunchRush.swift) we put all three buzzers out and kept the full menu. We took 150 orders in groups of three. The customers always came up in the order 2, 3, 1. Because the rack is a stack, the next group got their buzzers in the opposite order: 4, 1, 3, 5, 2. We checked every sandwich against the order for that buzzer.

```text
Outputs: 450
Rack: [1, 3, 2]
```

That is [three outputs per customer](Reports/02/rush.txt). When the fourth customer walks in, the counter hands over a buzzer that someone has already used. Yesterday we would have needed a number the checker had never seen. Today the rack is always some order of the same three buzzers. Once the kitchen is quiet and every buzzer is back, the deli is in a state the checker has already seen, and SwiftTLA already knows everything that can happen next.

The bakery van has kept up with us all day. The corned beef is another matter.

[Chapter 3 · Sorry, We’re Out of Reubens](03%20-%20Sorry%2C%20We%E2%80%99re%20Out%20of%20Reubens.md)

---

[Swift files](Sources/02/) · [Checker reports and test output](Reports/02/) · [Shared menu](Sources/DeliMenu/Menu.swift) · [Run the examples](01%20-%20The%20Infinite%20Deli.md#run-the-examples)
