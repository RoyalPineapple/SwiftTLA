// The original software-defined perimeter (SDP): single packet authorization (SPA) opens a 3-tuple firewall rule for
// the user's address, so an attacker behind the same NAT who sniffs the service's address reaches the hidden server.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SDP_Verification/SDP_Attack_Spec/SPA_Attack.tla
// The published configuration is MC.tla with MC.cfg.

import SwiftTLA
import SwiftTLAMacros

@TLAName("SPA_Attack") @TLAModel
package struct SPAAttackModel {
    /// Who built a message or opened a link. Only the statistics and the claims read it.
    package enum Origin: String, CaseIterable { case user = "User", attacker = "Attacker" }
    package enum Flag: String, CaseIterable { case syn = "TCP_SYN", synAck = "TCP_SYN_ACK", ack = "TCP_ACK" }
    package enum LinkState: String, CaseIterable {
        case synSent = "SYN_SENT", synReceived = "SYN_RCVD", established = "ESTABLISHED"
    }
    package enum UserState: String, CaseIterable {
        case startAuth = "Start_Auth", authenticated = "Auth_End", connecting = "Connecting", connected = "Connected"
    }
    /// An entity that is up: the controller and the firewall work, the attacker and the server listen.
    package enum Status: String, CaseIterable { case work = "Work", listen = "Listen" }
    package enum MessageKind: String, CaseIterable { case spaAuth = "SPA_AUTH" }
    package enum Transport: String, CaseIterable { case tcp = "TCP" }
    package enum RuleAction: String, CaseIterable { case accept = "Accept" }
    package enum RuleOperation: String, CaseIterable { case add = "Add", delete = "Del" }

    package struct ClientConfig: Hashable, Sendable { package let LoginID: Int; package let Key: Int; package let SrcIp: Int }
    package struct AttackerConfig: Hashable, Sendable { package let SrcIp: Int }
    package struct ServiceInfo: Hashable, Sendable { package let IP: Int; package let Port: Int }

    // Swift keeps a struct's memberwise initializer inside its module, so checks in other modules build the
    // configuration's records through these.
    package static func clientConfig(LoginID: Int, Key: Int, SrcIp: Int) -> ClientConfig {
        ClientConfig(LoginID: LoginID, Key: Key, SrcIp: SrcIp)
    }
    package static func attackerConfig(SrcIp: Int) -> AttackerConfig { AttackerConfig(SrcIp: SrcIp) }
    package static func serviceInfo(IP: Int, Port: Int) -> ServiceInfo { ServiceInfo(IP: IP, Port: Port) }
    package struct Account: Hashable, Sendable { package let ClientID: Int; package let Key: Int }

    /// An SPA message. `SvrIP` and `SvrPort` are encrypted with the user's key.
    package struct AuthMessage: Hashable, Sendable {
        package let MsgID: MessageKind
        package let sIP: Int
        package let sPort: Int
        package let dIP: Int
        package let dPort: Int
        package let ClientID: Int
        package let Tstamp: Int
        package let SvrIP: Int
        package let SvrPort: Int
        package let HMAC: Int
        package let `Type`: Origin
    }

    /// A data plane TCP handshake packet.
    package struct Packet: Hashable, Sendable {
        package let sIP: Int
        package let sPort: Int
        package let dIP: Int
        package let dPort: Int
        package let Flg: Flag
        package let `Type`: Origin
    }

    /// The user's TCP socket.
    package struct UserLink: Hashable, Sendable {
        package let sIP: Int
        package let sPort: Int
        package let dIP: Int
        package let dPort: Int
        package let State: LinkState
    }

    /// An attacker's TCP socket and the `Tstamp` of the attack session it came from.
    package struct AttackerLink: Hashable, Sendable {
        package let sIP: Int
        package let sPort: Int
        package let dIP: Int
        package let dPort: Int
        package let State: LinkState
        package let AuthID: Int
    }

    /// The server's TCP control block, seen from the server: `dIP` and `dPort` are the client's.
    package struct ServerLink: Hashable, Sendable {
        package let dIP: Int
        package let dPort: Int
        package let sIP: Int
        package let sPort: Int
        package let `Type`: Origin
        package let State: LinkState
    }

    /// A firewall rule. A `sPort` of `MATCH_ANY` makes it a 3-tuple rule that admits any source port.
    package struct AclRule: Hashable, Sendable {
        package let sIP: Int
        package let sPort: Int
        package let dIP: Int
        package let dPort: Int
        package let `protocol`: Transport
        package let action: RuleAction
    }

    package struct FirewallInstruction: Hashable, Sendable { package let Rule: AclRule; package let op: RuleOperation }

    /// What the attacker knows of the data plane: a sniffed packet, or, after a probe, an SPA message
    /// (upstream's `AttackerProbeSvr` refills it from `AuthKnowledge`).
    package typealias DataIntelligence = OneOf<Packet, AuthMessage>

    @TLAName("ClientCfg") package let client: ClientConfig
    @TLAName("SDPSvrCfg") package let controller: ServiceInfo
    @TLAName("SvrCfg") package let server: ServiceInfo
    @TLAName("AttackerCfg") package let attacker: AttackerConfig
    @TLAName("MATCH_ANY") package let matchAny: Int
    @TLAName("USER_BASEPORT") package let userBasePort: Int
    @TLAName("ATTACKER_BASEPORT") package let attackerBasePort: Int
    @TLAName("NAT_FLAG") package let sharesNAT: Bool
    @TLAName("UNKNOWN_AUTH_ID") package let unknownAuthID: Int

    // The legitimate user.
    @TLAName("uState") private(set) package var userState: UserState
    @TLAName("uIP") private(set) package var userIP: Int
    @TLAName("uID") private(set) package var userID: Int
    @TLAName("Key") private(set) package var key: Int
    @TLAName("uTstamp") private(set) package var userTimestamp: Int
    @TLAName("uSDPSvrInfo") private(set) package var userControllerInfo: ServiceInfo
    @TLAName("uSvrInfo") private(set) package var userServerInfo: ServiceInfo
    @TLAName("uTCPLinkSet") private(set) package var userLinks: Set<UserLink>
    @TLAName("uAuthSession") private(set) package var userSessions: Set<AuthMessage>
    @TLAName("uChannel") private(set) package var userInbox: [Packet]

    // The SDP controller.
    @TLAName("SDPSvrState") private(set) package var controllerState: Status
    @TLAName("SDPSucSession") private(set) package var authenticated: Set<AuthMessage>
    @TLAName("Account") private(set) package var accounts: Set<Account>
    @TLAName("SDPSvrInfo") private(set) package var controllerInfo: ServiceInfo
    @TLAName("ReplayCount") private(set) package var replayCount: Int
    @TLAName("SpoofCount") private(set) package var spoofCount: Int
    @TLAName("ReplaySession") private(set) package var replays: Set<AuthMessage>
    @TLAName("SpoofSession") private(set) package var spoofs: Set<AuthMessage>
    @TLAName("AuthChannel") private(set) package var authInbox: [AuthMessage]

    // The firewall.
    @TLAName("FwState") private(set) package var firewallState: Status
    @TLAName("AclRuleSet") private(set) package var rules: Set<AclRule>
    @TLAName("AgedRuleSet") private(set) package var agedRules: Set<AclRule>
    @TLAName("DropPackets") private(set) package var dropped: Set<Packet>
    @TLAName("FwCtlChannel") private(set) package var firewallControl: [FirewallInstruction]
    @TLAName("FwDataChannel") private(set) package var firewallData: [Packet]

    // The attacker.
    @TLAName("aState") private(set) package var attackerState: Status
    @TLAName("AuthKnowledge") private(set) package var authKnowledge: Set<AuthMessage>
    @TLAName("aSession") private(set) package var attackSessions: Set<AuthMessage>
    @TLAName("aTCPLinkSet") private(set) package var attackerLinks: Set<AttackerLink>
    @TLAName("sniffCount") private(set) package var sniffCount: Int
    @TLAName("CapAuthMsg") private(set) package var capturedAuth: Set<AuthMessage>
    @TLAName("aCounter") private(set) package var attackerCounter: Int
    @TLAName("aIP") private(set) package var attackerIP: Int
    @TLAName("DataKnowledge") private(set) package var dataKnowledge: Set<DataIntelligence>
    @TLAName("CapDataMsg") private(set) package var capturedData: Set<Packet>
    @TLAName("aChannel") private(set) package var attackerInbox: [Packet]

    // The target server.
    @TLAName("sState") private(set) package var serverState: Status
    @TLAName("sTCPLinkSet") private(set) package var serverLinks: Set<ServerLink>
    @TLAName("sSvrInfo") private(set) package var serverInfo: ServiceInfo
    @TLAName("sChannel") private(set) package var serverInbox: [Packet]

    init(client: ClientConfig, controller: ServiceInfo, server: ServiceInfo, attacker: AttackerConfig, matchAny: Int,
         userBasePort: Int, attackerBasePort: Int, sharesNAT: Bool, unknownAuthID: Int) {
        self.client = client
        self.controller = controller
        self.server = server
        self.attacker = attacker
        self.matchAny = matchAny
        self.userBasePort = userBasePort
        self.attackerBasePort = attackerBasePort
        self.sharesNAT = sharesNAT
        self.unknownAuthID = unknownAuthID
        userState = .startAuth
        userIP = client.SrcIp
        userID = client.LoginID
        key = client.Key
        userTimestamp = 0
        userControllerInfo = ServiceInfo(IP: controller.IP, Port: controller.Port)
        userServerInfo = ServiceInfo(IP: server.IP, Port: server.Port)
        userLinks = []
        userSessions = []
        userInbox = []
        controllerState = .work
        authenticated = []
        accounts = [Account(ClientID: client.LoginID, Key: client.Key)]
        controllerInfo = ServiceInfo(IP: controller.IP, Port: controller.Port)
        replayCount = 0
        spoofCount = 0
        replays = []
        spoofs = []
        authInbox = []
        firewallState = .work
        rules = []
        agedRules = []
        dropped = []
        firewallControl = []
        firewallData = []
        attackerState = .listen
        authKnowledge = []
        attackSessions = []
        attackerLinks = []
        sniffCount = 0
        capturedAuth = []
        attackerCounter = 0
        attackerIP = attacker.SrcIp
        dataKnowledge = []
        capturedData = []
        attackerInbox = []
        serverState = .listen
        serverLinks = []
        serverInfo = ServiceInfo(IP: server.IP, Port: server.Port)
        serverInbox = []
    }

    @Assumption var natSharesAddressNotPorts: Bool {
        !sharesNAT || attacker.SrcIp == client.SrcIp && userBasePort != attackerBasePort
    }
    @Assumption var controllerAddressIsItsOwn: Bool { controller.IP != client.SrcIp && controller.IP != attacker.SrcIp }
    @Assumption var serverAddressIsItsOwn: Bool { server.IP != client.SrcIp && server.IP != attacker.SrcIp }
    @Assumption var serverIsNotController: Bool { server.IP != controller.IP }

    // MARK: Shared operators

    /// Upstream's `SelLocalPort`: the local port a client picks for its `count`-th link.
    @TLAName("SelLocalPort") static func localPort(_ count: Int, _ base: Int) -> Int {
        #choose(from: (count + base)...(100 + base)) { _ in true }
    }

    /// Upstream's `Encrypt` (and `DeCrypt`), the bitwise XOR `d ^^ k` of two naturals.
    @TLAName("Encrypt") static func encrypt(_ data: Int, _ key: Int) -> Int { xor(data, key, from: 1) }

    /// The bits of `data ^^ key` from `bit` up, one doubling of `bit` at a time.
    static func xor(_ data: Int, _ key: Int, from bit: Int) -> Int {
        bit > data && bit > key ? 0 : ((data / bit) % 2 == (key / bit) % 2 ? 0 : bit) + xor(data, key, from: bit * 2)
    }

    /// Upstream's `CalcHMAC` over the five authenticated fields.
    @TLAName("CalcHMAC") static func hmac(_ n1: Int, _ n2: Int, _ n3: Int, _ n4: Int, _ n5: Int, _ key: Int) -> Int {
        encrypt(n1 + n2 + n3 + n4 + n5, key)
    }

    /// Whether `packet` travels against the link from (`sIP`, `sPort`) to (`dIP`, `dPort`): upstream's `HasMatchLink` test.
    static func answers(_ packet: Packet, sIP: Int, sPort: Int, dIP: Int, dPort: Int) -> Bool {
        packet.sIP == dIP && packet.sPort == dPort && packet.dIP == sIP && packet.dPort == sPort
    }

    /// Upstream's `EndPointBuildTcpAckPkt`: the client's last handshake packet.
    @TLAName("EndPointBuildTcpAckPkt") static func acknowledgement(of packet: Packet, from origin: Origin) -> Packet {
        Packet(sIP: packet.dIP, sPort: packet.dPort, dIP: packet.sIP, dPort: packet.sPort, Flg: .ack, Type: origin)
    }

    /// Upstream's `AclMatch3Tuple`: an accepting rule admits any source port.
    static func matchesAddressRule(sIP: Int, dIP: Int, dPort: Int, in rules: Set<AclRule>, matchAny: Int) -> Bool {
        rules.contains { rule in
            sIP == rule.sIP && dIP == rule.dIP && rule.sPort == matchAny && dPort == rule.dPort && rule.action == .accept
        }
    }

    /// Upstream's `AclMatch4Tuple`: an accepting rule names exactly this source port.
    static func matchesExactRule(sIP: Int, sPort: Int, dIP: Int, dPort: Int, in rules: Set<AclRule>, matchAny: Int) -> Bool {
        rules.contains { rule in
            sIP == rule.sIP && dIP == rule.dIP && rule.sPort != matchAny && rule.sPort == sPort && dPort == rule.dPort
                && rule.action == .accept
        }
    }

    /// Upstream's `WithDropPkts`: the firewall dropped a packet of this link.
    func droppedPacket(sIP: Int, sPort: Int, dIP: Int, dPort: Int) -> Bool {
        dropped.contains { packet in packet.sIP == sIP && packet.sPort == sPort && packet.dIP == dIP && packet.dPort == dPort }
    }

    /// Upstream's `GetKey`: the key the controller holds for `id`.
    @TLAName("GetKey") static func keyOf(_ id: Int, in accounts: Set<Account>) -> Int {
        #choose(from: accounts) { account in account.ClientID == id }.Key
    }

    /// Upstream's `SelectNewAuthMsg`: the messages of `queue` whose counter the attacker has not seen.
    @TLAName("SelectNewAuthMsg") static func unseenMessages(in queue: [AuthMessage], known: Set<AuthMessage>) -> Set<AuthMessage> {
        known.isEmpty ? Set(queue) : #choose(from: Set.all(subsetsOf: queue)) { fresh in
            fresh.allSatisfy { message in known.allSatisfy { message.Tstamp != $0.Tstamp } }
        }
    }

    /// Upstream's `SelectNewDataMsg`: the packets of `queue` to a service the attacker has not seen.
    @TLAName("SelectNewDataMsg") static func unseenPackets(in queue: [Packet], known: Set<Packet>) -> Set<Packet> {
        known.isEmpty ? Set(queue) : #choose(from: Set.all(subsetsOf: queue)) { fresh in
            fresh.allSatisfy { packet in known.allSatisfy { packet.dIP != $0.dIP && packet.dPort != $0.dPort } }
        }
    }

    /// The service a piece of data plane intelligence points at: its `dIP` and `dPort`.
    ///
    /// The model language reads a `OneOf` payload only with a force unwrap (`firstValue!`), and a `switch` over one
    /// is refused, so this finds the item in the attacker's logs instead: every packet it learned is in `CapDataMsg`
    /// and every SPA message in `CapAuthMsg`, and neither log ever shrinks. A missing item would stop the check at
    /// `#choose`, never pick another value.
    func destination(of intelligence: DataIntelligence) -> ServiceInfo {
        capturedData.contains { DataIntelligence.first($0) == intelligence }
            ? Self.serviceOfPacket(#choose(from: capturedData) { DataIntelligence.first($0) == intelligence })
            : Self.serviceOfMessage(#choose(from: capturedAuth) { DataIntelligence.second($0) == intelligence })
    }

    static func serviceOfPacket(_ packet: Packet) -> ServiceInfo { ServiceInfo(IP: packet.dIP, Port: packet.dPort) }

    static func serviceOfMessage(_ message: AuthMessage) -> ServiceInfo { ServiceInfo(IP: message.dIP, Port: message.dPort) }

    // MARK: The legitimate user

    /// Upstream's `LatestAuthSession`: the user's session with the highest counter.
    @TLAName("LatestAuthSession") var latestSession: AuthMessage {
        #choose(from: userSessions) { x in userSessions.allSatisfy { x.Tstamp >= $0.Tstamp } }
    }

    /// Upstream's `UsrBuildTcpSynPkt`: the SYN of a new link, one port above the latest session's.
    var userSyn: Packet {
        Packet(sIP: userIP, sPort: latestSession.sPort + 1, dIP: userServerInfo.IP, dPort: userServerInfo.Port, Flg: .syn,
               Type: .user)
    }

    /// The user authorizes itself to the controller with an SPA message.
    @Fair @TLAName("UsrCommitSpaAuth") @Action mutating func commitAuthorization() throws {
        try #when(userState == .startAuth)
        let message = AuthMessage(
            MsgID: .spaAuth, sIP: userIP, sPort: Self.localPort(userTimestamp, userBasePort), dIP: userControllerInfo.IP,
            dPort: userControllerInfo.Port, ClientID: userID, Tstamp: userTimestamp,
            SvrIP: Self.encrypt(userServerInfo.IP, key), SvrPort: Self.encrypt(userServerInfo.Port, key),
            HMAC: Self.hmac(userIP, userID, userTimestamp, Self.encrypt(userServerInfo.IP, key),
                            Self.encrypt(userServerInfo.Port, key), key),
            Type: .user)
        userState = .authenticated
        userTimestamp += 1
        authInbox.append(message)
        userSessions.insert(authInbox[0])
    }

    /// After authorizing, the user opens its one data link with a SYN.
    @Fair @TLAName("UsrConnectSvr") @Action mutating func connectServer() throws {
        try #when(userState == .authenticated && !userSessions.isEmpty && userLinks.isEmpty)
        let syn = userSyn
        userState = .connecting
        userLinks = [UserLink(sIP: syn.sIP, sPort: syn.sPort, dIP: syn.dIP, dPort: syn.dPort, State: .synSent)]
        firewallData.append(syn)
    }

    @Fair @TLAName("UsrRcvSynAck") @Action mutating func receiveSynAck() throws {
        try #when(userState == .connecting)
        try #when(!userLinks.isEmpty && !userInbox.isEmpty)
        let packet = userInbox[0]
        try #when(packet.Flg == .synAck && packet.`Type` == .user)
        try #when(userLinks.contains { Self.answers(packet, sIP: $0.sIP, sPort: $0.sPort, dIP: $0.dIP, dPort: $0.dPort) })
        let link = #choose(from: userLinks) { Self.answers(packet, sIP: $0.sIP, sPort: $0.sPort, dIP: $0.dIP, dPort: $0.dPort) }
        userLinks.remove(link)
        userLinks.insert(UserLink(sIP: link.sIP, sPort: link.sPort, dIP: link.dIP, dPort: link.dPort, State: .established))
        userState = .connected
        userInbox.remove(at: 0)
        firewallData.append(Self.acknowledgement(of: packet, from: .user))
    }

    // MARK: The SDP controller

    /// Upstream's `SpaProcAuth`: an account with the message's ID recomputes its HMAC.
    func isAuthentic(_ message: AuthMessage) -> Bool {
        accounts.contains { account in
            account.ClientID == message.ClientID
                && Self.hmac(message.sIP, message.ClientID, message.Tstamp, message.SvrIP, message.SvrPort, account.Key)
                    == message.HMAC
        }
    }

    /// The controller drops a replayed or spoofed message, and otherwise tells the firewall to admit the sender's
    /// address to the service on any source port.
    @Fair @TLAName("SDPSvrProcSpaAuth") @Action mutating func processAuthorization() throws {
        try #when(controllerState == .work && !authInbox.isEmpty)
        let message = authInbox[0]
        try #when(message.MsgID == .spaAuth && message.dIP == controllerInfo.IP && message.dPort == controllerInfo.Port)
        authInbox.remove(at: 0)
        if authenticated.contains(where: { message.ClientID == $0.ClientID && message.Tstamp == $0.Tstamp }) {
            replayCount += 1
            replays.insert(message)
        } else if !isAuthentic(message) {
            spoofCount += 1
            spoofs.insert(message)
        } else {
            let secret = Self.keyOf(message.ClientID, in: accounts)
            let rule = AclRule(sIP: message.sIP, sPort: matchAny,
                               dIP: Self.encrypt(message.SvrIP, secret), dPort: Self.encrypt(message.SvrPort, secret),
                               protocol: .tcp, action: .accept)
            firewallControl.append(FirewallInstruction(Rule: rule, op: .add))
            authenticated.insert(message)
        }
    }

    // MARK: The firewall

    @Fair @TLAName("FwProcAclCfg") @Action mutating func configureRule() throws {
        try #when(firewallState == .work && !firewallControl.isEmpty)
        let instruction = firewallControl[0]
        try #when(instruction.op == .add)
        rules.insert(instruction.Rule)
        firewallControl.remove(at: 0)
    }

    /// Upstream's `CreateRelatedRule`: the exact rule for the link a packet opens.
    @TLAName("CreateRelatedRule") static func relatedRule(of packet: Packet) -> AclRule {
        AclRule(sIP: packet.sIP, sPort: packet.sPort, dIP: packet.dIP, dPort: packet.dPort, protocol: .tcp, action: .accept)
    }

    /// The firewall forwards a client packet that an exact rule admits. A packet that only a 3-tuple rule admits opens
    /// a new link: the firewall forwards it and adds the exact rule. It drops any other.
    @Fair @TLAName("FwProcEndPointAccess") @Action mutating func filterPacket() throws {
        try #when(firewallState == .work && !firewallData.isEmpty)
        let packet = firewallData[0]
        try #when(packet.Flg == .syn || packet.Flg == .ack)
        firewallData.remove(at: 0)
        if Self.matchesExactRule(sIP: packet.sIP, sPort: packet.sPort, dIP: packet.dIP, dPort: packet.dPort, in: rules,
                                 matchAny: matchAny) {
            serverInbox.append(packet)
        } else if Self.matchesAddressRule(sIP: packet.sIP, dIP: packet.dIP, dPort: packet.dPort, in: rules, matchAny: matchAny) {
            serverInbox.append(packet)
            rules.insert(Self.relatedRule(of: packet))
        } else {
            dropped.insert(packet)
        }
    }

    /// A 3-tuple rule ages out of the table into the log.
    @Fair @TLAName("FwProcAclTimeOut") @Action mutating func ageRule() throws {
        let rule = try #oneOf(rules)
        try #when(rule.sPort == matchAny && firewallState == .work)
        rules.remove(rule)
        agedRules.insert(rule)
    }

    // MARK: The target server

    /// A new SYN opens a control block and answers the client; a repeated one is ignored.
    @Fair @TLAName("ServerRcvTCPSyn") @Action mutating func receiveSyn() throws {
        try #when(serverState == .listen && !serverInbox.isEmpty)
        let packet = serverInbox[0]
        try #when(packet.Flg == .syn && packet.dIP == serverInfo.IP && packet.dPort == serverInfo.Port)
        serverInbox.remove(at: 0)
        // Upstream's `NewLink` compares each field of the block with the same field of the packet.
        if serverLinks.allSatisfy({ $0.sIP != packet.sIP || $0.dIP != packet.dIP || $0.sPort != packet.sPort
                                        || $0.dPort != packet.dPort }) {
            serverLinks.insert(ServerLink(dIP: packet.sIP, dPort: packet.sPort, sIP: packet.dIP, sPort: packet.dPort,
                                          Type: packet.`Type`, State: .synReceived))
            let reply = Packet(sIP: packet.dIP, sPort: packet.dPort, dIP: packet.sIP, dPort: packet.sPort, Flg: .synAck,
                               Type: packet.`Type`)
            if packet.`Type` == .user {
                userInbox.append(reply)
            } else {
                attackerInbox.append(reply)
            }
        }
    }

    @Fair @TLAName("ServerRcvTcpAck") @Action mutating func receiveAck() throws {
        try #when(serverState == .listen && !serverInbox.isEmpty)
        let packet = serverInbox[0]
        try #when(packet.Flg == .ack)
        try #when(serverLinks.contains { Self.answers(packet, sIP: $0.sIP, sPort: $0.sPort, dIP: $0.dIP, dPort: $0.dPort) })
        let link = #choose(from: serverLinks) { Self.answers(packet, sIP: $0.sIP, sPort: $0.sPort, dIP: $0.dIP, dPort: $0.dPort) }
        try #when(link.State == .synReceived)
        serverInbox.remove(at: 0)
        serverLinks.remove(link)
        serverLinks.insert(ServerLink(dIP: link.dIP, dPort: link.dPort, sIP: link.sIP, sPort: link.sPort, Type: link.`Type`,
                                      State: .established))
    }

    // MARK: The attacker

    /// The attacker copies the user's SPA messages it has not seen off the wire.
    @Fair @TLAName("AttackerSniffAuthChannel") @Action mutating func sniffAuthorization() throws {
        try #when(attackerState == .listen)
        let wire = authInbox.filter { $0.`Type` == .user }
        try #when(!wire.isEmpty)
        try #when(wire.contains { message in capturedAuth.allSatisfy { message.Tstamp != $0.Tstamp } })
        let fresh = Self.unseenMessages(in: wire, known: capturedAuth)
        authKnowledge.formUnion(fresh)
        capturedAuth.formUnion(fresh)
        sniffCount += 1
    }

    /// The attacker copies the user's packets to the firewall, to learn where the hidden service is.
    @Fair @TLAName("AttackerSniffDataChannel") @Action mutating func sniffData() throws {
        try #when(attackerState == .listen)
        let wire = firewallData.filter { $0.`Type` == .user }
        try #when(!wire.isEmpty)
        try #when(wire.contains { packet in
            capturedData.allSatisfy { packet.dIP != $0.dIP && packet.dPort != $0.dPort && packet.Flg == .syn }
        })
        let fresh = Self.unseenPackets(in: wire, known: capturedData)
        dataKnowledge.formUnion(Set(fresh.map { DataIntelligence.first($0) }))
        capturedData.formUnion(fresh)
        sniffCount += 1
    }

    /// Upstream's `SpoofAuthMsg`: a sniffed message with the next counter, to get past the replay check.
    @TLAName("SpoofAuthMsg") static func spoof(of message: AuthMessage) -> AuthMessage {
        AuthMessage(MsgID: .spaAuth, sIP: message.sIP, sPort: message.sPort, dIP: message.dIP, dPort: message.dPort,
                    ClientID: message.ClientID, Tstamp: message.Tstamp + 1, SvrIP: message.SvrIP, SvrPort: message.SvrPort, HMAC: message.HMAC, Type: .attacker)
    }

    /// Upstream's `ReplayAuthMsg`: a sniffed message sent again as it was.
    @TLAName("ReplayAuthMsg") static func replay(of message: AuthMessage) -> AuthMessage {
        AuthMessage(MsgID: .spaAuth, sIP: message.sIP, sPort: message.sPort, dIP: message.dIP, dPort: message.dPort,
                    ClientID: message.ClientID, Tstamp: message.Tstamp, SvrIP: message.SvrIP, SvrPort: message.SvrPort, HMAC: message.HMAC, Type: .attacker)
    }

    /// Each sniffed message feeds one attack session.
    @Fair @TLAName("AttackerSpoofAuth") @Action mutating func spoofAuthorization() throws {
        try #when(!authKnowledge.isEmpty)
        let known = #choose(from: authKnowledge) { _ in true }
        authInbox.append(Self.spoof(of: known))
        attackSessions.insert(Self.spoof(of: known))
        authKnowledge.remove(known)
    }

    @Fair @TLAName("AttackerReplayAuth") @Action mutating func replayAuthorization() throws {
        try #when(!authKnowledge.isEmpty)
        let known = #choose(from: authKnowledge) { _ in true }
        authInbox.append(Self.replay(of: known))
        attackSessions.insert(Self.replay(of: known))
        authKnowledge.remove(known)
    }

    /// The attacker opens a link to the (still encrypted) server address of an attack session no link has used.
    @Fair @TLAName("AttackerBrutalAttck") @Action mutating func bruteForce() throws {
        try #when(attackSessions.contains { session in attackerLinks.allSatisfy { session.Tstamp != $0.AuthID } })
        let session = #choose(from: attackSessions) { session in attackerLinks.allSatisfy { session.Tstamp != $0.AuthID } }
        let syn = Packet(sIP: attackerIP, sPort: Self.localPort(attackerCounter, attackerBasePort), dIP: session.SvrIP,
                         dPort: session.SvrPort, Flg: .syn, Type: .attacker)
        attackerCounter += 1
        firewallData.append(syn)
        attackerLinks.insert(AttackerLink(sIP: syn.sIP, sPort: syn.sPort, dIP: syn.dIP, dPort: syn.dPort, State: .synSent,
                                          AuthID: session.Tstamp))
    }

    /// The attacker probes the service a piece of intelligence points at. Upstream then sets `DataKnowledge` to
    /// `AuthKnowledge \ {used}`, so a later probe aims at the controller named in a sniffed SPA message.
    @Fair @TLAName("AttackerProbeSvr") @Action mutating func probeServer() throws {
        try #when(!dataKnowledge.isEmpty)
        let used = #choose(from: dataKnowledge) { _ in true }
        let target = destination(of: used)
        let syn = Packet(sIP: attackerIP, sPort: Self.localPort(attackerCounter, attackerBasePort), dIP: target.IP,
                         dPort: target.Port, Flg: .syn, Type: .attacker)
        attackerCounter += 1
        firewallData.append(syn)
        attackerLinks.insert(AttackerLink(sIP: syn.sIP, sPort: syn.sPort, dIP: syn.dIP, dPort: syn.dPort, State: .synSent,
                                          AuthID: unknownAuthID))
        dataKnowledge = Set(authKnowledge.map { DataIntelligence.second($0) }).subtracting([used])
    }

    @Fair @TLAName("AttackerRcvSynAck") @Action mutating func receiveAttackSynAck() throws {
        try #when(!attackerLinks.isEmpty && !attackerInbox.isEmpty)
        let packet = attackerInbox[0]
        try #when(packet.Flg == .synAck && packet.`Type` == .attacker)
        try #when(attackerLinks.contains { Self.answers(packet, sIP: $0.sIP, sPort: $0.sPort, dIP: $0.dIP, dPort: $0.dPort) })
        let link = #choose(from: attackerLinks) { Self.answers(packet, sIP: $0.sIP, sPort: $0.sPort, dIP: $0.dIP, dPort: $0.dPort) }
        try #when(link.State == .synSent)
        attackerLinks.remove(link)
        attackerLinks.insert(AttackerLink(sIP: link.sIP, sPort: link.sPort, dIP: link.dIP, dPort: link.dPort, State: .established,
                                          AuthID: link.AuthID))
        attackerInbox.remove(at: 0)
        firewallData.append(Self.acknowledgement(of: packet, from: .attacker))
    }

    // MARK: Claims

    @TLAName("DataAccessSafeLaw") @Invariant var attackerNeverConnects: Bool {
        attackerLinks.allSatisfy { $0.State != .established }
    }

    @TLAName("SPASafeLaw") @Invariant var attackerNeverAuthenticates: Bool {
        authenticated.allSatisfy { $0.`Type` != .attacker }
    }

    /// Upstream's `AuthMessageMatch`: every field.
    @TLAName("AuthMessageMatch") static func same(_ m: AuthMessage, _ n: AuthMessage) -> Bool {
        m.MsgID == n.MsgID && m.sIP == n.sIP && m.sPort == n.sPort && m.dIP == n.dIP && m.dPort == n.dPort
            && m.ClientID == n.ClientID && m.Tstamp == n.Tstamp && m.SvrIP == n.SvrIP && m.SvrPort == n.SvrPort
            && m.HMAC == n.HMAC && m.`Type` == n.`Type`
    }

    /// Upstream's `SDP_AclRuleMatch`: `rule` admits the sender of `message` to the user's server on any port.
    @TLAName("SDP_AclRuleMatch") func admits(_ rule: AclRule, _ message: AuthMessage) -> Bool {
        message.sIP == rule.sIP && rule.sPort == matchAny && userServerInfo.IP == rule.dIP
            && userServerInfo.Port == rule.dPort && rule.`protocol` == .tcp && rule.action == .accept
    }

    /// Upstream's `AuthRelateAcl` and `AclRelateAuth`: `rule` is the 3-tuple rule `session` asked for.
    func relates(_ session: AuthMessage, _ rule: AclRule) -> Bool {
        session.sIP == rule.sIP && rule.sPort == matchAny && Self.encrypt(session.SvrIP, key) == rule.dIP
            && Self.encrypt(session.SvrPort, key) == rule.dPort
    }

    @TLAName("SPA_AvailableProperty") @EventuallyAlways var authorizationAvailable: Bool {
        userSessions.allSatisfy { x in authenticated.contains { y in Self.same(x, y) } }
            && authenticated.allSatisfy { x in userSessions.contains { y in Self.same(x, y) } }
            && userSessions.allSatisfy { x in rules.union(agedRules).contains { y in admits(y, x) } }
    }

    @TLAName("SPA_AntiDosProperty") @EventuallyAlways var attacksDefeated: Bool {
        capturedAuth.isSubset(of: userSessions) && capturedAuth.count == attackSessions.count
            && attackSessions.allSatisfy { x in replays.union(spoofs).contains { y in Self.same(x, y) } }
            && replays.allSatisfy { x in attackSessions.contains { y in Self.same(x, y) } }
            && spoofs.allSatisfy { x in attackSessions.contains { y in Self.same(x, y) } }
    }

    /// Upstream's `CliSvrLinkMatch`: the server's control block of the user's link.
    @TLAName("CliSvrLinkMatch") static func pairs(_ c: UserLink, _ s: ServerLink) -> Bool {
        c.dIP == s.sIP && c.sIP == s.dIP && c.dPort == s.sPort && c.sPort == s.dPort
    }

    @TLAName("UserAccessAvailProperty") @EventuallyAlways var userConnects: Bool {
        userLinks.allSatisfy { x in
            x.State == .established
                && serverLinks.contains { y in Self.pairs(x, y) && x.State == y.State }
                && Self.matchesExactRule(sIP: x.sIP, sPort: x.sPort, dIP: x.dIP, dPort: x.dPort, in: rules, matchAny: matchAny)
                || x.State == .synSent
                && serverLinks.allSatisfy { y in !Self.pairs(x, y) }
                && Self.matchesAddressRule(sIP: x.sIP, dIP: x.dIP, dPort: x.dPort, in: agedRules, matchAny: matchAny)
        } && !userLinks.isEmpty
    }

    @TLAName("SvrHidenProperty") @EventuallyAlways var serverHidden: Bool {
        serverLinks.allSatisfy { $0.`Type` != .attacker && $0.State == .established }
            && attackerLinks.allSatisfy { $0.State != .established }
    }

    /// Upstream's `Get3TupleAclRuleSet`: the 3-tuple rules among `rules`.
    @TLAName("Get3TupleAclRuleSet") func addressRules(_ rules: Set<AclRule>) -> Set<AclRule> {
        rules.filter { $0.sPort == matchAny }
    }

    /// The user sessions and the issued rules pair off one to one.
    func sessionsMatch(_ issued: Set<AclRule>) -> Bool {
        userSessions.count == issued.count
            && userSessions.allSatisfy { s in issued.contains { r in relates(s, r) } }
            && issued.allSatisfy { r in userSessions.contains { s in relates(s, r) } }
    }

    @TLAName("FwRuleConsistentProperty") @EventuallyAlways var rulesMatchSessions: Bool {
        sessionsMatch(addressRules(rules.union(agedRules)))
    }

    @TLAName("FwCorrectProperty") @EventuallyAlways var firewallFilters: Bool {
        attackerLinks.allSatisfy { x in
            x.State == .established
                ? !droppedPacket(sIP: x.sIP, sPort: x.sPort, dIP: x.dIP, dPort: x.dPort)
                : droppedPacket(sIP: x.sIP, sPort: x.sPort, dIP: x.dIP, dPort: x.dPort)
        } && userLinks.allSatisfy { x in
            x.State == .established
                ? !droppedPacket(sIP: x.sIP, sPort: x.sPort, dIP: x.dIP, dPort: x.dPort)
                : droppedPacket(sIP: x.sIP, sPort: x.sPort, dIP: x.dIP, dPort: x.dPort)
        }
    }
}
