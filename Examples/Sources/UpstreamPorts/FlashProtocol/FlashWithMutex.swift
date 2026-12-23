// FLASH coordinates cache reads, exclusive writes and invalidations through a home directory.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/FlashProtocol/FlashWithMutex.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("FlashWithMutex") @TLAModel
package struct FlashWithMutexModel {
    /// The finite values used by both configurations. Model values and strings have distinct cases.
    package enum Atom: String, CaseIterable {
        case symbolN1 = "n1", symbolN2 = "n2", symbolD1 = "d1", symbolD2 = "d2", symbolUndefined = "Undefined"
        case textN1, textN2, textD1, textD2, textUndefined
        case uniNone = "UNI_None", get = "UNI_Get", getX = "UNI_GetX"
        case put = "UNI_Put", putX = "UNI_PutX", nak = "UNI_Nak"

        package var tlaValue: TLAValue {
            switch self {
            case .symbolN1, .symbolN2, .symbolD1, .symbolD2, .symbolUndefined: .constant(rawValue)
            case .textN1: .string("n1")
            case .textN2: .string("n2")
            case .textD1: .string("d1")
            case .textD2: .string("d2")
            case .textUndefined: .string("Undefined")
            case .uniNone, .get, .getX, .put, .putX, .nak: .string(rawValue)
            }
        }

        package init?(formalValue: TLAValue) {
            guard let match = Self.allCases.first(where: { $0.tlaValue == formalValue }) else { return nil }
            self = match
        }
    }

    package enum NodeCommand: String, CaseIterable, Sendable {
        case idle = "NODE_None", get = "NODE_Get", getX = "NODE_GetX"
    }

    package enum CacheStatus: String, CaseIterable, Sendable {
        case invalid = "CACHE_I", shared = "CACHE_S", exclusive = "CACHE_E"
    }

    package enum UnicastCommand: String, CaseIterable, Sendable {
        case empty = "UNI_None", get = "UNI_Get", getX = "UNI_GetX", put = "UNI_Put", putX = "UNI_PutX", nak = "UNI_Nak"
    }

    package enum InvalidationCommand: String, CaseIterable, Sendable {
        case empty = "INV_None", invalidate = "INV_Inv", acknowledge = "INV_InvAck"
    }

    package enum ReplaceCommand: String, CaseIterable, Sendable {
        case empty = "RP_None", replace = "RP_Replace"
    }

    package enum WritebackCommand: String, CaseIterable, Sendable {
        case empty = "WB_None", writeback = "WB_Wb"
    }

    package enum SharedWritebackCommand: String, CaseIterable, Sendable {
        case empty = "SHWB_None", sharedWriteback = "SHWB_ShWb", forwardAck = "SHWB_FAck"
    }

    package enum NakClearCommand: String, CaseIterable, Sendable {
        case empty = "NAKC_None", clear = "NAKC_Nakc"
    }

    package enum RequestKind: String, CaseIterable, Sendable {
        case get = "Get", getX = "GetX"
    }

    // Record field names are the upstream record keys, so they keep the TLA+ spelling.
    package struct Processor: Hashable, Sendable {
        package var ProcCmd: NodeCommand
        package var InvMarked: Bool
        package var CacheState: CacheStatus
        package var CacheData: Atom
    }

    package struct Directory: Hashable, Sendable {
        package var Pending: Bool
        package var Local: Bool
        package var Dirty: Bool
        package var HeadVld: Bool
        package var HeadPtr: Atom
        package var ShrVld: Bool
        package var ShrSet: Set<Atom>
        package var InvSet: Set<Atom>
    }

    package struct UnicastMessage: Hashable, Sendable {
        package var Cmd: UnicastCommand
        package var Proc: Atom
        package var Data: Atom
    }

    package struct WritebackMessage: Hashable, Sendable {
        package var Cmd: WritebackCommand
        package var Proc: Atom
        package var Data: Atom
    }

    package struct SharedWritebackMessage: Hashable, Sendable {
        package var Cmd: SharedWritebackCommand
        package var Proc: Atom
        package var Data: Atom
    }

    package struct InvalidationSignal: Hashable, Sendable {
        package var Cmd: InvalidationCommand
    }

    package struct ReplaceSignal: Hashable, Sendable {
        package var Cmd: ReplaceCommand
    }

    package struct NakClearSignal: Hashable, Sendable {
        package var Cmd: NakClearCommand
    }

    package let nodes: Set<Atom>
    package let data: Set<Atom>
    package let undefined: Atom

    @TLAName("Home") private(set) package var home: Atom
    @TLAName("Proc") private(set) package var proc: TotalMap<Atom, Processor>
    @TLAName("Dir") private(set) package var dir: Directory
    @TLAName("MemData") private(set) package var memData: Atom
    @TLAName("UniMsg") private(set) package var uniMsg: TotalMap<Atom, UnicastMessage>
    @TLAName("InvMsg") private(set) package var invMsg: TotalMap<Atom, InvalidationSignal>
    @TLAName("RpMsg") private(set) package var rpMsg: TotalMap<Atom, ReplaceSignal>
    @TLAName("WbMsg") private(set) package var wbMsg: WritebackMessage
    @TLAName("ShWbMsg") private(set) package var shWbMsg: SharedWritebackMessage
    @TLAName("NakcMsg") private(set) package var nakcMsg: NakClearSignal
    @TLAName("CurrData") private(set) package var currData: Atom
    @TLAName("PrevData") private(set) package var prevData: Atom
    @TLAName("PendReqSrc") private(set) package var pendReqSrc: Atom
    @TLAName("PendReqCmd") private(set) package var pendReqCmd: Atom
    @TLAName("Collecting") private(set) package var collecting: Bool = false
    @TLAName("FwdCmd") private(set) package var fwdCmd: UnicastCommand
    @TLAName("FwdSrc") private(set) package var fwdSrc: Atom

    init(nodes: Set<Atom>, data: Set<Atom>, undefined: Atom) {
        self.nodes = nodes
        self.data = data
        self.undefined = undefined
        home = #anyOf(nodes)
        proc = TotalMap(keys: nodes, repeating: Processor(ProcCmd: .idle, InvMarked: false, CacheState: .invalid,
            CacheData: undefined))
        dir = Directory(Pending: false, Local: false, Dirty: false, HeadVld: false, HeadPtr: undefined,
            ShrVld: false, ShrSet: Set<Atom>(), InvSet: Set<Atom>())
        memData = #anyOf(data)
        uniMsg = TotalMap(keys: nodes, repeating: UnicastMessage(Cmd: .empty, Proc: undefined, Data: undefined))
        invMsg = TotalMap(keys: nodes, repeating: InvalidationSignal(Cmd: .empty))
        rpMsg = TotalMap(keys: nodes, repeating: ReplaceSignal(Cmd: .empty))
        wbMsg = WritebackMessage(Cmd: .empty, Proc: undefined, Data: undefined)
        shWbMsg = SharedWritebackMessage(Cmd: .empty, Proc: undefined, Data: undefined)
        nakcMsg = NakClearSignal(Cmd: .empty)
        currData = memData
        prevData = memData
        pendReqSrc = undefined
        pendReqCmd = undefined
        fwdCmd = .empty
        fwdSrc = undefined
    }

    @Assumption var undefinedIsDistinct: Bool { !nodes.contains(undefined) && !data.contains(undefined) }
    @Assumption var disjointNonemptyDomains: Bool {
        nodes.intersection(data).isEmpty && !nodes.isEmpty && !data.isEmpty
    }

    static let unicastRequests = Set([UnicastCommand.get, .getX])
    static let invalidOrShared = Set([CacheStatus.invalid, .shared])

    var nodeOrUndefined: Set<Atom> { nodes.union([undefined]) }
    var dataOrUndefined: Set<Atom> { data.union([undefined]) }
    var noUnicast: UnicastMessage { UnicastMessage(Cmd: .empty, Proc: undefined, Data: undefined) }

    @TLAName("Store") @Action mutating func store(@In(\Self.nodes) src: Atom, @In(\Self.data) value: Atom) throws {
        try #when(proc[src].CacheState == .exclusive)
        proc[src].CacheData = value
        currData = value
    }

    @TLAName("PI_Remote") @Action mutating func piRemote(@In(\Self.nodes) src: Atom, kind: RequestKind) throws {
        try #when(src != home && proc[src].ProcCmd == .idle && proc[src].CacheState == .invalid)
        proc[src].ProcCmd = kind == .get ? NodeCommand.get : NodeCommand.getX
        uniMsg[src] = UnicastMessage(Cmd: kind == .get ? UnicastCommand.get : UnicastCommand.getX, Proc: home, Data: undefined)
    }

    @TLAName("PI_Local_Get_Get") @Action mutating func piLocalGetGet() throws {
        try #when(proc[home].ProcCmd == .idle && proc[home].CacheState == .invalid)
        try #when(!dir.Pending && dir.Dirty)
        proc[home].ProcCmd = .get
        dir.Pending = true
        uniMsg[home] = UnicastMessage(Cmd: .get, Proc: dir.HeadPtr, Data: undefined)
        if dir.HeadPtr != home { fwdCmd = .get }
        pendReqSrc = home
        pendReqCmd = Atom.get
        collecting = false
    }

    @TLAName("PI_Local_GetX_GetX") @Action mutating func piLocalGetXGetX() throws {
        try #when(proc[home].ProcCmd == .idle && Self.invalidOrShared.contains(proc[home].CacheState))
        try #when(!dir.Pending && dir.Dirty)
        proc[home].ProcCmd = .getX
        dir.Pending = true
        uniMsg[home] = UnicastMessage(Cmd: .getX, Proc: dir.HeadPtr, Data: undefined)
        if dir.HeadPtr != home { fwdCmd = .getX }
        pendReqSrc = home
        pendReqCmd = Atom.getX
        collecting = false
    }

    @TLAName("PI_Local_Get_Put") @Action mutating func piLocalGetPut() throws {
        try #when(proc[home].ProcCmd == .idle && proc[home].CacheState == .invalid)
        try #when(!dir.Pending && !dir.Dirty)
        dir.Local = true
        proc[home] = Processor(ProcCmd: .idle, InvMarked: false,
            CacheState: proc[home].InvMarked ? CacheStatus.invalid : CacheStatus.shared,
            CacheData: (proc[home].InvMarked ? undefined : memData))
    }

    @TLAName("PI_Local_GetX_PutX") @Action mutating func piLocalGetXPutX() throws {
        try #when(proc[home].ProcCmd == .idle && Self.invalidOrShared.contains(proc[home].CacheState))
        try #when(!dir.Pending && !dir.Dirty)
        proc[home] = Processor(ProcCmd: .idle, InvMarked: false,
            CacheState: .exclusive,
            CacheData: memData)
        if dir.HeadVld {
            let invalidate = nodes.filter { p in p != home && ((dir.ShrVld && dir.ShrSet.contains(p)) || dir.HeadPtr == p) }
            invMsg = TotalMap(keys: nodes) { p in
                InvalidationSignal(Cmd: invalidate.contains(p) ? InvalidationCommand.invalidate : InvalidationCommand.empty)
            }
            dir = Directory(Pending: true, Local: true, Dirty: true, HeadVld: false, HeadPtr: undefined,
                ShrVld: false, ShrSet: Set<Atom>(), InvSet: invalidate)
            pendReqSrc = home
            collecting = true
            prevData = currData
        } else {
            dir.Local = true
            dir.Dirty = true
        }
    }

    @TLAName("PI_Remote_PutX") @Action mutating func piRemotePutX(@In(\Self.nodes) dst: Atom) throws {
        try #when(dst != home && proc[dst].ProcCmd == .idle && proc[dst].CacheState == .exclusive)
        wbMsg = WritebackMessage(Cmd: .writeback, Proc: dst, Data: proc[dst].CacheData)
        proc[dst].CacheState = .invalid
        proc[dst].CacheData = undefined
    }

    @TLAName("PI_Local_PutX") @Action mutating func piLocalPutX() throws {
        try #when(proc[home].ProcCmd == .idle && proc[home].CacheState == .exclusive)
        memData = proc[home].CacheData
        proc[home].CacheState = .invalid
        proc[home].CacheData = undefined
        dir.Dirty = false
        dir.Local = dir.Pending && dir.Local
    }

    @TLAName("PI_Remote_Replace") @Action mutating func piRemoteReplace(@In(\Self.nodes) src: Atom) throws {
        try #when(src != home && proc[src].ProcCmd == .idle && proc[src].CacheState == .shared)
        proc[src].CacheState = .invalid
        proc[src].CacheData = undefined
        rpMsg[src].Cmd = .replace
    }

    @TLAName("PI_Local_Replace") @Action mutating func piLocalReplace() throws {
        try #when(proc[home].ProcCmd == .idle && proc[home].CacheState == .shared)
        dir.Local = false
        proc[home].CacheState = .invalid
        proc[home].CacheData = undefined
    }

    @TLAName("NI_Nak") @Action mutating func niNak(@In(\Self.nodes) dst: Atom) throws {
        try #when(uniMsg[dst].Cmd == .nak)
        uniMsg[dst] = noUnicast
        proc[dst].ProcCmd = .idle
        proc[dst].InvMarked = false
    }

    @Fair @TLAName("NI_Nak_Clear") @Action mutating func niNakClear() throws {
        try #when(nakcMsg.Cmd == .clear)
        nakcMsg.Cmd = .empty
        dir.Pending = false
    }

    @TLAName("NI_Local_Get_Nak") @Action mutating func niLocalGetNak(@In(\Self.nodes) src: Atom) throws {
        try #when(src != home && uniMsg[src].Cmd == .get && uniMsg[src].Proc == home)
        try #when(rpMsg[src].Cmd != .replace)
        try #when(dir.Pending || (dir.Dirty && dir.Local && proc[home].CacheState != .exclusive) || (dir.Dirty && !dir.Local && dir.HeadPtr == src))
        uniMsg[src] = UnicastMessage(Cmd: .nak, Proc: home, Data: undefined)
    }

    @TLAName("NI_Local_Get_Get") @Action mutating func niLocalGetGet(@In(\Self.nodes) src: Atom) throws {
        try #when(src != home && uniMsg[src].Cmd == .get && uniMsg[src].Proc == home)
        try #when(rpMsg[src].Cmd != .replace)
        try #when(!dir.Pending && dir.Dirty && !dir.Local && dir.HeadPtr != src)
        dir.Pending = true
        uniMsg[src] = UnicastMessage(Cmd: .get, Proc: dir.HeadPtr, Data: undefined)
        if dir.HeadPtr != home { fwdCmd = .get }
        pendReqSrc = src
        pendReqCmd = Atom.get
        collecting = false
    }

    @TLAName("NI_Local_GetX_Nak") @Action mutating func niLocalGetXNak(@In(\Self.nodes) src: Atom) throws {
        try #when(src != home && uniMsg[src].Cmd == .getX && uniMsg[src].Proc == home)
        try #when(dir.Pending || (dir.Dirty && dir.Local && proc[home].CacheState != .exclusive) || (dir.Dirty && !dir.Local && dir.HeadPtr == src))
        uniMsg[src] = UnicastMessage(Cmd: .nak, Proc: home, Data: undefined)
    }

    @TLAName("NI_Local_GetX_GetX") @Action mutating func niLocalGetXGetX(@In(\Self.nodes) src: Atom) throws {
        try #when(src != home && uniMsg[src].Cmd == .getX && uniMsg[src].Proc == home)
        try #when(!dir.Pending && dir.Dirty && !dir.Local && dir.HeadPtr != src)
        dir.Pending = true
        uniMsg[src] = UnicastMessage(Cmd: .getX, Proc: dir.HeadPtr, Data: undefined)
        if dir.HeadPtr != home { fwdCmd = .getX }
        pendReqSrc = src
        pendReqCmd = Atom.getX
        collecting = false
    }

    @TLAName("NI_Local_Get_Put") @Action mutating func niLocalGetPut(@In(\Self.nodes) src: Atom) throws {
        try #when(src != home && uniMsg[src].Cmd == .get && uniMsg[src].Proc == home)
        try #when(rpMsg[src].Cmd != .replace && !dir.Pending)
        try #when(!dir.Dirty || (dir.Local && proc[home].CacheState == .exclusive))
        if dir.Dirty {
            memData = proc[home].CacheData
            proc[home].CacheState = .shared
            uniMsg[src] = UnicastMessage(Cmd: .put, Proc: home, Data: proc[home].CacheData)
            dir.Dirty = false
            dir.HeadVld = true
            dir.HeadPtr = src
        } else {
            uniMsg[src] = UnicastMessage(Cmd: .put, Proc: home, Data: memData)
            if dir.HeadVld {
                dir.ShrVld = true
                dir.InvSet = dir.ShrSet.union([src])
                dir.ShrSet.insert(src)
            } else {
                dir.HeadVld = true
                dir.HeadPtr = src
            }
        }
    }

    @TLAName("NI_Remote_Nak") @Action mutating func niRemoteNak(@In(\Self.nodes) src: Atom, @In(\Self.nodes) dst: Atom) throws {
        try #when(src != dst && dst != home && Self.unicastRequests.contains(uniMsg[src].Cmd))
        try #when(uniMsg[src].Proc == dst && proc[dst].CacheState != .exclusive)
        uniMsg[src] = UnicastMessage(Cmd: .nak, Proc: dst, Data: undefined)
        nakcMsg.Cmd = .clear
        fwdCmd = .empty
        fwdSrc = src
    }

    @TLAName("NI_Remote_Get_Put") @Action mutating func niRemoteGetPut(@In(\Self.nodes) src: Atom, @In(\Self.nodes) dst: Atom) throws {
        try #when(src != dst && dst != home && uniMsg[src].Cmd == .get)
        try #when(uniMsg[src].Proc == dst && proc[dst].CacheState == .exclusive)
        uniMsg[src] = UnicastMessage(Cmd: .put, Proc: dst, Data: proc[dst].CacheData)
        if src != home {
            shWbMsg = SharedWritebackMessage(Cmd: .sharedWriteback, Proc: src, Data: proc[dst].CacheData)
        }
        proc[dst].CacheState = .shared
        fwdCmd = .empty
        fwdSrc = src
    }

    @TLAName("NI_Remote_GetX_PutX") @Action mutating func niRemoteGetXPutX(@In(\Self.nodes) src: Atom, @In(\Self.nodes) dst: Atom) throws {
        try #when(src != dst && dst != home && uniMsg[src].Cmd == .getX)
        try #when(uniMsg[src].Proc == dst && proc[dst].CacheState == .exclusive)
        uniMsg[src] = UnicastMessage(Cmd: .putX, Proc: dst, Data: proc[dst].CacheData)
        if src != home {
            shWbMsg = SharedWritebackMessage(Cmd: .forwardAck, Proc: src, Data: undefined)
        }
        proc[dst].CacheState = .invalid
        proc[dst].CacheData = undefined
        fwdCmd = .empty
        fwdSrc = src
    }

    @TLAName("NI_Local_GetX_PutX") @Action mutating func niLocalGetXPutX(@In(\Self.nodes) src: Atom) throws {
        try #when(src != home && uniMsg[src].Cmd == .getX && uniMsg[src].Proc == home)
        try #when(!dir.Pending && (!dir.Dirty || (dir.Local && proc[home].CacheState == .exclusive)))
        if dir.Dirty {
            uniMsg[src] = UnicastMessage(Cmd: .putX, Proc: home, Data: proc[home].CacheData)
            proc[home].CacheState = .invalid
            proc[home].CacheData = undefined
        } else {
            uniMsg[src] = UnicastMessage(Cmd: .putX, Proc: home, Data: memData)
            let noOtherSharers = !dir.HeadVld || (dir.HeadPtr == src && dir.ShrSet.subtracting([src]).isEmpty)
            if dir.Local || noOtherSharers {
                proc[home].CacheState = .invalid
                proc[home].CacheData = undefined
            }
            if dir.Local && proc[home].ProcCmd == .get {
                proc[home].InvMarked = true
            }
            if !noOtherSharers {
                let invalidate = nodes.filter { p in
                    p != home && p != src && ((dir.ShrVld && dir.ShrSet.contains(p)) || (dir.HeadVld && dir.HeadPtr == p))
                }
                invMsg = TotalMap(keys: nodes) { p in
                    InvalidationSignal(Cmd: invalidate.contains(p) ? InvalidationCommand.invalidate : InvalidationCommand.empty)
                }
                dir.InvSet = invalidate
                dir.Pending = true
                pendReqSrc = src
                pendReqCmd = Atom.getX
                collecting = true
                prevData = currData
            } else {
                dir.InvSet = Set<Atom>()
            }
        }
        if dir.Dirty {
            dir.InvSet = Set<Atom>()
        }
        dir.Local = false
        dir.Dirty = true
        dir.HeadVld = true
        dir.HeadPtr = src
        dir.ShrVld = false
        dir.ShrSet = Set<Atom>()
    }

    // The home node takes its own unicast slot; `dst` names that slot, so the home's handlers join its fairness group.
    @TLAName("NI_Local_Put") @Action mutating func niLocalPut(@In(\Self.nodes) dst: Atom) throws {
        try #when(dst == home)
        try #when(uniMsg[home].Cmd == .put)
        proc[home] = Processor(ProcCmd: .idle, InvMarked: false,
            CacheState: proc[home].InvMarked ? CacheStatus.invalid : CacheStatus.shared,
            CacheData: (proc[home].InvMarked ? undefined : uniMsg[home].Data))
        dir.Dirty = false
        memData = uniMsg[home].Data
        dir.Pending = false
        dir.Local = true
        uniMsg[home] = noUnicast
    }

    @TLAName("NI_Remote_Put") @Action mutating func niRemotePut(@In(\Self.nodes) dst: Atom) throws {
        try #when(dst != home)
        try #when(uniMsg[dst].Cmd == .put)
        proc[dst] = Processor(ProcCmd: .idle, InvMarked: false,
            CacheState: proc[dst].InvMarked ? CacheStatus.invalid : CacheStatus.shared,
            CacheData: (proc[dst].InvMarked ? undefined : uniMsg[dst].Data))
        uniMsg[dst] = noUnicast
    }

    @TLAName("NI_Local_PutXAcksDone") @Action mutating func niLocalPutXAcksDone(@In(\Self.nodes) dst: Atom) throws {
        try #when(dst == home)
        try #when(uniMsg[home].Cmd == .putX)
        proc[home] = Processor(ProcCmd: .idle, InvMarked: false,
            CacheState: .exclusive,
            CacheData: uniMsg[home].Data)
        dir.HeadVld = false
        dir.HeadPtr = undefined
        dir.Pending = false
        dir.Local = true
        uniMsg[home] = noUnicast
    }

    @TLAName("NI_Remote_PutX") @Action mutating func niRemotePutX(@In(\Self.nodes) dst: Atom) throws {
        try #when(dst != home)
        try #when(uniMsg[dst].Cmd == .putX)
        try #when(proc[dst].ProcCmd == .getX)
        proc[dst] = Processor(ProcCmd: .idle, InvMarked: false,
            CacheState: .exclusive,
            CacheData: uniMsg[dst].Data)
        uniMsg[dst] = noUnicast
    }

    @TLAName("NI_Inv") @Action mutating func niInv(@In(\Self.nodes) dst: Atom) throws {
        try #when(dst != home && invMsg[dst].Cmd == .invalidate)
        invMsg[dst].Cmd = .acknowledge
        proc[dst].CacheState = .invalid
        proc[dst].CacheData = undefined
        if proc[dst].ProcCmd == .get { proc[dst].InvMarked = true }
    }

    @TLAName("NI_InvAck") @Action mutating func niInvAck(@In(\Self.nodes) src: Atom) throws {
        try #when(src != home && invMsg[src].Cmd == .acknowledge)
        try #when(dir.Pending && dir.InvSet.contains(src))
        if dir.InvSet.subtracting([src]).isEmpty {
            dir.Pending = false
            dir.Local = dir.Local && dir.Dirty
            collecting = false
        }
        dir.InvSet.remove(src)
        invMsg[src].Cmd = .empty
    }

    @Fair @TLAName("NI_Wb") @Action mutating func niWb() throws {
        try #when(wbMsg.Cmd == .writeback)
        memData = wbMsg.Data
        wbMsg = WritebackMessage(Cmd: .empty, Proc: undefined, Data: undefined)
        dir.Dirty = false
        dir.HeadVld = false
        dir.HeadPtr = undefined
    }

    @TLAName("NI_FAck") @Action mutating func niFAck() throws {
        try #when(shWbMsg.Cmd == .forwardAck)
        dir.Pending = false
        if dir.Dirty { dir.HeadPtr = shWbMsg.Proc }
        shWbMsg = SharedWritebackMessage(Cmd: .empty, Proc: undefined, Data: undefined)
    }

    @TLAName("NI_ShWb") @Action mutating func niShWb() throws {
        try #when(shWbMsg.Cmd == .sharedWriteback)
        dir.Pending = false
        dir.Dirty = false
        dir.ShrVld = true
        dir.InvSet = dir.ShrSet.union([shWbMsg.Proc])
        dir.ShrSet.insert(shWbMsg.Proc)
        memData = shWbMsg.Data
        shWbMsg = SharedWritebackMessage(Cmd: .empty, Proc: undefined, Data: undefined)
    }

    @Fair(.each) @TLAName("NI_Replace") @Action mutating func niReplace(@In(\Self.nodes) src: Atom) throws {
        try #when(rpMsg[src].Cmd == .replace)
        rpMsg[src].Cmd = .empty
        if dir.ShrVld {
            dir.ShrSet.remove(src)
            dir.InvSet.remove(src)
        }
    }

    // Upstream's FairSpec is weakly fair to each message slot. Which handler takes a waiting message depends on the
    // directory, so the promise covers every handler of the slot. Store and the PI_* requests make no promise.
    // Upstream's Spec, which the safety configurations check, has the same steps and no fairness.
    @TLAName("HandleUni") @Fairness func unicastHandling(@In(\Self.nodes) n: Atom) -> FairnessRule<Action> {
        .weak(anyOf: [.niNak(dst: n), .niLocalGetNak(src: n), .niLocalGetGet(src: n), .niLocalGetPut(src: n),
                      .niLocalGetXNak(src: n), .niLocalGetXGetX(src: n), .niLocalGetXPutX(src: n),
                      .niRemotePut(dst: n), .niRemotePutX(dst: n), .niLocalPut(dst: n), .niLocalPutXAcksDone(dst: n),
                      .niRemoteNak(src: n), .niRemoteGetPut(src: n), .niRemoteGetXPutX(src: n)])
    }

    @TLAName("HandleInv") @Fairness func invalidationHandling(@In(\Self.nodes) n: Atom) -> FairnessRule<Action> {
        .weak(anyOf: [.niInv(dst: n), .niInvAck(src: n)])
    }

    @TLAName("HandleShWb") @Fairness var sharedWritebackHandling: FairnessRule<Action> { .weak(anyOf: [.niFAck, .niShWb]) }

    // Command fields and FwdCmd are enums, so their upstream string-set clauses hold by type.
    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        nodes.contains(home) && Set(proc.keys) == nodes
            && nodes.allSatisfy { n in dataOrUndefined.contains(proc[n].CacheData) }
            && nodeOrUndefined.contains(dir.HeadPtr) && dir.ShrSet.isSubset(of: nodes) && dir.InvSet.isSubset(of: nodes)
            && data.contains(memData) && data.contains(currData) && data.contains(prevData)
            && Set(uniMsg.keys) == nodes && Set(invMsg.keys) == nodes && Set(rpMsg.keys) == nodes
            && nodes.allSatisfy { n in nodeOrUndefined.contains(uniMsg[n].Proc) && dataOrUndefined.contains(uniMsg[n].Data) }
            && nodeOrUndefined.contains(wbMsg.Proc) && dataOrUndefined.contains(wbMsg.Data)
            && nodeOrUndefined.contains(shWbMsg.Proc) && dataOrUndefined.contains(shWbMsg.Data)
            && nodeOrUndefined.contains(pendReqSrc) && nodeOrUndefined.contains(fwdSrc)
            && Set<Atom>([Atom.uniNone, Atom.get, Atom.getX, Atom.put,
                          Atom.putX, Atom.nak]).union([undefined]).contains(pendReqCmd)
    }

    @TLAName("CacheStateProp") @Invariant var cacheState: Bool {
        nodes.allSatisfy { p in nodes.allSatisfy { q in
            p == q || proc[p].CacheState != .exclusive || proc[q].CacheState != .exclusive
        } }
    }
    @TLAName("CacheDataProp") @Invariant var cacheData: Bool {
        nodes.allSatisfy { p in
            (proc[p].CacheState != .exclusive || proc[p].CacheData == currData)
                && (proc[p].CacheState != .shared || proc[p].CacheData == (collecting ? prevData : currData))
        }
    }
    @TLAName("MemDataProp") @Invariant var memoryData: Bool { dir.Dirty || memData == currData }
    @TLAName("Lemma_1") @Invariant var lemma1: Bool {
        nodes.allSatisfy { dst in proc[dst].CacheState != .exclusive ||
            (dir.Dirty && wbMsg.Cmd != .writeback && shWbMsg.Cmd != .sharedWriteback && uniMsg[home].Cmd != .put
                && nodes.allSatisfy { p in p == dst || proc[p].CacheState != .exclusive }
                && nodes.allSatisfy { q in uniMsg[q].Cmd != .putX })
        }
    }
    @TLAName("Lemma_2") @Invariant var lemma2: Bool {
        nodes.allSatisfy { src in nodes.allSatisfy { dst in
            src == dst || dst == home || uniMsg[src].Cmd != .get || uniMsg[src].Proc != dst
                || (dir.Pending && !dir.Local && pendReqSrc == src && fwdCmd == .get)
        } }
    }
    @TLAName("Lemma_3") @Invariant var lemma3: Bool {
        nodes.allSatisfy { src in nodes.allSatisfy { dst in
            src == dst || dst == home || uniMsg[src].Cmd != .getX || uniMsg[src].Proc != dst
                || (dir.Pending && !dir.Local && pendReqSrc == src && fwdCmd == .getX)
        } }
    }
    @TLAName("Lemma_4") @Invariant var lemma4: Bool {
        nodes.allSatisfy { p in p == home || invMsg[p].Cmd != .acknowledge ||
            (dir.Pending && collecting && nakcMsg.Cmd == .empty && shWbMsg.Cmd == .empty
                && nodes.allSatisfy { q in
                    (!Self.unicastRequests.contains(uniMsg[q].Cmd) || uniMsg[q].Proc == home)
                        && (uniMsg[q].Cmd != .putX || (uniMsg[q].Proc == home && pendReqSrc == q))
                })
        }
    }
    @TLAName("Lemma_5") @Invariant var lemma5: Bool {
        nodes.allSatisfy { p in proc[p].CacheState != .exclusive || proc[p].CacheData == currData }
    }

    @TLAName("ReqProgress") @Temporal func requestProgress(@In(\Self.nodes) n: Atom) -> TemporalProperty {
        .leadsTo(proc[n].ProcCmd != .idle, proc[n].ProcCmd == .idle)
    }
    @TLAName("DirProgress") @Temporal var directoryProgress: TemporalProperty { .leadsTo(dir.Pending, !dir.Pending) }
    @TLAName("UniProgress") @Temporal func unicastProgress(@In(\Self.nodes) n: Atom) -> TemporalProperty {
        .leadsTo(uniMsg[n].Cmd != .empty, uniMsg[n].Cmd == .empty)
    }
    @TLAName("InvProgress") @Temporal func invalidationProgress(@In(\Self.nodes) n: Atom) -> TemporalProperty {
        .leadsTo(invMsg[n].Cmd != .empty, invMsg[n].Cmd == .empty)
    }
    @TLAName("RpProgress") @Temporal func replaceProgress(@In(\Self.nodes) n: Atom) -> TemporalProperty {
        .leadsTo(rpMsg[n].Cmd == .replace, rpMsg[n].Cmd == .empty)
    }
    @TLAName("WbProgress") @Temporal var writebackProgress: TemporalProperty {
        .leadsTo(wbMsg.Cmd == .writeback, wbMsg.Cmd == .empty)
    }
    @TLAName("ShWbProgress") @Temporal var sharedWritebackProgress: TemporalProperty {
        .leadsTo(shWbMsg.Cmd != .empty, shWbMsg.Cmd == .empty)
    }
    @TLAName("NakcProgress") @Temporal var nakClearProgress: TemporalProperty {
        .leadsTo(nakcMsg.Cmd == .clear, nakcMsg.Cmd == .empty)
    }

    @Symmetry var cacheSymmetry: (Set<Atom>, Set<Atom>) { (nodes, data) }
}
