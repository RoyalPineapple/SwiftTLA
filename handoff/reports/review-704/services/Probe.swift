import Foundation
@_spi(Checking) @testable import SwiftTLA

func count<M: StateMachine>(_ name: String, _ machine: M) {
    do {
        let report = try machine.checkReport(properties: [], checkDeadlock: false, maximumStates: 100_000)
        guard case .exhausted(let graph) = report.outcome else { print("COUNT \(name): NOT EXHAUSTED"); return }
        print("COUNT \(name) states=\(graph.transitions.count) edges=\(graph.transitions.values.reduce(0) { $0 + $1.count })")
    } catch { print("COUNT \(name) error \(error)") }
}

final class Log: @unchecked Sendable {
    let lock = NSLock(); var entries: [String] = []; var rng: UInt64
    init(_ seed: UInt64) { rng = seed &* 6364136223846793005 &+ 1 }
    func next() -> UInt64 { lock.lock(); defer { lock.unlock() }; rng = rng &* 6364136223846793005 &+ 1442695040888963407; return rng >> 33 }
    func add(_ s: String) { lock.lock(); entries.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return entries }
}
struct Pay: ServicePayment.Services { let log: Log
    func charge(_ cents: Int) async -> ServicePayment.Receipt { let r: ServicePayment.Receipt = log.next() % 2 == 0 ? .approved : .declined; log.add("charge \(r)"); return r } }
struct FPay: FailingPayment.Services { let log: Log
    func charge(_ cents: Int) async throws(FailingPayment.PaymentError) -> FailingPayment.Receipt {
        switch log.next() % 4 { case 0: log.add("approved"); return .approved; case 1: log.add("partial"); return .partial
        case 2: log.add("declined"); throw .declined; default: log.add("timedOut"); throw .timedOut } } }
struct Tim: ServiceLock.Services { let log: Log; func wait(seconds: Int) async { log.add("wait") } }
struct Png: ZZPinger.Services { let log: Log; func ping() async { log.add("ping") } }
struct Ora: ZZKeep.Services { let log: Log; func ask() async -> Bool { let v = log.next() % 2 == 0; log.add("ask \(v)"); return v } }
final class Lib: LibraryVisit.Services, @unchecked Sendable { let log: Log; init(_ l: Log) { log = l }
    func note(visit: Int) { log.add("note") }; func isOpen() -> Bool { let v = log.next() % 2 == 0; log.add("open \(v)"); return v }
    func shelf(for genre: LibraryVisit.Genre) -> LibraryVisit.Shelf { let v = LibraryVisit.Shelf.allCases[Int(log.next() % 3)]; log.add("shelf \(v)"); return v } }

func settle(_ cond: @Sendable () async throws -> Bool) async rethrows { for _ in 0..<2000 { if try await cond() { return }; try? await Task.sleep(nanoseconds: 200_000) } }


