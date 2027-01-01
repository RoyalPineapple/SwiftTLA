# Chapter 3 · Sorry, We’re Out of Reubens

Your buzzer goes off. You trade it for a Reuben and step outside.

I walk up to the counter and ask for a Reuben. The cashier looks at the board behind the counter. Nothing on it says we’re out. I get the buzzer you just handed back.

The person still waiting ordered a Reuben too. There were two portions of corned beef.

## The walk-in

Only the kitchen knows what is in the walk-in. The cashier never goes back there. When the kitchen runs out of something, it calls “86 the Reuben,” and the cashier writes it on the board. Then the kitchen phones the van.

Here is the [kitchen](Sources/03/StaleDeli.swift) from yesterday, with a stock count and a phone.

```swift
/// Portions in a full bin.
static let fullBin = 2

/// Portions in the walk-in, less the ones promised to slips. Only the kitchen knows these.
private(set) var onHand: TotalMap<MenuItem, Int> = TotalMap(repeating: Self.fullBin)
/// The kitchen has phoned the van and is waiting for it. The kitchen keeps its own note because it
/// cannot read the van's state across the link, and the van refuses a second call.
private(set) var vanCalled = false

@Linked var van = Van()

@Action mutating func accept(number: Buzzer, item: MenuItem) throws {
    try #when(!rail.contains { slip in slip.number == number })
    onHand[item] -= 1
    rail.append(Slip(number: number, item: item))
    if onHand[item] == 0 && !vanCalled {
        vanCalled = true
        try $van.send(.call)
    }
    if onHand[item] == 0 {
        outputs.offMenu(item: item)
    }
}
```

Only the kitchen holds a link to the van. Nobody tells the van how many stops it has before ours. It serves its other customers, one or two of them, and then it comes to us.

```swift
/// The van. Only the kitchen calls it. It has other customers on its route, and it gets to us after one or two of them.
@TLAModel
struct Van {
    @Outputs
    enum Output: Hashable, Sendable {
        case arrived
    }

    private(set) var called = false
    /// Customers the van has served since the kitchen called.
    private(set) var stopsMade = 0

    @Action mutating func call() throws {
        try #when(!called)
        called = true
        stopsMade = 0
    }

    @Process private static func route() async throws {
        while true {
            try await serveAnother()
        }
    }

    @Step private mutating func serveAnother() throws {
        try #when(called && stopsMade < 2)
        stopsMade += 1
    }

    @Process private static func drive() async throws {
        while true {
            try await arrive()
        }
    }

    @Step private mutating func arrive() throws {
        try #when(called && stopsMade >= 1)
        called = false
        outputs.arrived()
    }
}
```

When the van unloads, every bin goes back to two, and the kitchen tells the counter the whole menu is back.

The counter hears three things from the kitchen: an order is ready, something is off the menu, or everything is back on. The deli passes each one to the counter. That is all the counter knows about stock.

```swift
// The deli
@Outputs(of: \Self.$kitchen)
private mutating func kitchenSaid(_ call: StaleKitchen.Call) {
    switch call {
    case .ready(let number, let ordered, let made):
        counter.bag(number: number, ordered: ordered, made: made)
    case .offMenu(let item):
        counter.offTheMenu(item)
    case .fullMenu:
        counter.backOnTheMenu()
    }
}

// The counter
/// The board: what the kitchen last said is off the menu.
private(set) var offMenu: Set<MenuItem> = []

@Action mutating func order(_ item: MenuItem) throws {
    try #when(!rack.isEmpty)
    if offMenu.contains(item) {
        outputs.eightySixed(item: item)
    } else {
        let number = rack[0]
        rack.remove(at: 0)
        try $kitchen.send(.accept(number: number, item: item))
        outputs.buzzer(number: number)
    }
}
```

That is the [whole deli](Sources/03/StaleDeli.swift). It looks careful. The counter checks the board before it sells.

## Check, then act

The kitchen’s rule is simple. Never promise a portion that is not in the walk-in. A bin holds two. The portions not yet promised, plus the slips on the rail that have claimed one, can never come to more than that.

```swift
@Invariant var neverOversold: Bool {
    MenuItem.allCases.allSatisfy { item in
        onHand[item] >= 0 && onHand[item] + rail.filter { slip in slip.item == item }.count <= Self.fullBin
    }
}
```

[Check it](Sources/03/VerifyCounterexamples.swift) with Reubens on the menu.

