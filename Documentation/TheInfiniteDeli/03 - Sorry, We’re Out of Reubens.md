# Chapter 3 · Sorry, We’re Out of Reubens

Your buzzer goes off. You trade it for a Reuben and I step up to the till.

“Any Reubens left?”

The cashier checks. “Four.”

I pay. The cashier hands me the buzzer you just brought back. I’ve got number 1. The four people beside me have 2, 3, 4 and 5. All five of us are waiting for a Reuben.

## Five of each

The bread delivery arrived. We’ve only got enough corned beef for five Reubens, though. We can make five of each of the other sandwiches too. We’ll count whole portions for each [menu item](Sources/03/Menu.swift), so making a BLT won’t use up anything we need for a Reuben.

```swift
private(set) var onHand: TotalMap<MenuItem, Int> = TotalMap(repeating: 5)
private(set) var paid: TotalMap<MenuItem, Int> = TotalMap(repeating: 0)
```

Every sandwich on the menu gets a count. With `TotalMap`, `onHand[.reuben]` is an `Int`, even when we’re out of Reubens. We start with five portions of each sandwich and zero sales.

Remember the 150 rolls? We subtracted the number of people waiting from the number of sandwiches in the kitchen. Just before I paid today, the cook had made one sandwich and four people were waiting. That left nineteen portions in the kitchen and fifteen sandwiches for sale.

How many of those fifteen were Reubens?

Yesterday we followed messages between two machines. Today we’re checking the stock book they share. We’ll put the book, the buzzers and the kitchen rail in [one machine](Sources/03/Before.swift). The till can add an order in one step, `pay`. The cook can fill one in another, `prepare`. SwiftTLA can try either step whenever both are possible.

## Can I have a Reuben?

The till reads `onHand` when I order. The kitchen takes one off when the cook makes a sandwich. Here’s the mistake the cashier made this morning, in Swift.

```swift
@Action mutating func pay(_ item: MenuItem) throws {
    try #when(!rack.isEmpty)
    if onHand[item] > 0 {
        paid[item] += 1
        let number = rack[0]
        rack.remove(at: 0)
        let buzzer = Buzzer(number: number, item: item)
        buzzers.append(buzzer)
        tickets.append(Ticket(number: number, item: item))
        outputs.buzzer(value: buzzer)
    } else {
        outputs.soldOut(item: item)
    }
}
```

When the rack is empty, the till has to wait. When there’s a buzzer available but no Reubens left, the till can say `soldOut`. I keep my money, the buzzer stays on the rack and the cook never gets a ticket.

## Number 1, please

The cook takes the oldest ticket, uses one portion and calls the number on the ticket. We’ll do the pickup in that same step.

```swift
@Fair @Action mutating func prepare() throws {
    try #when(!tickets.isEmpty)
    let ticket = tickets[0]
    try #when(onHand[ticket.item] > 0)
    onHand[ticket.item] -= 1
    tickets.remove(at: 0)
    let lunch = Sandwich(number: ticket.number, item: ticket.item)
    outputs.call(number: ticket.number, sandwich: lunch)
    if buzzers[0].number == ticket.number && lunch.number == ticket.number && buzzers[0].item == lunch.item {
        buzzers.remove(at: 0)
        rack.append(ticket.number)
    } else {
        unclaimed.append(lunch)
    }
}
```

The person who paid first is holding `buzzers[0]`. If the cook calls their number and the sandwich matches their order, they trade the buzzer for lunch. Otherwise the sandwich sits unclaimed.

Remember who called `serve()` in our first test? We did. Here too, somebody outside the machine has to call `prepare()`. We give that job to the kitchen. The `@Fair` tells SwiftTLA what we’re assuming about the cook. If they stay able to take the next ticket, eventually they will.

Now look at the second `#when`. Can the cook get stuck with a ticket for a sandwich we can’t make?

## Six sales, five buzzers

To reproduce this morning in a test, we’d have to pick the orders and decide when to send the cook to the grill. What if all we know is that we can make five Reubens?

```swift
@Invariant var enoughReubens: Bool { paid[.reuben] <= 5 }
```

There’s no mention of a cook, a queue or a buzzer in that rule. Can SwiftTLA find a way to sell six?

```swift
let report = try await #check(UnreservedDeli.self, claims: \.enoughReubens, failing: \.enoughReubens)
```

```text
UnreservedDeli violated enoughReubens.
...
Reached
  Distinct states: 10654
  Transitions: 19117
  Depth: 8
```

The [checker found our morning](Reports/03/before.txt) in seven steps. Five people order Reubens. The cook makes yours. You return buzzer 1. The cashier hands it to me for the sixth Reuben.