func edgesP<M: StateMachine>(_ name: String, _ machine: M) throws -> Set<String> {
    let report = try machine.checkReport(properties: [], checkDeadlock: false, maximumStates: 10_000)
    guard case .exhausted(let graph) = report.outcome else { print("\(name): NOT EXHAUSTED"); return [] }
    var pairs: Set<String> = []
    func show(_ s: M.Snapshot) throws -> String { try machine.describeFieldsForReport(s).map { "\($0.name)=\($0.value)" }.joined(separator: ",") }
    for (source, targets) in graph.transitions { for t in targets { pairs.insert("\(try show(source)) -> \(try show(t.target))") } }
    return pairs
}
final class Scripted: ZZPanel.Services, @unchecked Sendable {
    let lock = NSLock(); nonisolated(unsafe) var rng: UInt64; nonisolated(unsafe) var calls: [String] = []
    init(seed: UInt64) { rng = seed &* 6364136223846793005 &+ 1 }
    func next() -> UInt64 { lock.lock(); defer { lock.unlock() }; rng = rng &* 6364136223846793005 &+ 1442695040888963407; return rng >> 33 }
    func rec(_ s: String) { lock.lock(); calls.append(s); lock.unlock() }
    func pressed() -> Bool { let v = next() % 2 == 0; rec("pressed=\(v)"); return v }
    func color() -> ZZPanel.Light { let v = ZZPanel.Light.allCases[Int(next() % 3)]; rec("color=\(v)"); return v }
    func log(n: Int) { rec("log \(n)") }
}
final class G2: ZZTwo.Services, @unchecked Sendable {
    let lock = NSLock(); nonisolated(unsafe) var rng: UInt64; nonisolated(unsafe) var calls: [String] = []
    init(seed: UInt64) { rng = seed &* 6364136223846793005 &+ 1 }
    func next() -> UInt64 { lock.lock(); defer { lock.unlock() }; rng = rng &* 6364136223846793005 &+ 1442695040888963407; return rng >> 33 }
    func rec(_ s: String) { lock.lock(); calls.append(s); lock.unlock() }
    func judge(x: Int) -> ZZMemArg.Verdict { let v = ZZMemArg.Verdict.allCases[Int(next() % 3)]; rec("judgeV x=\(x) \(v)"); return v }
    func judge(x: Int) -> Bool { let v = next() % 2 == 0; rec("judgeB x=\(x) \(v)"); return v }
}
struct TSink: ZZTrapArg.Services, ZZTrapArgReply.Services { func log(n: Int) {}; func ask(n: Int) -> Bool { true } }
struct TLog: TrappingRequestArgument.Services { func note(share: Int) {} }
@main struct Main {
    static func main() async throws {
        let mode = CommandLine.arguments.dropFirst().first ?? "counts"
        switch mode {
        case "counts":
            print("HeldRunning: payment=\(ServicePayment.Machine.self is any _HeldRunning.Type) lock=\(ServiceLock.Machine.self is any _HeldRunning.Type) library=\(LibraryVisit.Machine.self is any _HeldRunning.Type) pinger=\(ZZPinger.Machine.self is any _HeldRunning.Type)")
            print("ServiceMachine: payment=\(ServicePayment.Machine.self is any ServiceMachine.Type) library=\(LibraryVisit.Machine.self is any ServiceMachine.Type)")
            count("ServicePayment", try ServicePayment.Machine.makeMachine()); count("ServiceLock", try ServiceLock.Machine.makeMachine())
            count("FailingPayment", try FailingPayment.Machine.makeMachine()); count("FailingRefund", try FailingRefund.Machine.makeMachine())
            count("LibraryVisit", try LibraryVisit.Machine.makeMachine())
            count("NarrowedReply", try NarrowedReply.Machine.makeMachine()); count("ZZPinger", try ZZPinger.Machine.makeMachine()); count("ZZKeep", try ZZKeep.Machine.makeMachine())
        case "payment":
            var bad = 0
            for seed in 0..<100 as Range<UInt64> {
                let log = Log(seed); let a = try await ServicePayment.Machine.Actor(services: Pay(log: log))
                for round in 0..<3 {
                    try await a.send(.pay)
                    try? await settle { try await !a.model.paying }
                    let m = try await a.model; let calls = log.all
                    let last = calls.last ?? ""
                    if calls.count != round + 1 || m.paying || (m.paid != (last == "charge approved")) || (m.declined != (last == "charge declined")) { bad += 1; print("PAY seed \(seed) r\(round) \(calls) paid=\(m.paid) dec=\(m.declined) paying=\(m.paying)") }
                }
            }
            print("PAYMENT bad=\(bad)")
        case "concurrent":
            var bad = 0
            for seed in 0..<50 as Range<UInt64> {
                let log = Log(seed); let a = try await ServicePayment.Machine.Actor(services: Pay(log: log))
                var ok = 0
                await withTaskGroup(of: Bool.self) { g in
                    for _ in 0..<8 { g.addTask { (try? await a.send(.pay)) != nil } }
                    for await r in g where r { ok += 1 }
                }
                try? await settle { try await !a.model.paying }
                for _ in 0..<20 { await Task.yield() }
                let n = log.all.count; let m = try await a.model
                // each accepted pay sets paying; a pay is refused while paying. Each accepted pay -> one charge.
                if n != ok || m.paying { bad += 1; print("CONC seed \(seed) accepted=\(ok) charges=\(n) \(log.all) paying=\(m.paying)") }
            }
            print("CONCURRENT bad=\(bad)")
        case "failing":
            var bad = 0
            for seed in 0..<100 as Range<UInt64> {
                let log = Log(seed); let a = try await FailingPayment.Machine.Actor(services: FPay(log: log))
                try await a.send(.pay)
                try? await settle { let m = try await a.model; return m.paid || m.partlyPaid || m.declined || m.retries > 0 }
                for _ in 0..<50 { await Task.yield() }
                let m = try await a.model; let c = log.all
                let exp = c.first ?? ""
                let okState = (exp == "approved" && m.paid) || (exp == "partial" && m.partlyPaid) || (exp == "declined" && m.declined) || (exp == "timedOut" && m.retries == 1)
                if c.count != 1 || !okState { bad += 1; print("FAIL seed \(seed) \(c) \(m.paid) \(m.partlyPaid) \(m.declined) \(m.retries)") }
            }
            print("FAILING bad=\(bad)")
        case "lock":
            let log = Log(1); let a = try await ServiceLock.Machine.Actor(services: Tim(log: log))
            for _ in 0..<5 { try await a.send(.unlock); try? await settle { try await a.model.locked } }
            print("LOCK waits=\(log.all.count) locked=\(try await a.model.locked)")
        case "pinger":
            let log = Log(1); let a = try await ZZPinger.Machine.Actor(services: Png(log: log))
            try await a.send(.start)
            try await Task.sleep(nanoseconds: 2_000_000_000)
            print("PINGER pings in 0.3s=\(log.all.count)")
        case "keep":
            var bad = 0
            for seed in 0..<50 as Range<UInt64> {
                let log = Log(seed); let a = try await ZZKeep.Machine.Actor(services: Ora(log: log))
                try await a.send(.go); try await a.send(.go)
                try? await settle { try await a.model.yes == 2 }
                for _ in 0..<50 { await Task.yield() }
                let m = try await a.model
                if log.all.count != 2 || m.yes != 2 { bad += 1; print("KEEP seed \(seed) \(log.all) yes=\(m.yes)") }
            }
            print("KEEP bad=\(bad)")
        case "library":
            var bad = 0
            for seed in 0..<100 as Range<UInt64> {
                let log = Log(seed); let a = try await LibraryVisit.Machine.Actor(services: Lib(log))
                try await a.send(.visit); try await a.send(.visit)
                let refused = (try? await a.send(.visit)) == nil
                let c = log.all
                let want = c.filter { $0 == "note" }.count == 2 && c.filter { $0.hasPrefix("open") }.count == 2 && c.filter { $0.hasPrefix("shelf") }.count == c.filter { $0 == "open true" }.count
                if !want || !refused { bad += 1; print("LIB \(seed) \(c) refused=\(refused)") }
            }
            print("LIBRARY bad=\(bad)")
        case "nogw-payment":
            var m = try ServicePayment.Machine.makeMachine()
            do { _ = try m.send(.pay); print("NOGW payment send returned; paying=\(try m._liveState.paying) paid=\(try m._liveState.paid) declined=\(try m._liveState.declined)") } catch { print("NOGW payment threw \(type(of: error)): \(error)") }
        case "nogw-library":
            var m = try LibraryVisit.Machine.makeMachine()
            do { _ = try m.send(.visit); print("NOGW library returned found=\(try m._liveState.found)") } catch { print("NOGW library threw \(type(of: error)): \(error)") }
        case "loopask":
            for kind in ["true", "alt"] {
                let log = Log(3)
                struct O: ZZLoopAsk.Services { let log: Log; let kind: String
                    func ask() async -> Bool { let n = log.all.count; let v = kind == "true" ? true : n % 2 == 0; log.add("ask \(v)"); return v } }
                let a = try await ZZLoopAsk.Machine.Actor(services: O(log: log, kind: kind))
                try await Task.sleep(nanoseconds: 1_000_000_000)
                let m = try await a.model
                print("LOOPASK \(kind): calls=\(log.all.count) \(log.all.prefix(10)) yes=\(m.yes) no=\(m.no)")
            }
            count("ZZLoopAsk", try ZZLoopAsk.Machine.makeMachine())

        case "counts2":
            for (n, m) in [("ZZPanel", try edgesP("", ZZPanel.Machine.makeMachine())), ("ZZPing", try edgesP("", ZZPing.Machine.makeMachine())), ("ZZOne", try edgesP("", ZZOne.Machine.makeMachine()))] { print("PAIRS \(n) \(m.count)") }
            count("ZZPanel", try ZZPanel.Machine.makeMachine()); count("ZZPing", try ZZPing.Machine.makeMachine()); count("ZZOne", try ZZOne.Machine.makeMachine())
            count("ZZPanelHolder", try ZZPanelHolder.Machine.makeMachine()); count("ZZTwo", try ZZTwo.Machine.makeMachine())
            count("LibraryBranch", try LibraryBranch.Machine.makeMachine()); count("AdmittingHolder", try AdmittingHolder.Machine.makeMachine())
        case "panelapp":
            let graph = try edgesP("ZZPanel", ZZPanel.Machine.makeMachine())
            var seen: Set<String> = []; var bad = 0
            for seed in 0..<300 as Range<UInt64> {
                let g = Scripted(seed: seed)
                let actor = try await ZZPanel.Machine.Actor(services: g)
                var before = try await actor.model
                for i in 0..<3 {
                    let c0 = g.calls.count; var refused = false
                    do { try await actor.send(.press) } catch { refused = true }
                    let after = try await actor.model
                    let new = Array(g.calls[c0...])
                    let pair = "light=\(before.light),n=\(before.n) -> light=\(after.light),n=\(after.n)"
                    if refused || i == 2 { if !new.isEmpty || !refused { bad += 1; print("BAD refused=\(refused) i=\(i) calls=\(new)") } }
                    else { seen.insert(pair); if !graph.contains(pair) { bad += 1; print("OFFGRAPH \(pair)") }
                        if new.count != (new.contains("pressed=true") ? 3 : 2) { bad += 1; print("CALLS \(new)") } }
                    before = after
                }
            }
            print("PANELAPP bad=\(bad) seen \(seen.count)/\(graph.count)")
        case "panelholder":
            var bad = 0
            for seed in 0..<100 as Range<UInt64> {
                let g = Scripted(seed: seed)
                let actor = try await ZZPanelHolder.Machine.Actor(services: g)
                for _ in 0..<3 {
                    let c0 = g.calls.count; var refused = false
                    do { try await actor.send(.go) } catch { refused = true }
                    let new = Array(g.calls[c0...])
                    if new.count != (refused ? 0 : (new.contains("pressed=true") ? 3 : 2)) { bad += 1; print("HOLD \(refused) \(new)") }
                }
            }
            print("PANELHOLDER bad=\(bad)")
        case "two":
            var bad = 0
            for seed in 0..<200 as Range<UInt64> {
                let g = G2(seed: seed)
                let actor = try await ZZTwo.Machine.Actor(services: g)
                for i in 0..<6 {
                    let act: ZZTwo.Machine.Action = [.goA, .goB, .goC][Int(g.next() % 3)]
                    let c0 = g.calls.count; var refused = false
                    do { try await actor.send(act) } catch { refused = true }
                    let after = try await actor.model
                    let new = Array(g.calls[c0...])
                    if refused { if !new.isEmpty { bad += 1; print("REFUSED BUT ASKED \(new)") } }
                    else {
                        if new.count != 1 { bad += 1; print("CALLS seed \(seed) i \(i) \(act) \(new)") }
                        let s = new.first ?? ""
                        if act == .goA && !(s.hasPrefix("judgeV x=6") && s.hasSuffix(" \(after.a.last)")) { bad += 1; print("A WRONG \(s)") }
                        if act == .goB && !(s.hasPrefix("judgeV x=-6") && s.hasSuffix(" \(after.b.last)")) { bad += 1; print("B WRONG \(s)") }
                        if act == .goC && !s.hasPrefix("judgeB x=0") { bad += 1; print("C WRONG \(s)") }
                    }
                }
            }
            print("TWO bad=\(bad)")
        case "branchapp":
            let log = Log(7); let b = try await LibraryBranch.Machine.Actor(services: Lib(log)); try await b.send(.go); try await b.send(.go)
            let refused = (try? await b.send(.go)) == nil
            print("BRANCH calls=\(log.all) thirdRefused=\(refused) found=\(try await b.model.visit.found) missed=\(try await b.model.visit.missed)")
        case "trap1": print(try ZZTrapArg.Machine.makeMachine().checkReport(properties: [], checkDeadlock: false, maximumStates: 1000))
        case "trap2": print(try ZZTrapArgReply.Machine.makeMachine().checkReport(properties: [], checkDeadlock: false, maximumStates: 1000))
        case "trap3": print(try ZZHolderArg.Machine.makeMachine().checkReport(properties: [], checkDeadlock: false, maximumStates: 1000))
        case "trapapp":
            let actor = try await ZZTrapArg.Machine.Actor(services: TSink())
            try await actor.send(.go); print("send1 ok"); try await actor.send(.go); print("survived")
        case "nogw-branch":
            var m = try LibraryBranch.Machine.makeMachine()
            do { _ = try m.send(.go); print("NOGW branch returned") } catch { print("NOGW branch threw \(type(of: error)): \(error)") }
        case "nogw-panel":
            var m = try ZZPanel.Machine.makeMachine()
            do { _ = try m.send(.press); print("NOGW panel returned") } catch { print("NOGW panel threw \(type(of: error)): \(error)") }
        default: break
        }
    }
}