```swift
failure = try await #check(StaleDeli.self, configuration: .init(menu: [.reuben]))
```

```text
StaleDeli violated kitchen.neverOversold.
...
Reached
  Distinct states: 32
  Transitions: 48
  Depth: 8
```

Here is [the trace](Reports/03/stale.txt), told as a lunch. The walk-in holds two Reubens.

1. You order a Reuben and get buzzer 1. The board is empty.
2. The next person orders a Reuben and gets buzzer 2.
3. I order a Reuben and get buzzer 3. The board is still empty.
4. The kitchen takes slip 1. One Reuben is left.
5. The kitchen takes slip 2. That was the last Reuben. The kitchen calls “86 the Reuben” and phones the van. The call has not reached the counter yet, and it doesn’t matter: I already have my buzzer.
6. The van gets the call. That frees the one place in its inbox, which the kitchen needs before it can take another slip.
7. The kitchen takes my slip. There is nothing left to make it with.

```text
  6. deliver to kitchen.van.call (Chapter03/Deli.swift:17:5): kitchen.van.called: false → true, kitchen.van.inputs waiting: [call] → []
  7. deliver to kitchen.accept(number: three, item: reuben) (Chapter03/StaleDeli.swift:42:5): kitchen.inputs waiting: [accept(number: three, item: reuben)] → [], kitchen.self.onHand: [blt: 2, grilledCheese: 2, reuben: 0, hotDog: 2] → [blt: 2, grilledCheese: 2, reuben: -1, hotDog: 2], kitchen.self.rail: [Slip(number: one, item: reuben), Slip(number: two, item: reuben)] → [Slip(number: one, item: reuben), Slip(number: two, item: reuben), Slip(number: three, item: reuben)]
```

The board was right when the cashier read it. It was wrong by the time it mattered.

You have written this bug. In Swift it looks like this.

```swift
if await kitchen.isAvailable(.reuben) {
    await kitchen.take(.reuben)
}
```

Each line is safe on its own. The actor protects the kitchen from data races. But every `await` is a point where other work can run. Between the check and the act, another call can come in and take the last portion. Swift’s documentation calls this *actor reentrancy*. Actors stop data races, not race conditions.

## Ask first

The fix is to stop guessing. The counter asks the kitchen and waits for the answer before it hands you a buzzer. The [kitchen](Sources/03/Deli.swift) checks the walk-in against the slips already on the rail, and takes the portion or 86es it, in one action. Nothing can come in between.

```swift
@Action mutating func accept(number: Buzzer, item: MenuItem) throws {
    try #when(!rail.contains { slip in slip.number == number })
    if onHand[item] > 0 {
        onHand[item] -= 1
        rail.append(Slip(number: number, item: item))
        if onHand[item] == 0 && !vanCalled {
            vanCalled = true
            try $van.send(.call)
        }
        outputs.taken(number: number)
    } else {
        outputs.eightySixed(number: number, item: item)
    }
}
```

The counter takes a buzzer off the rack while it waits, so two orders can’t be promised the same buzzer. The buzzer stays behind the counter until the kitchen answers.

```swift
/// The buzzer stays behind the counter until the kitchen answers.
@Action mutating func order(_ item: MenuItem) throws {
    try #when(!rack.isEmpty)
    let number = rack[0]
    rack.remove(at: 0)
    try $kitchen.send(.accept(number: number, item: item))
}

@Action mutating func kitchenTook(_ number: Buzzer) {
    outputs.buzzer(number: number)
}

/// The buzzer goes back on top of the rack. You never held it.
@Action mutating func kitchenRefused(_ number: Buzzer, item: MenuItem) {
    rack.insert(number, at: 0)
    outputs.eightySixed(item: item)
}
```

The deli passes each answer from the kitchen to the counter.

```swift
@Outputs(of: \Self.$kitchen)
private mutating func kitchenSaid(_ call: Kitchen.Call) {
    switch call {
    case .taken(let number):
        counter.kitchenTook(number)
    case .eightySixed(let number, let item):
        counter.kitchenRefused(number, item: item)
    case .ready(let number, let ordered, let made):
        counter.bag(number: number, ordered: ordered, made: made)
    }
}
```

There is no board any more. The counter has nothing to read that could go stale, and it still knows nothing about the walk-in or the van.

Here is the whole deli as a drawing. Solid arrows are things someone does. Dotted arrows are messages that come back later.

