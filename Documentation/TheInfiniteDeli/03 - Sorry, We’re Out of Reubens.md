# Chapter 3 · Sorry, We’re Out of Reubens

Your buzzer goes off. You trade it for a Reuben and step outside.

I walk up to the till. “Any Reubens left?”

The cashier looks at the board behind the counter. “One.”

The man beside me hears that too. We both order a Reuben. We both get a buzzer.

There was one portion of corned beef.

## The stockroom

Yesterday the deli had two actors, the till and the kitchen. Today it has three. The [inventory](Sources/03/StaleTill.swift) keeps count of the fillings. The van that restocks it is a process, like the cook. Nobody calls the van. When something runs out, it comes.

```swift
@TLAModel(outputs: Notice.self)
struct StaleInventory {
    private(set) var onHand: TotalMap<MenuItem, Int> = TotalMap(repeating: 1)

    @Action mutating func take(number: Buzzer, item: MenuItem) {
        onHand[item] -= 1
        outputs.taken(number: number, item: item)
        if onHand[item] == 0 {
            outputs.ranOut(item: item)
        }
    }

    @Process private static func van() async throws {
        while true {
            try await restock()
        }
    }

    @Step private mutating func restock() throws {
        try #when(MenuItem.allCases.contains { item in onHand[item] == 0 })
        onHand = TotalMap(repeating: 1)
        outputs.restocked()
    }
}
```

The van brings one portion of each filling. When the last portion of something is used, the inventory tells the till. The till writes it on the board.

```swift
/// What the inventory last told us has run out.
private(set) var soldOut: Set<MenuItem> = []

@Outputs(of: \Self.$inventory)
private mutating func hear(_ notice: Notice) throws {
    switch notice {
    case .taken(let number, let item):
        try $kitchen.send(.accept(number: number, item: item))
    case .ranOut(let item):
        soldOut.insert(item)
    case .restocked:
        soldOut = []
    }
}
```

The cashier reads the board before taking an order.

```swift
@Action mutating func order(@In(\Self.menu) _ item: MenuItem) throws {
    try #when(!rack.isEmpty)
    if soldOut.contains(item) {
        outputs.soldOut(item: item)
    } else {
        let number = rack[0]
        rack.remove(at: 0)
        buzzers[number] = .out(ordered: item)
        try $inventory.send(.take(number: number, item: item))
        outputs.buzzer(number: number)
    }
}
```

That is the [whole till](Sources/03/StaleTill.swift). It looks careful. It checks before it sells.

## Check, then act

The rule for the stockroom is simple. We never sell a portion we don’t have.

```swift
@Invariant var neverOversold: Bool {
    MenuItem.allCases.allSatisfy { item in onHand[item] >= 0 }
}
```

[Check it](Sources/03/VerifyCounterexamples.swift) with Reubens on the menu.

```swift
failure = try await #check(StaleTill.self, configuration: .init(menu: [.reuben]))
```

```text
StaleTill violated inventory.neverOversold.
...
Reached
  Distinct states: 11
  Transitions: 12
  Depth: 5
```

[Four steps](Reports/03/stale.txt). Here are the messages, without the state.

```text
  1. self.order(item: reuben) (Chapter03/StaleTill.swift:69:5)
     queued self.take(number: one, item: reuben) → inventory
  2. self.order(item: reuben) (Chapter03/StaleTill.swift:69:5)
     queued self.take(number: two, item: reuben) → inventory
  3. deliver to inventory.take (Chapter03/StaleTill.swift:16:5)
     delivered self.take(number: one, item: reuben) → inventory
     queued inventory.taken(number: one, item: reuben) → self
     queued inventory.ranOut(item: reuben) → self
  4. deliver to inventory.take (Chapter03/StaleTill.swift:16:5)
     delivered self.take(number: two, item: reuben) → inventory
     queued inventory.taken(number: two, item: reuben) → self
```

After step 4 the inventory has −1 Reubens.

I order. The man beside me orders. The board still says nothing about Reubens, because the inventory hasn’t heard about either order yet. By the time the inventory says “out”, the till has sold the same portion twice.