We’ll [run those steps](Sources/03/Service.swift) and let the cook keep going. The last three columns count portions **on hand**, payments **taken** and people **waiting**.

```text
Buzzer 1  reuben   5   1   1
...
Buzzer 5  reuben   5   5   5
Called  1  reuben   4   5   4
Buzzer 1  reuben   4   6   5
Called  2  reuben   3   6   4
Called  3  reuben   2   6   3
Called  4  reuben   1   6   2
Called  5  reuben   0   6   1
Kitchen can prepare the next ticket: false
```

After [sandwich 5](Reports/03/stuck.txt) the kitchen has used its last portion. The till has taken six payments and one person is still waiting. I’m still holding buzzer 1. You can give the kitchen all afternoon. It can’t make my sandwich.

## Put one aside for me

The cashier counted correctly. There really were four portions left. Play [the same morning twice](Sources/03/Service.swift). You order the first Reuben both times. We change only [what the next four people order](Reports/03/four.txt).

| Just before I order | Four Reuben tickets | Four BLT tickets |
|---|---:|---:|
| Reuben portions on hand | 4 | 4 |
| People waiting | 4 | 4 |
| Reubens we owe them | 4 | 0 |
| Reubens we can sell | 0 | 4 |

With 150 identical sandwiches we could subtract everyone in line. Today we have to subtract the people waiting *for a Reuben*. We’ll keep a running count for each sandwich in `reserved`.

```swift
private(set) var reserved: TotalMap<MenuItem, Int> = TotalMap(repeating: 0)

func available(_ item: MenuItem) -> Int {
    onHand[item] - reserved[item]
}
```

Checking the stock and reserving a portion happen in one `pay` action. The action is *atomic*. No other order can slip in between those two lines. The cook can take as long as they like to make the sandwich.

```diff
@@ pay @@
     try #when(!rack.isEmpty)
-    if onHand[item] > 0 {
+    if available(item) > 0 {
+        reserved[item] += 1
         paid[item] += 1
@@ prepare @@
     onHand[ticket.item] -= 1
+    reserved[ticket.item] -= 1
     tickets.remove(at: 0)
```

When the cook makes yours, `onHand` and `reserved` both go down by one. That leaves `available` exactly where it was. You brought back a buzzer. You didn’t bring back a Reuben.

## Same morning, same six orders

The [till and kitchen](Sources/03/Service.swift) are Swift actors. Both send actions to the same [deli](Sources/03/Deli.swift). We’ll log the stock after each step and run the seven moves from the failing trace again. [`label`](Sources/03/Service.swift) formats the buzzer or sandwich on each line.

```swift
let rows = OSAllocatedUnfairLock(initialState: [String]())
let deli = try await Deli.Machine.Actor { output, state, _ in
    let hand = state.onHand[.reuben]
    let held = state.reserved[.reuben]
    let free = hand - held
    rows.withLock { $0.append("\(label(output))   \(hand)   \(held)   \(free)") }
}
let till = Till(deli)
let kitchen = Kitchen(deli)
for _ in 1...5 { try await till.pay(.reuben) }
try await kitchen.prepare()
try await till.pay(.reuben)
```

This time the [test](Reports/03/service.txt) prints the Reubens **on hand**, **reserved** and **available**. Watch the last column when the cook hands yours over.

```text
Buzzer 1  reuben   5   1   4
Buzzer 2  reuben   5   2   3
Buzzer 3  reuben   5   3   2
Buzzer 4  reuben   5   4   1
Buzzer 5  reuben   5   5   0
Called  1  reuben   4   4   0
Sold out   reuben   4   4   0
```

“Sorry, we’re out of Reubens.”

“Can I get a BLT?”

Buzzer 1 is still on the rack. Now the cashier can give it to me. We’ll keep watching the Reuben counts as the cook works through the queue.

```swift
try await till.pay(.blt)
for _ in 1...5 { try await kitchen.prepare() }
```

```text
Buzzer 1  blt   4   4   0
Called  2  reuben   3   3   0
Called  3  reuben   2   2   0
Called  4  reuben   1   1   0
Called  5  reuben   0   0   0
Called  1  blt   0   0   0
```

There goes number 1 again, after numbers 2, 3, 4 and 5. This time it’s my BLT.

## What about the rest of the menu?

What if the cook makes three sandwiches before I get to the till? What if everyone orders something different?

Change `.reuben` to `.blt` and we’ve got the rule for BLTs. We can do the whole menu in one line of Swift. While we’re here, let’s check that the kitchen can cover every reservation.

