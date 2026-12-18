// FLASH coordinates cache reads, exclusive writes and invalidations through a home directory.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/FlashProtocol/FlashWithMutex.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "FlashWithMutex")
package struct FlashWithMutexModel {
    package enum Symbol: CaseIterable {
        case n1, n2, d1, d2
        @TLAName("Undefined") case undefined
        package static var defaultValue: Self { .undefined }
    }

    package enum Text: String, CaseIterable {
        case n1, n2, d1, d2, undefined = "Undefined"
        case uniNone = "UNI_None", get = "UNI_Get", getX = "UNI_GetX"
        case put = "UNI_Put", putX = "UNI_PutX", nak = "UNI_Nak"
        package static var defaultValue: Self { .undefined }
    }

    package typealias Atom = OneOf<Symbol, Text>

    package struct Processor: Hashable, Sendable {
        package var ProcCmd: String
        package var InvMarked: Bool
        package var CacheState: String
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

    package struct Message: Hashable, Sendable {
        package var Cmd: String
        package var Proc: Atom
        package var Data: Atom
    }

    package struct Signal: Hashable, Sendable {
        package var Cmd: String
    }

    @TLADomain(Set<Set<Atom>>([Set<Atom>([Atom.first(Symbol.n1), Atom.first(Symbol.n2)]), Set<Atom>([Atom.second(Text.n1), Atom.second(Text.n2)])])) package let nodes: Set<Atom>
    @TLADomain(Set<Set<Atom>>([Set<Atom>([Atom.first(Symbol.d1), Atom.first(Symbol.d2)]), Set<Atom>([Atom.second(Text.d1), Atom.second(Text.d2)])])) package let data: Set<Atom>
    @TLADomain(Set<Atom>([Atom.first(Symbol.undefined), Atom.second(Text.undefined)])) package let undefined: Atom

    @TLAName("Home") private(set) package var home: Atom
    @TLAName("Proc") private(set) package var proc: [Atom: Processor]
    @TLAName("Dir") private(set) package var dir: Directory
    @TLAName("MemData") private(set) package var memData: Atom
    @TLAName("UniMsg") private(set) package var uniMsg: [Atom: Message]
    @TLAName("InvMsg") private(set) package var invMsg: [Atom: Signal]
    @TLAName("RpMsg") private(set) package var rpMsg: [Atom: Signal]
    @TLAName("WbMsg") private(set) package var wbMsg: Message
    @TLAName("ShWbMsg") private(set) package var shWbMsg: Message
    @TLAName("NakcMsg") private(set) package var nakcMsg: Signal
    @TLAName("CurrData") private(set) package var currData: Atom
    @TLAName("PrevData") private(set) package var prevData: Atom
    @TLAName("PendReqSrc") private(set) package var pendReqSrc: Atom
    @TLAName("PendReqCmd") private(set) package var pendReqCmd: Atom
    @TLAName("Collecting") private(set) package var collecting: Bool = false
    @TLAName("FwdCmd") private(set) package var fwdCmd: String
    @TLAName("FwdSrc") private(set) package var fwdSrc: Atom

    init(nodes: Set<Atom>, data: Set<Atom>, undefined: Atom) {
        self.nodes = nodes
        self.data = data
        self.undefined = undefined
        home = anyOf(nodes)
        proc = Dictionary(uniqueKeysWithValues: nodes.map { node in
            (node, Processor(ProcCmd: "NODE_None", InvMarked: false, CacheState: "CACHE_I", CacheData: undefined))
        })
        dir = Directory(Pending: false, Local: false, Dirty: false, HeadVld: false, HeadPtr: undefined,
            ShrVld: false, ShrSet: Set<Atom>(), InvSet: Set<Atom>())
        memData = anyOf(data)
        uniMsg = Dictionary(uniqueKeysWithValues: nodes.map { node in
            (node, Message(Cmd: "UNI_None", Proc: undefined, Data: undefined))
        })
        invMsg = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, Signal(Cmd: "INV_None")) })
        rpMsg = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, Signal(Cmd: "RP_None")) })
        wbMsg = Message(Cmd: "WB_None", Proc: undefined, Data: undefined)
        shWbMsg = Message(Cmd: "SHWB_None", Proc: undefined, Data: undefined)
        nakcMsg = Signal(Cmd: "NAKC_None")
        currData = memData
        prevData = memData
        pendReqSrc = undefined
        pendReqCmd = undefined
        fwdCmd = "UNI_None"
        fwdSrc = undefined
    }

    @Assumption var undefinedIsDistinct: Bool { !nodes.contains(undefined) && !data.contains(undefined) }
    @Assumption var disjointNonemptyDomains: Bool {
        nodes.intersection(data).isEmpty && !nodes.isEmpty && !data.isEmpty
    }

    static let requests = Set(["Get", "GetX"])
    static let unicastRequests = Set(["UNI_Get", "UNI_GetX"])
    static let invalidOrShared = Set(["CACHE_I", "CACHE_S"])
    static let unicastCommands = Set(["UNI_None", "UNI_Get", "UNI_GetX", "UNI_Put", "UNI_PutX", "UNI_Nak"])

    var nodeOrUndefined: Set<Atom> { nodes.union(Set([undefined])) }
    var dataOrUndefined: Set<Atom> { data.union(Set([undefined])) }

    @TLAName("Store") @Action mutating func store(@In(\Self.nodes) src: Atom, @In(\Self.data) value: Atom) throws {
        try require(proc[src]!.CacheState == "CACHE_E")
        proc[src]!.CacheData = value
        currData = value
    }

    @TLAName("PI_Remote") @Action mutating func piRemote(@In(\Self.nodes) src: Atom, @In(Self.requests) kind: String) throws {
        try require(src != home && proc[src]!.ProcCmd == "NODE_None" && proc[src]!.CacheState == "CACHE_I")
        proc[src]!.ProcCmd = (kind == "Get" ? "NODE_Get" : "NODE_GetX")
        uniMsg[src] = Message(Cmd: (kind == "Get" ? "UNI_Get" : "UNI_GetX"), Proc: home, Data: undefined)
    }

    @TLAName("PI_Local_Get_Get") @Action mutating func piLocalGetGet() throws {
        try require(proc[home]!.ProcCmd == "NODE_None" && proc[home]!.CacheState == "CACHE_I")
        try require(!dir.Pending && dir.Dirty)
        proc[home]!.ProcCmd = "NODE_Get"
        dir.Pending = true
        uniMsg[home] = Message(Cmd: "UNI_Get", Proc: dir.HeadPtr, Data: undefined)
        fwdCmd = (dir.HeadPtr != home ? "UNI_Get" : fwdCmd)
        pendReqSrc = home
        pendReqCmd = Atom.second(Text.get)
        collecting = false
    }

    @TLAName("PI_Local_GetX_GetX") @Action mutating func piLocalGetXGetX() throws {
        try require(proc[home]!.ProcCmd == "NODE_None" && Self.invalidOrShared.contains(proc[home]!.CacheState))
        try require(!dir.Pending && dir.Dirty)
        proc[home]!.ProcCmd = "NODE_GetX"
        dir.Pending = true
        uniMsg[home] = Message(Cmd: "UNI_GetX", Proc: dir.HeadPtr, Data: undefined)
        fwdCmd = (dir.HeadPtr != home ? "UNI_GetX" : fwdCmd)
        pendReqSrc = home
        pendReqCmd = Atom.second(Text.getX)
        collecting = false
    }

    @TLAName("PI_Local_Get_Put") @Action mutating func piLocalGetPut() throws {
        try require(proc[home]!.ProcCmd == "NODE_None" && proc[home]!.CacheState == "CACHE_I")
        try require(!dir.Pending && !dir.Dirty)
        dir.Local = true
        proc[home] = Processor(ProcCmd: "NODE_None", InvMarked: false,
            CacheState: (proc[home]!.InvMarked ? "CACHE_I" : "CACHE_S"),
            CacheData: (proc[home]!.InvMarked ? undefined : memData))
    }

    @TLAName("PI_Local_GetX_PutX") @Action mutating func piLocalGetXPutX() throws {
        try require(proc[home]!.ProcCmd == "NODE_None" && Self.invalidOrShared.contains(proc[home]!.CacheState))
        try require(!dir.Pending && !dir.Dirty)
        proc[home] = Processor(ProcCmd: "NODE_None", InvMarked: false,
            CacheState: "CACHE_E",
            CacheData: memData)
        if dir.HeadVld {
            let invalidate = nodes.filter { p in p != home && ((dir.ShrVld && dir.ShrSet.contains(p)) || dir.HeadPtr == p) }
            invMsg = Dictionary(uniqueKeysWithValues: nodes.map { p in
                (p, Signal(Cmd: invalidate.contains(p) ? "INV_Inv" : "INV_None"))
            })
            dir = Directory(Pending: true, Local: true, Dirty: true, HeadVld: false, HeadPtr: undefined, ShrVld: false, ShrSet: Set<Atom>(), InvSet: invalidate)
            pendReqSrc = home
            collecting = true
            prevData = currData
        } else {
            dir.Local = true
            dir.Dirty = true
        }
    }

    @TLAName("PI_Remote_PutX") @Action mutating func piRemotePutX(@In(\Self.nodes) dst: Atom) throws {
        try require(dst != home && proc[dst]!.ProcCmd == "NODE_None" && proc[dst]!.CacheState == "CACHE_E")
        wbMsg = Message(Cmd: "WB_Wb", Proc: dst, Data: proc[dst]!.CacheData)
        proc[dst]!.CacheState = "CACHE_I"
        proc[dst]!.CacheData = undefined
    }

    @TLAName("PI_Local_PutX") @Action mutating func piLocalPutX() throws {
        try require(proc[home]!.ProcCmd == "NODE_None" && proc[home]!.CacheState == "CACHE_E")
        memData = proc[home]!.CacheData
        proc[home]!.CacheState = "CACHE_I"
        proc[home]!.CacheData = undefined
        dir.Dirty = false
        dir.Local = dir.Pending && dir.Local
    }

    @TLAName("PI_Remote_Replace") @Action mutating func piRemoteReplace(@In(\Self.nodes) src: Atom) throws {
        try require(src != home && proc[src]!.ProcCmd == "NODE_None" && proc[src]!.CacheState == "CACHE_S")
        proc[src]!.CacheState = "CACHE_I"
        proc[src]!.CacheData = undefined
        rpMsg[src]!.Cmd = "RP_Replace"
    }

    @TLAName("PI_Local_Replace") @Action mutating func piLocalReplace() throws {
        try require(proc[home]!.ProcCmd == "NODE_None" && proc[home]!.CacheState == "CACHE_S")
        dir.Local = false
        proc[home]!.CacheState = "CACHE_I"
        proc[home]!.CacheData = undefined
    }

    @TLAName("NI_Nak") @Action mutating func niNak(@In(\Self.nodes) dst: Atom) throws {
        try require(uniMsg[dst]!.Cmd == "UNI_Nak")
        uniMsg[dst] = Message(Cmd: "UNI_None", Proc: undefined, Data: undefined)
        proc[dst]!.ProcCmd = "NODE_None"
        proc[dst]!.InvMarked = false
    }

    @TLAName("NI_Nak_Clear") @Action mutating func niNakClear() throws {
        try require(nakcMsg.Cmd == "NAKC_Nakc")
        nakcMsg.Cmd = "NAKC_None"
        dir.Pending = false
    }

    @TLAName("NI_Local_Get_Nak") @Action mutating func niLocalGetNak(@In(\Self.nodes) src: Atom) throws {
        try require(src != home && uniMsg[src]!.Cmd == "UNI_Get" && uniMsg[src]!.Proc == home)
        try require(rpMsg[src]!.Cmd != "RP_Replace")
        try require(dir.Pending || (dir.Dirty && dir.Local && proc[home]!.CacheState != "CACHE_E") || (dir.Dirty && !dir.Local && dir.HeadPtr == src))
        uniMsg[src] = Message(Cmd: "UNI_Nak", Proc: home, Data: undefined)
    }

    @TLAName("NI_Local_Get_Get") @Action mutating func niLocalGetGet(@In(\Self.nodes) src: Atom) throws {
        try require(src != home && uniMsg[src]!.Cmd == "UNI_Get" && uniMsg[src]!.Proc == home)
        try require(rpMsg[src]!.Cmd != "RP_Replace")
        try require(!dir.Pending && dir.Dirty && !dir.Local && dir.HeadPtr != src)
        dir.Pending = true
        uniMsg[src] = Message(Cmd: "UNI_Get", Proc: dir.HeadPtr, Data: undefined)
        fwdCmd = (dir.HeadPtr != home ? "UNI_Get" : fwdCmd)
        pendReqSrc = src
        pendReqCmd = Atom.second(Text.get)
        collecting = false
    }

    @TLAName("NI_Local_GetX_Nak") @Action mutating func niLocalGetXNak(@In(\Self.nodes) src: Atom) throws {
        try require(src != home && uniMsg[src]!.Cmd == "UNI_GetX" && uniMsg[src]!.Proc == home)
        try require(dir.Pending || (dir.Dirty && dir.Local && proc[home]!.CacheState != "CACHE_E") || (dir.Dirty && !dir.Local && dir.HeadPtr == src))
        uniMsg[src] = Message(Cmd: "UNI_Nak", Proc: home, Data: undefined)
    }

    @TLAName("NI_Local_GetX_GetX") @Action mutating func niLocalGetXGetX(@In(\Self.nodes) src: Atom) throws {
        try require(src != home && uniMsg[src]!.Cmd == "UNI_GetX" && uniMsg[src]!.Proc == home)
        try require(!dir.Pending && dir.Dirty && !dir.Local && dir.HeadPtr != src)
        dir.Pending = true
        uniMsg[src] = Message(Cmd: "UNI_GetX", Proc: dir.HeadPtr, Data: undefined)
        fwdCmd = (dir.HeadPtr != home ? "UNI_GetX" : fwdCmd)
        pendReqSrc = src
        pendReqCmd = Atom.second(Text.getX)
        collecting = false
    }

    @TLAName("NI_Local_Get_Put") @Action mutating func niLocalGetPut(@In(\Self.nodes) src: Atom) throws {
        try require(src != home && uniMsg[src]!.Cmd == "UNI_Get" && uniMsg[src]!.Proc == home)
        try require(rpMsg[src]!.Cmd != "RP_Replace" && !dir.Pending)
        try require(!dir.Dirty || (dir.Local && proc[home]!.CacheState == "CACHE_E"))
        if dir.Dirty {
            memData = proc[home]!.CacheData
            proc[home]!.CacheState = "CACHE_S"
            uniMsg[src] = Message(Cmd: "UNI_Put", Proc: home, Data: proc[home]!.CacheData)
            dir.Dirty = false
            dir.HeadVld = true
            dir.HeadPtr = src
        } else {
            uniMsg[src] = Message(Cmd: "UNI_Put", Proc: home, Data: memData)
            if dir.HeadVld {
                dir.ShrVld = true
                dir.InvSet = dir.ShrSet.union(Set([src]))
                dir.ShrSet.insert(src)
            } else {
                dir.HeadVld = true
                dir.HeadPtr = src
            }
        }
    }

    @TLAName("NI_Remote_Nak") @Action mutating func niRemoteNak(@In(\Self.nodes) src: Atom, @In(\Self.nodes) dst: Atom) throws {
        try require(src != dst && dst != home && Self.unicastRequests.contains(uniMsg[src]!.Cmd))
        try require(uniMsg[src]!.Proc == dst && proc[dst]!.CacheState != "CACHE_E")
        uniMsg[src] = Message(Cmd: "UNI_Nak", Proc: dst, Data: undefined)
        nakcMsg.Cmd = "NAKC_Nakc"
        fwdCmd = "UNI_None"
        fwdSrc = src
    }

    @TLAName("NI_Remote_Get_Put") @Action mutating func niRemoteGetPut(@In(\Self.nodes) src: Atom, @In(\Self.nodes) dst: Atom) throws {
        try require(src != dst && dst != home && uniMsg[src]!.Cmd == "UNI_Get")
        try require(uniMsg[src]!.Proc == dst && proc[dst]!.CacheState == "CACHE_E")
        uniMsg[src] = Message(Cmd: "UNI_Put", Proc: dst, Data: proc[dst]!.CacheData)
        if src != home {
            shWbMsg = Message(Cmd: "SHWB_ShWb", Proc: src, Data: proc[dst]!.CacheData)
        }
        proc[dst]!.CacheState = "CACHE_S"
        fwdCmd = "UNI_None"
        fwdSrc = src
    }

    @TLAName("NI_Remote_GetX_PutX") @Action mutating func niRemoteGetXPutX(@In(\Self.nodes) src: Atom, @In(\Self.nodes) dst: Atom) throws {
        try require(src != dst && dst != home && uniMsg[src]!.Cmd == "UNI_GetX")
        try require(uniMsg[src]!.Proc == dst && proc[dst]!.CacheState == "CACHE_E")
        uniMsg[src] = Message(Cmd: "UNI_PutX", Proc: dst, Data: proc[dst]!.CacheData)
        if src != home {
            shWbMsg = Message(Cmd: "SHWB_FAck", Proc: src, Data: undefined)
        }
        proc[dst]!.CacheState = "CACHE_I"
        proc[dst]!.CacheData = undefined
        fwdCmd = "UNI_None"
        fwdSrc = src
    }

    @TLAName("NI_Local_GetX_PutX") @Action mutating func niLocalGetXPutX(@In(\Self.nodes) src: Atom) throws {
        try require(src != home && uniMsg[src]!.Cmd == "UNI_GetX" && uniMsg[src]!.Proc == home)
        try require(!dir.Pending && (!dir.Dirty || (dir.Local && proc[home]!.CacheState == "CACHE_E")))
        if dir.Dirty {
            uniMsg[src] = Message(Cmd: "UNI_PutX", Proc: home, Data: proc[home]!.CacheData)
            proc[home]!.CacheState = "CACHE_I"
            proc[home]!.CacheData = undefined
        } else {
            uniMsg[src] = Message(Cmd: "UNI_PutX", Proc: home, Data: memData)
            let noOtherSharers = !dir.HeadVld || (dir.HeadPtr == src && dir.ShrSet.subtracting(Set([src])).isEmpty)
            if dir.Local || noOtherSharers {
                proc[home]!.CacheState = "CACHE_I"
                proc[home]!.CacheData = undefined
            }
            if dir.Local && proc[home]!.ProcCmd == "NODE_Get" {
                proc[home]!.InvMarked = true
            }
            if !noOtherSharers {
                let invalidate = nodes.filter { p in p != home && p != src && ((dir.ShrVld && dir.ShrSet.contains(p)) || (dir.HeadVld && dir.HeadPtr == p)) }
                invMsg = Dictionary(uniqueKeysWithValues: nodes.map { p in
                    (p, Signal(Cmd: invalidate.contains(p) ? "INV_Inv" : "INV_None"))
                })
                dir.InvSet = invalidate
                dir.Pending = true
                pendReqSrc = src
                pendReqCmd = Atom.second(Text.getX)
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

    @TLAName("NI_Local_Put") @Action mutating func niLocalPut() throws {
        try require(uniMsg[home]!.Cmd == "UNI_Put")
        proc[home] = Processor(ProcCmd: "NODE_None", InvMarked: false,
            CacheState: (proc[home]!.InvMarked ? "CACHE_I" : "CACHE_S"),
            CacheData: (proc[home]!.InvMarked ? undefined : uniMsg[home]!.Data))
        dir.Dirty = false
        memData = uniMsg[home]!.Data
        dir.Pending = false
        dir.Local = true
        uniMsg[home] = Message(Cmd: "UNI_None", Proc: undefined, Data: undefined)
    }

    @TLAName("NI_Remote_Put") @Action mutating func niRemotePut(@In(\Self.nodes) dst: Atom) throws {
        try require(dst != home)
        try require(uniMsg[dst]!.Cmd == "UNI_Put")
        proc[dst] = Processor(ProcCmd: "NODE_None", InvMarked: false,
            CacheState: (proc[dst]!.InvMarked ? "CACHE_I" : "CACHE_S"),
            CacheData: (proc[dst]!.InvMarked ? undefined : uniMsg[dst]!.Data))
        uniMsg[dst] = Message(Cmd: "UNI_None", Proc: undefined, Data: undefined)
    }

    @TLAName("NI_Local_PutXAcksDone") @Action mutating func niLocalPutXAcksDone() throws {
        try require(uniMsg[home]!.Cmd == "UNI_PutX")
        proc[home] = Processor(ProcCmd: "NODE_None", InvMarked: false,
            CacheState: "CACHE_E",
            CacheData: uniMsg[home]!.Data)
        dir.HeadVld = false
        dir.HeadPtr = undefined
        dir.Pending = false
        dir.Local = true
        uniMsg[home] = Message(Cmd: "UNI_None", Proc: undefined, Data: undefined)
    }

    @TLAName("NI_Remote_PutX") @Action mutating func niRemotePutX(@In(\Self.nodes) dst: Atom) throws {
        try require(dst != home)
        try require(uniMsg[dst]!.Cmd == "UNI_PutX")
        try require(proc[dst]!.ProcCmd == "NODE_GetX")
        proc[dst] = Processor(ProcCmd: "NODE_None", InvMarked: false,
            CacheState: "CACHE_E",
            CacheData: uniMsg[dst]!.Data)
        uniMsg[dst] = Message(Cmd: "UNI_None", Proc: undefined, Data: undefined)
    }

    @TLAName("NI_Inv") @Action mutating func niInv(@In(\Self.nodes) dst: Atom) throws {
        try require(dst != home && invMsg[dst]!.Cmd == "INV_Inv")
        invMsg[dst]!.Cmd = "INV_InvAck"
        proc[dst]!.CacheState = "CACHE_I"
        proc[dst]!.CacheData = undefined
        proc[dst]!.InvMarked = proc[dst]!.ProcCmd == "NODE_Get" || proc[dst]!.InvMarked
    }

    @TLAName("NI_InvAck") @Action mutating func niInvAck(@In(\Self.nodes) src: Atom) throws {
        try require(src != home && invMsg[src]!.Cmd == "INV_InvAck")
        try require(dir.Pending && dir.InvSet.contains(src))
        if dir.InvSet.subtracting(Set([src])).isEmpty {
            dir.Pending = false
            dir.Local = dir.Local && dir.Dirty
            collecting = false
        }
        dir.InvSet.remove(src)
        invMsg[src]!.Cmd = "INV_None"
    }

    @TLAName("NI_Wb") @Action mutating func niWb() throws {
        try require(wbMsg.Cmd == "WB_Wb")
        memData = wbMsg.Data
        wbMsg = Message(Cmd: "WB_None", Proc: undefined, Data: undefined)
        dir.Dirty = false
        dir.HeadVld = false
        dir.HeadPtr = undefined
    }

    @TLAName("NI_FAck") @Action mutating func niFAck() throws {
        try require(shWbMsg.Cmd == "SHWB_FAck")
        dir.Pending = false
        dir.HeadPtr = (dir.Dirty ? shWbMsg.Proc : dir.HeadPtr)
        shWbMsg = Message(Cmd: "SHWB_None", Proc: undefined, Data: undefined)
    }

    @TLAName("NI_ShWb") @Action mutating func niShWb() throws {
        try require(shWbMsg.Cmd == "SHWB_ShWb")
        dir.Pending = false
        dir.Dirty = false
        dir.ShrVld = true
        dir.InvSet = dir.ShrSet.union(Set([shWbMsg.Proc]))
        dir.ShrSet.insert(shWbMsg.Proc)
        memData = shWbMsg.Data
        shWbMsg = Message(Cmd: "SHWB_None", Proc: undefined, Data: undefined)
    }

    @TLAName("NI_Replace") @Action mutating func niReplace(@In(\Self.nodes) src: Atom) throws {
        try require(rpMsg[src]!.Cmd == "RP_Replace")
        rpMsg[src]!.Cmd = "RP_None"
        if dir.ShrVld {
            dir.ShrSet.remove(src)
            dir.InvSet.remove(src)
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        nodes.contains(home) && Set(proc.keys) == nodes
            && nodes.allSatisfy { n in
                Set<String>(["NODE_None", "NODE_Get", "NODE_GetX"]).contains(proc[n]!.ProcCmd)
                    && Set<String>(["CACHE_I", "CACHE_S", "CACHE_E"]).contains(proc[n]!.CacheState)
                    && dataOrUndefined.contains(proc[n]!.CacheData)
            }
            && nodeOrUndefined.contains(dir.HeadPtr) && dir.ShrSet.isSubset(of: nodes) && dir.InvSet.isSubset(of: nodes)
            && data.contains(memData) && data.contains(currData) && data.contains(prevData)
            && Set(uniMsg.keys) == nodes && Set(invMsg.keys) == nodes && Set(rpMsg.keys) == nodes
            && nodes.allSatisfy { n in
                Self.unicastCommands.contains(uniMsg[n]!.Cmd) && nodeOrUndefined.contains(uniMsg[n]!.Proc)
                    && dataOrUndefined.contains(uniMsg[n]!.Data)
                    && Set<String>(["INV_None", "INV_Inv", "INV_InvAck"]).contains(invMsg[n]!.Cmd)
                    && Set<String>(["RP_None", "RP_Replace"]).contains(rpMsg[n]!.Cmd)
            }
            && Set<String>(["WB_None", "WB_Wb"]).contains(wbMsg.Cmd)
                && nodeOrUndefined.contains(wbMsg.Proc) && dataOrUndefined.contains(wbMsg.Data)
            && Set<String>(["SHWB_None", "SHWB_ShWb", "SHWB_FAck"]).contains(shWbMsg.Cmd)
                && nodeOrUndefined.contains(shWbMsg.Proc) && dataOrUndefined.contains(shWbMsg.Data)
            && Set<String>(["NAKC_None", "NAKC_Nakc"]).contains(nakcMsg.Cmd)
            && nodeOrUndefined.contains(pendReqSrc) && nodeOrUndefined.contains(fwdSrc)
            && Set<Atom>([Atom.second(Text.uniNone), Atom.second(Text.get), Atom.second(Text.getX), Atom.second(Text.put), Atom.second(Text.putX), Atom.second(Text.nak)]).union(Set([undefined])).contains(pendReqCmd)
                && Self.unicastCommands.contains(fwdCmd)
    }

    @TLAName("CacheStateProp") @Invariant var cacheState: Bool {
        nodes.allSatisfy { p in nodes.allSatisfy { q in
            p == q || proc[p]!.CacheState != "CACHE_E" || proc[q]!.CacheState != "CACHE_E"
        } }
    }
    @TLAName("CacheDataProp") @Invariant var cacheData: Bool {
        nodes.allSatisfy { p in
            (proc[p]!.CacheState != "CACHE_E" || proc[p]!.CacheData == currData)
                && (proc[p]!.CacheState != "CACHE_S" || proc[p]!.CacheData == (collecting ? prevData : currData))
        }
    }
    @TLAName("MemDataProp") @Invariant var memoryData: Bool { dir.Dirty || memData == currData }
    @TLAName("Lemma_1") @Invariant var lemma1: Bool {
        nodes.allSatisfy { dst in proc[dst]!.CacheState != "CACHE_E" ||
            (dir.Dirty && wbMsg.Cmd != "WB_Wb" && shWbMsg.Cmd != "SHWB_ShWb" && uniMsg[home]!.Cmd != "UNI_Put"
                && nodes.allSatisfy { p in p == dst || proc[p]!.CacheState != "CACHE_E" }
                && nodes.allSatisfy { q in uniMsg[q]!.Cmd != "UNI_PutX" })
        }
    }
    @TLAName("Lemma_2") @Invariant var lemma2: Bool {
        nodes.allSatisfy { src in nodes.allSatisfy { dst in
            src == dst || dst == home || uniMsg[src]!.Cmd != "UNI_Get" || uniMsg[src]!.Proc != dst
                || (dir.Pending && !dir.Local && pendReqSrc == src && fwdCmd == "UNI_Get")
        } }
    }
    @TLAName("Lemma_3") @Invariant var lemma3: Bool {
        nodes.allSatisfy { src in nodes.allSatisfy { dst in
            src == dst || dst == home || uniMsg[src]!.Cmd != "UNI_GetX" || uniMsg[src]!.Proc != dst
                || (dir.Pending && !dir.Local && pendReqSrc == src && fwdCmd == "UNI_GetX")
        } }
    }
    @TLAName("Lemma_4") @Invariant var lemma4: Bool {
        nodes.allSatisfy { p in p == home || invMsg[p]!.Cmd != "INV_InvAck" ||
            (dir.Pending && collecting && nakcMsg.Cmd == "NAKC_None" && shWbMsg.Cmd == "SHWB_None"
                && nodes.allSatisfy { q in
                    (!Self.unicastRequests.contains(uniMsg[q]!.Cmd) || uniMsg[q]!.Proc == home)
                        && (uniMsg[q]!.Cmd != "UNI_PutX" || (uniMsg[q]!.Proc == home && pendReqSrc == q))
                })
        }
    }
    @TLAName("Lemma_5") @Invariant var lemma5: Bool {
        nodes.allSatisfy { p in proc[p]!.CacheState != "CACHE_E" || proc[p]!.CacheData == currData }
    }

    @Symmetry var cacheSymmetry: (Set<Atom>, Set<Atom>) { (nodes, data) }
}

package enum FlashWithMutexChecks {
    package typealias Run = FlashWithMutexModel.Machine.ValidationScenario

    package static var apFlashWithMutex: Run {
        get throws {
            try .run("APFlashWithMutex",
                     configuration: .init(nodes: [.second(.n1), .second(.n2)], data: [.second(.d1), .second(.d2)], undefined: .second(.undefined)),
                     checking: [.TypeOK, .CacheStateProp, .CacheDataProp, .MemDataProp, .Lemma_1, .Lemma_2, .Lemma_3, .Lemma_4, .Lemma_5])
        }
    }

    package static var mcFlashWithMutex: Run {
        get throws {
            try .run("MCFlashWithMutex",
                     configuration: .init(nodes: [.first(.n1), .first(.n2)], data: [.first(.d1), .first(.d2)], undefined: .first(.undefined)),
                     checking: [.TypeOK, .CacheStateProp, .CacheDataProp, .MemDataProp, .Lemma_1, .Lemma_2, .Lemma_3, .Lemma_4, .Lemma_5],
                     symmetry: .cacheSymmetry)
        }
    }

    package static var scenarios: [Run] { get throws { try [apFlashWithMutex, mcFlashWithMutex] } }
}