```mermaid
flowchart LR
    You(["Customer"])
    subgraph Deli["Deli (no state of its own)"]
        direction LR
        subgraph Counter["Counter"]
            Rack[("rack of buzzers<br/>last back, first out")]
            Window[("to-go window<br/>bags, slip stapled on")]
        end
        subgraph Kitchen["Kitchen (linked)"]
            Rail[("order rail<br/>oldest first")]
            Grill["grill"]
            Stock[("walk-in<br/>2 portions of each filling")]
        end
    end
    subgraph Van["Van (linked to the kitchen)"]
        Route["serves 1 or 2<br/>other customers first"]
    end

    You -- "order(item)" --> Counter
    Counter -- "accept(number, item)" --> Kitchen
    Kitchen -. "taken(number)" .-> Counter
    Kitchen -. "eightySixed(number, item)" .-> Counter
    Counter -. "buzzer, or 86" .-> You
    Rail --> Grill
    Kitchen -. "ready(number, ordered, made)" .-> Window
    Window -. "buzz" .-> You
    You -- "pickup(buzzer)" --> Window
    Window -. "sandwich" .-> You
    Kitchen -- "call, when a bin hits 0" --> Van
    Van -. "arrived: every bin back to 2" .-> Stock
```

And here is one Reuben, start to finish.

```mermaid
sequenceDiagram
    actor You as Customer
    participant C as Counter
    participant K as Kitchen
    participant V as Van
    You->>C: order(.reuben)
    Note over C: takes the top buzzer off the rack
    C->>K: accept(number: 1, item: .reuben)
    alt a portion is left that no slip has claimed
        Note over K: one fewer portion, slip 1 goes on the rail
        opt that was the last one
            K->>V: call
        end
        K-->>C: taken(number: 1)
        C-->>You: buzzer 1
    else none left
        K-->>C: eightySixed(number: 1, item: .reuben)
        Note over C: buzzer 1 goes back on top of the rack
        C-->>You: 86 on the Reuben
    end
    Note over K: the grill cooks the oldest slip on the rail
    K-->>C: ready(number: 1, ordered: .reuben, made: .reuben)
    Note over C: the bag goes in the to-go window
    C-->>You: buzz 1
    You->>C: pickup(1)
    Note over C: buzzer in, sandwich out, buzzer on top of the rack
    C-->>You: a Reuben
    Note over V: one or two other stops first
    V-->>K: arrived
    Note over K: every bin back to 2
```

Now [run the lunch on the deli’s actor](Sources/03/Service.swift), a hundred times. Two people order Reubens and pick them up, and then I ask for a third. Here is [the tally](Reports/03/service.txt).

```text
Third Reuben: 86ed 92 times, van got there first 8 times
```

The third Reuben is a race. The van fills each bin back to two, and a Reuben on a slip that hasn’t been cooked is still in the bin. If the van pulls up while both slips are on the rail, the bin is already full, and the van has nothing to add. If the grill finishes both first, the van fills an empty bin.

Both answers happen, and the run picks one. A test that expected either answer would pass on some days and fail on others. The checker doesn’t pick. It tries both, in every order.

## Every order of events

[Check the whole deli](Sources/03/VerifyDeli.swift): the counter, the kitchen, the cook and the van, with three buzzers, two portions in each bin, a van that comes after one or two stops, and nothing but Reubens on the menu. That is what this check covers. With a second filling there are too many states for it to finish today, so the wrong sandwich stays a Chapter 2 check, where two fillings find it in seven steps.

```swift
let report = try await #check(Deli.self, configuration: .init(menu: [.reuben]))
```

```text
Deli held: every checked claim holds.

Checked
  Claims: NoQueueOverfill held, NoStuckMailbox held, NoUnacceptedMessage held, everyBuzzerComesBack held, kitchen.NoQueueOverfill held, kitchen.NoStuckMailbox held, kitchen.NoUnacceptedMessage held, kitchen.everySlipIsCalled held, kitchen.firstInFirstOut held, kitchen.neverOversold held, noBuzzerTwice held, rightSandwich held
  Left out: none
...
Reached
  Distinct states: 14744
  Transitions: 42803
  Depth: 44
```

“Sorry, we’re out of Reubens” is a perfectly good answer to “Can I have a Reuben?”

It’s a lousy answer to “Where’s the Reuben I paid for?”

---

[Swift files](Sources/03/) · [Checker reports and test output](Reports/03/) · [Run the examples](01%20-%20The%20Infinite%20Deli.md#run-the-examples)
