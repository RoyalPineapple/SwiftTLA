// FLASH coordinates cache reads, exclusive writes and invalidations through a home directory.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/FlashProtocol/FlashWithMutex.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum FlashWithMutexModel {
    package enum Symbol: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case n1, n2, d1, d2, undefined = "Undefined"
        package static let finiteValues = allCases
        package static var defaultValue: Self { .undefined }
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum Text: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case n1, n2, d1, d2, undefined = "Undefined"
        case uniNone = "UNI_None", get = "UNI_Get", getX = "UNI_GetX"
        case put = "UNI_Put", putX = "UNI_PutX", nak = "UNI_Nak"
        package static let finiteValues = allCases
        package static var defaultValue: Self { .undefined }
        package var tlaValue: TLAValue { .string(rawValue) }
    }

    package typealias Atom = OneOf<Symbol, Text>

    package struct Processor: Hashable, Sendable, FormalCollectionElement {
        package let ProcCmd: FormalString
        package let InvMarked: Bool
        package let CacheState: FormalString
        package let CacheData: Atom
    }

    package struct Directory: Hashable, Sendable, FormalCollectionElement {
        package let Pending: Bool
        package let Local: Bool
        package let Dirty: Bool
        package let HeadVld: Bool
        package let HeadPtr: Atom
        package let ShrVld: Bool
        package let ShrSet: FormalSet<Atom>
        package let InvSet: FormalSet<Atom>
    }

    package struct Message: Hashable, Sendable, FormalCollectionElement {
        package let Cmd: FormalString
        package let Proc: Atom
        package let Data: Atom
    }

    package struct Signal: Hashable, Sendable, FormalCollectionElement {
        package let Cmd: FormalString
    }

    package struct Configuration {
        @TLADomain(FormalSet<FormalSet<Atom>>([FormalSet<Atom>([Atom.first(Symbol.n1), Atom.first(Symbol.n2)]), FormalSet<Atom>([Atom.second(Text.n1), Atom.second(Text.n2)])])) package let nodes: FormalSet<Atom>
        @TLADomain(FormalSet<FormalSet<Atom>>([FormalSet<Atom>([Atom.first(Symbol.d1), Atom.first(Symbol.d2)]), FormalSet<Atom>([Atom.second(Text.d1), Atom.second(Text.d2)])])) package let data: FormalSet<Atom>
        @TLADomain(FormalSet<Atom>([Atom.first(Symbol.undefined), Atom.second(Text.undefined)])) package let undefined: Atom
    }

    package struct State {
        @TLAName("Home") package var home: Atom
        @TLAName("Proc") package var proc: FormalDictionary<Atom, Processor>
        @TLAName("Dir") package var dir: Directory
        @TLAName("MemData") package var memData: Atom
        @TLAName("UniMsg") package var uniMsg: FormalDictionary<Atom, Message>
        @TLAName("InvMsg") package var invMsg: FormalDictionary<Atom, Signal>
        @TLAName("RpMsg") package var rpMsg: FormalDictionary<Atom, Signal>
        @TLAName("WbMsg") package var wbMsg: Message
        @TLAName("ShWbMsg") package var shWbMsg: Message
        @TLAName("NakcMsg") package var nakcMsg: Signal
        @TLAName("CurrData") package var currData: Atom
        @TLAName("PrevData") package var prevData: Atom
        @TLAName("PendReqSrc") package var pendReqSrc: Atom
        @TLAName("PendReqCmd") package var pendReqCmd: Atom
        @TLAName("Collecting") package var collecting: Bool = false
        @TLAName("FwdCmd") package var fwdCmd: FormalString
        @TLAName("FwdSrc") package var fwdSrc: Atom
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Store") case store(src: Atom, value: Atom)
        @TLAName("PI_Remote") case piRemote(src: Atom, kind: FormalString)
        @TLAName("PI_Local_Get_Get") case piLocalGetGet
        @TLAName("PI_Local_GetX_GetX") case piLocalGetXGetX
        @TLAName("PI_Local_Get_Put") case piLocalGetPut
        @TLAName("PI_Local_GetX_PutX") case piLocalGetXPutX
        @TLAName("PI_Remote_PutX") case piRemotePutX(dst: Atom)
        @TLAName("PI_Local_PutX") case piLocalPutX
        @TLAName("PI_Remote_Replace") case piRemoteReplace(src: Atom)
        @TLAName("PI_Local_Replace") case piLocalReplace
        @TLAName("NI_Nak") case niNak(dst: Atom)
        @TLAName("NI_Nak_Clear") case niNakClear
        @TLAName("NI_Local_Get_Nak") case niLocalGetNak(src: Atom)
        @TLAName("NI_Local_Get_Get") case niLocalGetGet(src: Atom)
        @TLAName("NI_Local_GetX_Nak") case niLocalGetXNak(src: Atom)
        @TLAName("NI_Local_GetX_GetX") case niLocalGetXGetX(src: Atom)
        @TLAName("NI_Local_Get_Put") case niLocalGetPut(src: Atom)
        @TLAName("NI_Remote_Nak") case niRemoteNak(src: Atom, dst: Atom)
        @TLAName("NI_Remote_Get_Put") case niRemoteGetPut(src: Atom, dst: Atom)
        @TLAName("NI_Remote_GetX_PutX") case niRemoteGetXPutX(src: Atom, dst: Atom)
        @TLAName("NI_Local_GetX_PutX") case niLocalGetXPutX(src: Atom)
        @TLAName("NI_Local_Put") case niLocalPut
        @TLAName("NI_Remote_Put") case niRemotePut(dst: Atom)
        @TLAName("NI_Local_PutXAcksDone") case niLocalPutXAcksDone
        @TLAName("NI_Remote_PutX") case niRemotePutX(dst: Atom)
        @TLAName("NI_Inv") case niInv(dst: Atom)
        @TLAName("NI_InvAck") case niInvAck(src: Atom)
        @TLAName("NI_Wb") case niWb
        @TLAName("NI_FAck") case niFAck
        @TLAName("NI_ShWb") case niShWb
        @TLAName("NI_Replace") case niReplace(src: Atom)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "FlashWithMutex") { (scope: SpecificationScope, config: Configuration.Fields) in
            let nodes = config.nodes
            let data = config.data
            let undefined = config.undefined
            Assume(!nodes.contains(undefined) && !data.contains(undefined))
            Assume(nodes.intersection(data).isEmpty && !nodes.isEmpty && !data.isEmpty)

            let state = State.initially(in: scope,
                home: .oneOf(nodes),
                proc: .value(FormalDictionary<Atom, Processor>.mapping(over: nodes) { _ in
                Processor.expression(ProcCmd: Expr<FormalString>("NODE_None"), InvMarked: false, CacheState: Expr<FormalString>("CACHE_I"), CacheData: undefined)
            }),
                dir: .value(Directory.expression(
                Pending: false, Local: false, Dirty: false, HeadVld: false, HeadPtr: undefined,
                ShrVld: false, ShrSet: FormalSet<Atom>(), InvSet: FormalSet<Atom>())),
                memData: .oneOf(data),
                uniMsg: .value(FormalDictionary<Atom, Message>.mapping(over: nodes) { _ in
                Message.expression(Cmd: Expr<FormalString>("UNI_None"), Proc: undefined, Data: undefined)
            }),
                invMsg: .value(FormalDictionary<Atom, Signal>.mapping(over: nodes) { _ in Signal.expression(Cmd: Expr<FormalString>("INV_None")) }),
                rpMsg: .value(FormalDictionary<Atom, Signal>.mapping(over: nodes) { _ in Signal.expression(Cmd: Expr<FormalString>("RP_None")) }),
                wbMsg: .value(Message.expression(Cmd: Expr<FormalString>("WB_None"), Proc: undefined, Data: undefined)),
                shWbMsg: .value(Message.expression(Cmd: Expr<FormalString>("SHWB_None"), Proc: undefined, Data: undefined)),
                nakcMsg: .value(Signal.expression(Cmd: Expr<FormalString>("NAKC_None"))),
                currData: .value(State.initial(\.memData)),
                prevData: .value(State.initial(\.memData)),
                pendReqSrc: .value(undefined),
                pendReqCmd: .value(undefined),
                fwdCmd: .value(Expr<FormalString>("UNI_None")),
                fwdSrc: .value(undefined))

            let requests = Set<String>(["Get", "GetX"])
            let unicastRequests = Set<FormalString>(["UNI_Get", "UNI_GetX"])
            let invalidOrShared = Set<FormalString>(["CACHE_I", "CACHE_S"])

            Do(Action.Label.store, over: nodes, data) { src, value in
                Guard(state.proc[src].CacheState == "CACHE_E")
                state.proc[src].CacheData.set(value)
                state.currData.set(value)
            }

            Do(Action.Label.piRemote, over: nodes, requests) { src, kind in
                Guard(src != state.home && state.proc[src].ProcCmd == "NODE_None" && state.proc[src].CacheState == "CACHE_I")
                state.proc[src].ProcCmd.set(If(kind == "Get", then: "NODE_Get", else: "NODE_GetX"))
                state.uniMsg[src].set(Message.expression(Cmd: If(kind == "Get", then: "UNI_Get", else: "UNI_GetX"), Proc: state.home, Data: undefined))
            }

            Do(Action.Label.piLocalGetGet) {
                Guard(state.proc[state.home].ProcCmd == "NODE_None" && state.proc[state.home].CacheState == "CACHE_I")
                Guard(!state.dir.Pending && state.dir.Dirty)
                state.proc[state.home].ProcCmd.set("NODE_Get")
                state.dir.Pending.set(true)
                state.uniMsg[state.home].set(Message.expression(Cmd: Expr<FormalString>("UNI_Get"), Proc: state.dir.HeadPtr, Data: undefined))
                state.fwdCmd.set(If(state.dir.HeadPtr != state.home, then: "UNI_Get", else: state.fwdCmd))
                state.pendReqSrc.set(state.home)
                state.pendReqCmd.set(Atom.second(Text.get))
                state.collecting.set(false)
            }

            Do(Action.Label.piLocalGetXGetX) {
                Guard(state.proc[state.home].ProcCmd == "NODE_None" && invalidOrShared.contains(state.proc[state.home].CacheState))
                Guard(!state.dir.Pending && state.dir.Dirty)
                state.proc[state.home].ProcCmd.set("NODE_GetX")
                state.dir.Pending.set(true)
                state.uniMsg[state.home].set(Message.expression(Cmd: Expr<FormalString>("UNI_GetX"), Proc: state.dir.HeadPtr, Data: undefined))
                state.fwdCmd.set(If(state.dir.HeadPtr != state.home, then: "UNI_GetX", else: state.fwdCmd))
                state.pendReqSrc.set(state.home)
                state.pendReqCmd.set(Atom.second(Text.getX))
                state.collecting.set(false)
            }

            Do(Action.Label.piLocalGetPut) {
                Guard(state.proc[state.home].ProcCmd == "NODE_None" && state.proc[state.home].CacheState == "CACHE_I")
                Guard(!state.dir.Pending && !state.dir.Dirty)
                state.dir.Local.set(true)
                state.proc[state.home].set(Processor.expression(ProcCmd: Expr<FormalString>("NODE_None"), InvMarked: false, CacheState: If(state.proc[state.home].InvMarked, then: "CACHE_I", else: "CACHE_S"), CacheData: If(state.proc[state.home].InvMarked, then: undefined, else: state.memData)))
            }

            Do(Action.Label.piLocalGetXPutX) {
                Guard(state.proc[state.home].ProcCmd == "NODE_None" && invalidOrShared.contains(state.proc[state.home].CacheState))
                Guard(!state.dir.Pending && !state.dir.Dirty)
                state.proc[state.home].set(Processor.expression(ProcCmd: Expr<FormalString>("NODE_None"), InvMarked: false, CacheState: Expr<FormalString>("CACHE_E"), CacheData: state.memData))
                If(state.dir.HeadVld) {
                    let invalidate = nodes.filter { p in p != state.home && ((state.dir.ShrVld && state.dir.ShrSet.contains(p)) || state.dir.HeadPtr == p) }
                    state.invMsg.set(FormalDictionary<Atom, Signal>.mapping(over: nodes) { p in Signal.expression(Cmd: If(invalidate.contains(p), then: "INV_Inv", else: "INV_None")) })
                    state.dir.set(Directory.expression(Pending: true, Local: true, Dirty: true, HeadVld: false, HeadPtr: undefined, ShrVld: false, ShrSet: FormalSet<Atom>(), InvSet: invalidate))
                    state.pendReqSrc.set(state.home)
                    state.collecting.set(true)
                    state.prevData.set(state.currData)
                } else: {
                    state.dir.Local.set(true)
                    state.dir.Dirty.set(true)
                }
            }

            Do(Action.Label.piRemotePutX, over: nodes) { dst in
                Guard(dst != state.home && state.proc[dst].ProcCmd == "NODE_None" && state.proc[dst].CacheState == "CACHE_E")
                state.wbMsg.set(Message.expression(Cmd: Expr<FormalString>("WB_Wb"), Proc: dst, Data: state.proc[dst].CacheData))
                state.proc[dst].CacheState.set("CACHE_I")
                state.proc[dst].CacheData.set(undefined)
            }

            Do(Action.Label.piLocalPutX) {
                Guard(state.proc[state.home].ProcCmd == "NODE_None" && state.proc[state.home].CacheState == "CACHE_E")
                state.memData.set(state.proc[state.home].CacheData)
                state.proc[state.home].CacheState.set("CACHE_I")
                state.proc[state.home].CacheData.set(undefined)
                state.dir.Dirty.set(false)
                state.dir.Local.set(state.dir.Pending && state.dir.Local)
            }

            Do(Action.Label.piRemoteReplace, over: nodes) { src in
                Guard(src != state.home && state.proc[src].ProcCmd == "NODE_None" && state.proc[src].CacheState == "CACHE_S")
                state.proc[src].CacheState.set("CACHE_I")
                state.proc[src].CacheData.set(undefined)
                state.rpMsg[src].Cmd.set("RP_Replace")
            }

            Do(Action.Label.piLocalReplace) {
                Guard(state.proc[state.home].ProcCmd == "NODE_None" && state.proc[state.home].CacheState == "CACHE_S")
                state.dir.Local.set(false)
                state.proc[state.home].CacheState.set("CACHE_I")
                state.proc[state.home].CacheData.set(undefined)
            }

            Do(Action.Label.niNak, over: nodes) { dst in
                Guard(state.uniMsg[dst].Cmd == "UNI_Nak")
                state.uniMsg[dst].set(Message.expression(Cmd: Expr<FormalString>("UNI_None"), Proc: undefined, Data: undefined))
                state.proc[dst].ProcCmd.set("NODE_None")
                state.proc[dst].InvMarked.set(false)
            }

            Do(Action.Label.niNakClear) {
                Guard(state.nakcMsg.Cmd == "NAKC_Nakc")
                state.nakcMsg.Cmd.set("NAKC_None")
                state.dir.Pending.set(false)
            }

            Do(Action.Label.niLocalGetNak, over: nodes) { src in
                Guard(src != state.home && state.uniMsg[src].Cmd == "UNI_Get" && state.uniMsg[src].Proc == state.home)
                Guard(state.rpMsg[src].Cmd != "RP_Replace")
                Guard(state.dir.Pending || (state.dir.Dirty && state.dir.Local && state.proc[state.home].CacheState != "CACHE_E") || (state.dir.Dirty && !state.dir.Local && state.dir.HeadPtr == src))
                state.uniMsg[src].set(Message.expression(Cmd: Expr<FormalString>("UNI_Nak"), Proc: state.home, Data: undefined))
            }

            Do(Action.Label.niLocalGetGet, over: nodes) { src in
                Guard(src != state.home && state.uniMsg[src].Cmd == "UNI_Get" && state.uniMsg[src].Proc == state.home)
                Guard(state.rpMsg[src].Cmd != "RP_Replace")
                Guard(!state.dir.Pending && state.dir.Dirty && !state.dir.Local && state.dir.HeadPtr != src)
                state.dir.Pending.set(true)
                state.uniMsg[src].set(Message.expression(Cmd: Expr<FormalString>("UNI_Get"), Proc: state.dir.HeadPtr, Data: undefined))
                state.fwdCmd.set(If(state.dir.HeadPtr != state.home, then: "UNI_Get", else: state.fwdCmd))
                state.pendReqSrc.set(src)
                state.pendReqCmd.set(Atom.second(Text.get))
                state.collecting.set(false)
            }

            Do(Action.Label.niLocalGetXNak, over: nodes) { src in
                Guard(src != state.home && state.uniMsg[src].Cmd == "UNI_GetX" && state.uniMsg[src].Proc == state.home)
                Guard(state.dir.Pending || (state.dir.Dirty && state.dir.Local && state.proc[state.home].CacheState != "CACHE_E") || (state.dir.Dirty && !state.dir.Local && state.dir.HeadPtr == src))
                state.uniMsg[src].set(Message.expression(Cmd: Expr<FormalString>("UNI_Nak"), Proc: state.home, Data: undefined))
            }

            Do(Action.Label.niLocalGetXGetX, over: nodes) { src in
                Guard(src != state.home && state.uniMsg[src].Cmd == "UNI_GetX" && state.uniMsg[src].Proc == state.home)
                Guard(!state.dir.Pending && state.dir.Dirty && !state.dir.Local && state.dir.HeadPtr != src)
                state.dir.Pending.set(true)
                state.uniMsg[src].set(Message.expression(Cmd: Expr<FormalString>("UNI_GetX"), Proc: state.dir.HeadPtr, Data: undefined))
                state.fwdCmd.set(If(state.dir.HeadPtr != state.home, then: "UNI_GetX", else: state.fwdCmd))
                state.pendReqSrc.set(src)
                state.pendReqCmd.set(Atom.second(Text.getX))
                state.collecting.set(false)
            }

            Do(Action.Label.niLocalGetPut, over: nodes) { src in
                Guard(src != state.home && state.uniMsg[src].Cmd == "UNI_Get" && state.uniMsg[src].Proc == state.home)
                Guard(state.rpMsg[src].Cmd != "RP_Replace" && !state.dir.Pending)
                Guard(!state.dir.Dirty || (state.dir.Local && state.proc[state.home].CacheState == "CACHE_E"))
                If(state.dir.Dirty) {
                    state.memData.set(state.proc[state.home].CacheData)
                    state.proc[state.home].CacheState.set("CACHE_S")
                    state.uniMsg[src].set(Message.expression(Cmd: Expr<FormalString>("UNI_Put"), Proc: state.home, Data: state.proc[state.home].CacheData))
                    state.dir.Dirty.set(false)
                    state.dir.HeadVld.set(true)
                    state.dir.HeadPtr.set(src)
                } else: {
                    state.uniMsg[src].set(Message.expression(Cmd: Expr<FormalString>("UNI_Put"), Proc: state.home, Data: state.memData))
                    If(state.dir.HeadVld) {
                        state.dir.ShrVld.set(true)
                        state.dir.InvSet.set(state.dir.ShrSet.inserting(src))
                        state.dir.ShrSet.insert(src)
                    } else: {
                        state.dir.HeadVld.set(true)
                        state.dir.HeadPtr.set(src)
                    }
                }
            }

            Do(Action.Label.niRemoteNak, over: nodes, nodes) { src, dst in
                Guard(src != dst && dst != state.home && unicastRequests.contains(state.uniMsg[src].Cmd))
                Guard(state.uniMsg[src].Proc == dst && state.proc[dst].CacheState != "CACHE_E")
                state.uniMsg[src].set(Message.expression(Cmd: Expr<FormalString>("UNI_Nak"), Proc: dst, Data: undefined))
                state.nakcMsg.Cmd.set("NAKC_Nakc")
                state.fwdCmd.set("UNI_None")
                state.fwdSrc.set(src)
            }

            Do(Action.Label.niRemoteGetPut, over: nodes, nodes) { src, dst in
                Guard(src != dst && dst != state.home && state.uniMsg[src].Cmd == "UNI_Get")
                Guard(state.uniMsg[src].Proc == dst && state.proc[dst].CacheState == "CACHE_E")
                state.uniMsg[src].set(Message.expression(Cmd: Expr<FormalString>("UNI_Put"), Proc: dst, Data: state.proc[dst].CacheData))
                If(src != state.home) {
                    state.shWbMsg.set(Message.expression(Cmd: Expr<FormalString>("SHWB_ShWb"), Proc: src, Data: state.proc[dst].CacheData))
                }
                state.proc[dst].CacheState.set("CACHE_S")
                state.fwdCmd.set("UNI_None")
                state.fwdSrc.set(src)
            }

            Do(Action.Label.niRemoteGetXPutX, over: nodes, nodes) { src, dst in
                Guard(src != dst && dst != state.home && state.uniMsg[src].Cmd == "UNI_GetX")
                Guard(state.uniMsg[src].Proc == dst && state.proc[dst].CacheState == "CACHE_E")
                state.uniMsg[src].set(Message.expression(Cmd: Expr<FormalString>("UNI_PutX"), Proc: dst, Data: state.proc[dst].CacheData))
                If(src != state.home) {
                    state.shWbMsg.set(Message.expression(Cmd: Expr<FormalString>("SHWB_FAck"), Proc: src, Data: undefined))
                }
                state.proc[dst].CacheState.set("CACHE_I")
                state.proc[dst].CacheData.set(undefined)
                state.fwdCmd.set("UNI_None")
                state.fwdSrc.set(src)
            }

            Do(Action.Label.niLocalGetXPutX, over: nodes) { src in
                Guard(src != state.home && state.uniMsg[src].Cmd == "UNI_GetX" && state.uniMsg[src].Proc == state.home)
                Guard(!state.dir.Pending && (!state.dir.Dirty || (state.dir.Local && state.proc[state.home].CacheState == "CACHE_E")))
                If(state.dir.Dirty) {
                    state.uniMsg[src].set(Message.expression(Cmd: Expr<FormalString>("UNI_PutX"), Proc: state.home, Data: state.proc[state.home].CacheData))
                    state.proc[state.home].CacheState.set("CACHE_I")
                    state.proc[state.home].CacheData.set(undefined)
                } else: {
                    state.uniMsg[src].set(Message.expression(Cmd: Expr<FormalString>("UNI_PutX"), Proc: state.home, Data: state.memData))
                    let noOtherSharers = !state.dir.HeadVld || (state.dir.HeadPtr == src && state.dir.ShrSet.removing(src).isEmpty)
                    If(state.dir.Local || noOtherSharers) {
                        state.proc[state.home].CacheState.set("CACHE_I")
                        state.proc[state.home].CacheData.set(undefined)
                    }
                    If(state.dir.Local && state.proc[state.home].ProcCmd == "NODE_Get") {
                        state.proc[state.home].InvMarked.set(true)
                    }
                    If(!noOtherSharers) {
                        let invalidate = nodes.filter { p in p != state.home && p != src && ((state.dir.ShrVld && state.dir.ShrSet.contains(p)) || (state.dir.HeadVld && state.dir.HeadPtr == p)) }
                        state.invMsg.set(FormalDictionary<Atom, Signal>.mapping(over: nodes) { p in Signal.expression(Cmd: If(invalidate.contains(p), then: "INV_Inv", else: "INV_None")) })
                        state.dir.InvSet.set(invalidate)
                        state.dir.Pending.set(true)
                        state.pendReqSrc.set(src)
                        state.pendReqCmd.set(Atom.second(Text.getX))
                        state.collecting.set(true)
                        state.prevData.set(state.currData)
                    } else: {
                        state.dir.InvSet.set(FormalSet<Atom>())
                    }
                }
                If(state.dir.Dirty) {
                    state.dir.InvSet.set(FormalSet<Atom>())
                }
                state.dir.Local.set(false)
                state.dir.Dirty.set(true)
                state.dir.HeadVld.set(true)
                state.dir.HeadPtr.set(src)
                state.dir.ShrVld.set(false)
                state.dir.ShrSet.set(FormalSet<Atom>())
            }

            Do(Action.Label.niLocalPut) {
                Guard(state.uniMsg[state.home].Cmd == "UNI_Put")
                state.proc[state.home].set(Processor.expression(ProcCmd: Expr<FormalString>("NODE_None"), InvMarked: false, CacheState: If(state.proc[state.home].InvMarked, then: "CACHE_I", else: "CACHE_S"), CacheData: If(state.proc[state.home].InvMarked, then: undefined, else: state.uniMsg[state.home].Data)))
                state.dir.Dirty.set(false)
                state.memData.set(state.uniMsg[state.home].Data)
                state.dir.Pending.set(false)
                state.dir.Local.set(true)
                state.uniMsg[state.home].set(Message.expression(Cmd: Expr<FormalString>("UNI_None"), Proc: undefined, Data: undefined))
            }

            Do(Action.Label.niRemotePut, over: nodes) { dst in
                Guard(dst != state.home)
                Guard(state.uniMsg[dst].Cmd == "UNI_Put")
                state.proc[dst].set(Processor.expression(ProcCmd: Expr<FormalString>("NODE_None"), InvMarked: false, CacheState: If(state.proc[dst].InvMarked, then: "CACHE_I", else: "CACHE_S"), CacheData: If(state.proc[dst].InvMarked, then: undefined, else: state.uniMsg[dst].Data)))
                state.uniMsg[dst].set(Message.expression(Cmd: Expr<FormalString>("UNI_None"), Proc: undefined, Data: undefined))
            }

            Do(Action.Label.niLocalPutXAcksDone) {
                Guard(state.uniMsg[state.home].Cmd == "UNI_PutX")
                state.proc[state.home].set(Processor.expression(ProcCmd: Expr<FormalString>("NODE_None"), InvMarked: false, CacheState: Expr<FormalString>("CACHE_E"), CacheData: state.uniMsg[state.home].Data))
                state.dir.HeadVld.set(false)
                state.dir.HeadPtr.set(undefined)
                state.dir.Pending.set(false)
                state.dir.Local.set(true)
                state.uniMsg[state.home].set(Message.expression(Cmd: Expr<FormalString>("UNI_None"), Proc: undefined, Data: undefined))
            }

            Do(Action.Label.niRemotePutX, over: nodes) { dst in
                Guard(dst != state.home)
                Guard(state.uniMsg[dst].Cmd == "UNI_PutX")
                Guard(state.proc[dst].ProcCmd == "NODE_GetX")
                state.proc[dst].set(Processor.expression(ProcCmd: Expr<FormalString>("NODE_None"), InvMarked: false, CacheState: Expr<FormalString>("CACHE_E"), CacheData: state.uniMsg[dst].Data))
                state.uniMsg[dst].set(Message.expression(Cmd: Expr<FormalString>("UNI_None"), Proc: undefined, Data: undefined))
            }

            Do(Action.Label.niInv, over: nodes) { dst in
                Guard(dst != state.home && state.invMsg[dst].Cmd == "INV_Inv")
                state.invMsg[dst].Cmd.set("INV_InvAck")
                state.proc[dst].CacheState.set("CACHE_I")
                state.proc[dst].CacheData.set(undefined)
                state.proc[dst].InvMarked.set(state.proc[dst].ProcCmd == "NODE_Get" || state.proc[dst].InvMarked)
            }

            Do(Action.Label.niInvAck, over: nodes) { src in
                Guard(src != state.home && state.invMsg[src].Cmd == "INV_InvAck")
                Guard(state.dir.Pending && state.dir.InvSet.contains(src))
                If(state.dir.InvSet.removing(src).isEmpty) {
                    state.dir.Pending.set(false)
                    state.dir.Local.set(state.dir.Local && state.dir.Dirty)
                    state.collecting.set(false)
                }
                state.dir.InvSet.remove(src)
                state.invMsg[src].Cmd.set("INV_None")
            }

            Do(Action.Label.niWb) {
                Guard(state.wbMsg.Cmd == "WB_Wb")
                state.memData.set(state.wbMsg.Data)
                state.wbMsg.set(Message.expression(Cmd: Expr<FormalString>("WB_None"), Proc: undefined, Data: undefined))
                state.dir.Dirty.set(false)
                state.dir.HeadVld.set(false)
                state.dir.HeadPtr.set(undefined)
            }

            Do(Action.Label.niFAck) {
                Guard(state.shWbMsg.Cmd == "SHWB_FAck")
                state.dir.Pending.set(false)
                state.dir.HeadPtr.set(If(state.dir.Dirty, then: state.shWbMsg.Proc, else: state.dir.HeadPtr))
                state.shWbMsg.set(Message.expression(Cmd: Expr<FormalString>("SHWB_None"), Proc: undefined, Data: undefined))
            }

            Do(Action.Label.niShWb) {
                Guard(state.shWbMsg.Cmd == "SHWB_ShWb")
                state.dir.Pending.set(false)
                state.dir.Dirty.set(false)
                state.dir.ShrVld.set(true)
                state.dir.InvSet.set(state.dir.ShrSet.inserting(state.shWbMsg.Proc))
                state.dir.ShrSet.insert(state.shWbMsg.Proc)
                state.memData.set(state.shWbMsg.Data)
                state.shWbMsg.set(Message.expression(Cmd: Expr<FormalString>("SHWB_None"), Proc: undefined, Data: undefined))
            }

            Do(Action.Label.niReplace, over: nodes) { src in
                Guard(state.rpMsg[src].Cmd == "RP_Replace")
                state.rpMsg[src].Cmd.set("RP_None")
                If(state.dir.ShrVld) {
                    state.dir.ShrSet.remove(src)
                    state.dir.InvSet.remove(src)
                }
            }

            let nodeOrUndefined = nodes.inserting(undefined)
            let dataOrUndefined = data.inserting(undefined)
            let unicastCommands = Set<FormalString>(["UNI_None", "UNI_Get", "UNI_GetX", "UNI_Put", "UNI_PutX", "UNI_Nak"])
            Invariant("TypeOK") {
                nodes.contains(state.home) && state.proc.keys == nodes
                nodes.allSatisfy { n in
                    Set<FormalString>(["NODE_None", "NODE_Get", "NODE_GetX"]).contains(state.proc[n].ProcCmd)
                        && Set<FormalString>(["CACHE_I", "CACHE_S", "CACHE_E"]).contains(state.proc[n].CacheState)
                        && dataOrUndefined.contains(state.proc[n].CacheData)
                }
                nodeOrUndefined.contains(state.dir.HeadPtr) && state.dir.ShrSet.isSubset(of: nodes) && state.dir.InvSet.isSubset(of: nodes)
                data.contains(state.memData) && data.contains(state.currData) && data.contains(state.prevData)
                state.uniMsg.keys == nodes && state.invMsg.keys == nodes && state.rpMsg.keys == nodes
                nodes.allSatisfy { n in
                    unicastCommands.contains(state.uniMsg[n].Cmd) && nodeOrUndefined.contains(state.uniMsg[n].Proc)
                        && dataOrUndefined.contains(state.uniMsg[n].Data)
                        && Set<FormalString>(["INV_None", "INV_Inv", "INV_InvAck"]).contains(state.invMsg[n].Cmd)
                        && Set<FormalString>(["RP_None", "RP_Replace"]).contains(state.rpMsg[n].Cmd)
                }
                Set<FormalString>(["WB_None", "WB_Wb"]).contains(state.wbMsg.Cmd)
                    && nodeOrUndefined.contains(state.wbMsg.Proc) && dataOrUndefined.contains(state.wbMsg.Data)
                Set<FormalString>(["SHWB_None", "SHWB_ShWb", "SHWB_FAck"]).contains(state.shWbMsg.Cmd)
                    && nodeOrUndefined.contains(state.shWbMsg.Proc) && dataOrUndefined.contains(state.shWbMsg.Data)
                Set<FormalString>(["NAKC_None", "NAKC_Nakc"]).contains(state.nakcMsg.Cmd)
                nodeOrUndefined.contains(state.pendReqSrc) && nodeOrUndefined.contains(state.fwdSrc)
                FormalSet<Atom>([Atom.second(Text.uniNone), Atom.second(Text.get), Atom.second(Text.getX), Atom.second(Text.put), Atom.second(Text.putX), Atom.second(Text.nak)]).inserting(undefined).contains(state.pendReqCmd)
                    && unicastCommands.contains(state.fwdCmd)
            }
            Invariant("CacheStateProp") {
                nodes.allSatisfy { p in nodes.allSatisfy { q in
                    p == q || state.proc[p].CacheState != "CACHE_E" || state.proc[q].CacheState != "CACHE_E"
                } }
            }
            Invariant("CacheDataProp") {
                nodes.allSatisfy { p in
                    (state.proc[p].CacheState != "CACHE_E" || state.proc[p].CacheData == state.currData)
                        && (state.proc[p].CacheState != "CACHE_S" || state.proc[p].CacheData == If(state.collecting, then: state.prevData, else: state.currData))
                }
            }
            Invariant("MemDataProp") { state.dir.Dirty || state.memData == state.currData }
            Invariant("Lemma_1") {
                nodes.allSatisfy { dst in state.proc[dst].CacheState != "CACHE_E" ||
                    (state.dir.Dirty && state.wbMsg.Cmd != "WB_Wb" && state.shWbMsg.Cmd != "SHWB_ShWb" && state.uniMsg[state.home].Cmd != "UNI_Put"
                        && nodes.allSatisfy { p in p == dst || state.proc[p].CacheState != "CACHE_E" }
                        && nodes.allSatisfy { q in state.uniMsg[q].Cmd != "UNI_PutX" })
                }
            }
            Invariant("Lemma_2") {
                nodes.allSatisfy { src in nodes.allSatisfy { dst in
                    src == dst || dst == state.home || state.uniMsg[src].Cmd != "UNI_Get" || state.uniMsg[src].Proc != dst
                        || (state.dir.Pending && !state.dir.Local && state.pendReqSrc == src && state.fwdCmd == "UNI_Get")
                } }
            }
            Invariant("Lemma_3") {
                nodes.allSatisfy { src in nodes.allSatisfy { dst in
                    src == dst || dst == state.home || state.uniMsg[src].Cmd != "UNI_GetX" || state.uniMsg[src].Proc != dst
                        || (state.dir.Pending && !state.dir.Local && state.pendReqSrc == src && state.fwdCmd == "UNI_GetX")
                } }
            }
            Invariant("Lemma_4") {
                nodes.allSatisfy { p in p == state.home || state.invMsg[p].Cmd != "INV_InvAck" ||
                    (state.dir.Pending && state.collecting && state.nakcMsg.Cmd == "NAKC_None" && state.shWbMsg.Cmd == "SHWB_None"
                        && nodes.allSatisfy { q in
                            (!unicastRequests.contains(state.uniMsg[q].Cmd) || state.uniMsg[q].Proc == state.home)
                                && (state.uniMsg[q].Cmd != "UNI_PutX" || (state.uniMsg[q].Proc == state.home && state.pendReqSrc == q))
                        })
                }
            }
            Invariant("Lemma_5") {
                nodes.allSatisfy { p in state.proc[p].CacheState != "CACHE_E" || state.proc[p].CacheData == state.currData }
            }

            let cacheSymmetry = Symmetry(independently: nodes, data)
            cacheSymmetry
        }
    }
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
