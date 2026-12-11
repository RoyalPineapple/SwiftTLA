/// An application using the facade. The lines in the comment do not compile; their errors are in
/// README.md, recorded from Swift 6.4.3.
///
///     let closed = Session<Closed>.start()
///     closed.send()                  // error: requires the types 'Closed' and 'Open' be equivalent
///     _ = closed.connect(); _ = closed.connect()   // error: 'closed' consumed more than once

func connectUntilExhausted() -> [String] {
    var session = Session<Closed>.start()
    var log: [String] = []
    for _ in 0..<3 {
        switch session.connect() {
        case .exhausted(let closed):
            log.append("exhausted after \(closed.retries) retries")
            session = closed
        case .connecting(let connecting):
            let closed = connecting.refuse()
            log.append("refused, retries \(closed.retries)")
            session = closed
        }
    }
    return log
}

let log = connectUntilExhausted()
print(log.joined(separator: "\n"))

// The checker explores the same step body over every action, with no facade involved.
var seen: Set<Connection.State> = [Connection.State()]
var queue = [Connection.State()]
let actions: [Connection.Action] = [.connect, .accept, .refuse, .send, .close]
while let state = queue.popLast() {
    for action in actions {
        if let next = Connection.step(state, action), seen.insert(next).inserted { queue.append(next) }
    }
}
print("checker: \(seen.count) states")
precondition(log.last == "exhausted after 2 retries" && seen.count == 7)
print("probe: all results as expected")