The board was right when the cashier read it. It was wrong by the time it mattered.

You have written this bug. In Swift it looks like this.

```swift
if await inventory.isAvailable(.reuben) {
    await inventory.take(.reuben)
}
```

Each line is safe on its own. The actor protects `inventory` from data races. But every `await` is a point where other work can run. Between the check and the act, another call can come in and take the last portion. Swift’s documentation calls this *actor reentrancy*. Actors stop data races, not race conditions.

## Ask first

The fix is to stop guessing. The till asks the inventory and waits for the answer before it gives you a buzzer.

```swift
@TLAModel(outputs: Stock.self)
struct Inventory {
    private(set) var onHand: TotalMap<MenuItem, Int> = TotalMap(repeating: 1)

    @Action mutating func reserve(number: Buzzer, item: MenuItem) {
        if onHand[item] > 0 {
            onHand[item] -= 1
            outputs.reserved(number: number, item: item)
        } else {
            outputs.soldOut(number: number, item: item)
        }
    }
}
```

The check and the change now happen in one action, inside one actor. Nothing can come in between.

The till takes a buzzer off the rack while it waits, so two orders can’t be promised the same buzzer. The buzzer stays behind the counter until the inventory answers.

```swift
enum BuzzerState: Hashable, Sendable {
    case onRack
    case asking(item: MenuItem)
    case out(ordered: MenuItem)
}

@Action mutating func order(@In(\Self.menu) _ item: MenuItem) throws {
    try #when(!rack.isEmpty)
    let number = rack[0]
    rack.remove(at: 0)
    buzzers[number] = .asking(item: item)
    try $inventory.send(.reserve(number: number, item: item))
}

@Outputs(of: \Self.$inventory)
private mutating func answer(_ stock: Stock) throws {
    switch stock {
    case .reserved(let number, let item):
        buzzers[number] = .out(ordered: item)
        try $kitchen.send(.accept(number: number, item: item))
        outputs.buzzer(number: number)
    case .soldOut(let number, let item):
        buzzers[number] = .onRack
        rack.insert(number, at: 0)
        outputs.soldOut(item: item)
    }
}
```

If the answer is no, the buzzer goes back on top of the rack and you hear “sorry”. You never held it.

There is no board any more. The till has nothing to read that could go stale.

[Two of us order the last Reuben](Sources/03/Service.swift) from the real actors, a hundred times. Here is [the tally](Reports/03/service.txt).

```text
Second Reuben: sorry 46 times, van got there first 54 times
```

Sometimes the van pulls up between my order and his, and we both eat. Sometimes he hears “sorry”. In none of the hundred runs did two people get a buzzer for one portion. A hundred runs is still only a hundred runs.

## Every order of events

[Check the whole deli](Sources/03/VerifyInventory.swift): the till, the kitchen, the inventory and the van, with five buzzers and nothing but Reubens on the menu.

```swift
let report = try await #check(Till.self, configuration: .init(menu: [.reuben]))
```

```text
Till held: every checked claim holds.

Checked
  Claims: NoQueueOverfill held, NoUnacceptedMessage held, everyBuzzerComesBack held, inventory.neverOversold held, kitchen.firstInFirstOut held, rackIsTheFreeBuzzers held, rightSandwich held
...
Reached
  Distinct states: 314482
  Transitions: 1156131
  Depth: 58
```

In [every order of events](Reports/03/combined.txt) the inventory never goes below zero. Every sandwich in the window is what its buzzer ordered. Every buzzer comes back, including the ones that went back on the rack after a “sorry”.

That is three actors and a van, checked together. Put BLTs back on the menu and the check passes a million states before it finishes. We haven’t checked that one.

“Sorry, we’re out of Reubens” is a perfectly good answer to “Can I have a Reuben?”

It’s a lousy answer to “Where’s the Reuben I paid for?”

---

[Swift files](Sources/03/) · [Checker reports and test output](Reports/03/) · [Run the examples](01%20-%20The%20Infinite%20Deli.md#run-the-examples)