```swift
@Invariant var neverOversell: Bool {
    MenuItem.allCases.allSatisfy { item in paid[item] <= 5 }
}

@Invariant var enoughOnHand: Bool {
    MenuItem.allCases.allSatisfy { item in reserved[item] <= onHand[item] }
}
```

There are two different kinds of “every” here. `allSatisfy` checks every sandwich on the menu in the state we’re looking at. `@Invariant` asks SwiftTLA to check that same expression in every state the deli can reach.

## Does everyone who pays get what they ordered?

Suppose the cook hands me a hot dog instead of my BLT. The stock counts could still be perfect. I keep my buzzer and the hot dog goes unclaimed. But what if the cook never hands me anything at all?

```swift
@Invariant var rightSandwich: Bool { unclaimed.isEmpty && tickets.count == buzzers.count }
@AlwaysEventually var everyoneEats: Bool { buzzers.isEmpty }
```

`rightSandwich` catches the hot dog. `everyoneEats` catches the wait. Pick any moment when I’m holding a buzzer. From there, `@AlwaysEventually` says we must get back to a moment when nobody is holding a buzzer. Mine only goes back when the kitchen hands over a sandwich with my number and my order.

We’re back to the customer’s view of the empty line. Yesterday somebody could always take my place. Today the till can take at most twenty payments. After the last one, the cook can work through the remaining tickets.

## Sorry, we’re out of everything

There’s still a way to keep all those promises. Turn everyone away. Change one number at the till.

```diff
-    if available(item) > 0 {
+    if available(item) > 5 {
```

With only five of each sandwich, we never make a sale. We can’t oversell, nobody gets the wrong sandwich and the line is always empty.

In Chapter 1, the deli *could* serve everyone and left me waiting anyway. Now we’ve promised to serve everyone who pays and forgotten to ask if we can sell lunch. Let’s ask for one day when we sell all twenty sandwiches and hand over every one.

```swift
@Reachable var twentyServed: Bool {
    buzzers.isEmpty && MenuItem.allCases.allSatisfy { item in paid[item] == 5 }
}
```

Here’s the [report](Reports/03/refused.txt) with the till still refusing every order.

```text
Deli held: every checked claim holds.

Checked
  Claims: enoughOnHand held, enoughReubens held, everyoneEats held, neverOversell held, rightSandwich held, twentyServed not reached
...
```

Read that last result. **`twentyServed not reached`**. SwiftTLA reports whether it found a way to reach a state separately from whether the other promises held. If we want the test to fail when the deli can’t sell lunch, we need to say so.

```swift
let report = try await #check(Deli.self, maximumStates: 1_600_000)
#expect(report.claims["twentyServed"] == .reached)
```

```text
Expectation failed: report.claims["twentyServed"] == .reached
```

Now [the test fails](Reports/03/expectation.txt). Put `> 0` back and run the [combined check](Sources/03/CheckAllOrders.swift) again. We start with five portions of each sandwich and room for five open tickets. SwiftTLA tries every menu choice and every allowed ordering of `pay` and `prepare` on the [same deli](Sources/03/Deli.swift).[^test]

```text
Deli held: every checked claim holds.

Checked
  Claims: enoughOnHand held, enoughReubens held, everyoneEats held, neverOversell held, rightSandwich held, twentyServed reached
  Left out: none
  Constraints: none
  Fairness: weak prepare
  State limit: 1600000

Reached
  Distinct states: 1554649
  Transitions: 5867644
  Depth: 42
```

`twentyServed reached` gives us one way to sell all twenty. The [full report](Reports/03/combined.txt) starts that day with five orders for BLTs. The cook makes the first one, and the till gives number 1 to somebody who wants a grilled cheese.

What about my BLT? On every fair run, `everyoneEats` says my buzzer eventually goes back. We saw in `prepare()` what it takes to get it out of my hand. A BLT with my number on it.

One sold-out day can’t tell us whether the till ever refuses a sale too early. In [this shift](Reports/03/menu.txt) we asked for six of each sandwich.

```text
blt  paid 5  served 5  refused 1  left 0
grilledCheese  paid 5  served 5  refused 1  left 0
reuben  paid 5  served 5  refused 1  left 0
hotDog  paid 5  served 5  refused 1  left 0
```

“Sorry, we’re out of Reubens” is a perfectly good answer to “Can I have a Reuben?”

It’s a lousy answer to “Where’s the Reuben I paid for?”

[^test]: As in Chapter 2, the snippet shows the public call. The linked test runs the same native check on a dedicated thread for the macOS debug build.

---

[Swift files](Sources/03/) · [Checker reports and test output](Reports/03/)
