import Foundation
import Network
import Darwin

// User-initiated probes, explicitly restricted to Wi-Fi. No router
// credentials or HTTP request. Every destination is a catalog target
// whose resolved IPv4 must be public (see PublicIPv4), so a probe can
// never be aimed at the LAN.

/// Cooperative cancellation that also interrupts an in-flight wait:
/// cancelling finishes the current TCP/UDP waiter immediately and the
/// ICMP poll loop checks the flag every 100 ms.
final class ProbeCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var handlers: [Int: () -> Void] = [:]
    private var nextHandlerID = 0
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    @discardableResult
    func onCancel(_ handler: @escaping () -> Void) -> Int {
        lock.lock()
        if cancelled { lock.unlock(); handler(); return -1 }
        nextHandlerID += 1
        handlers[nextHandlerID] = handler
        let id = nextHandlerID
        lock.unlock()
        return id
    }
    /// Finished samples unregister so a long discovery does not
    /// retain every waiter/connection until the whole round ends.
    func removeHandler(_ id: Int) {
        lock.lock(); handlers[id] = nil; lock.unlock()
    }
    func cancel() {
        lock.lock()
        guard !cancelled else { lock.unlock(); return }
        cancelled = true
        let pending = Array(handlers.values)
        handlers = [:]
        lock.unlock()
        pending.forEach { $0() }
    }
}

enum ProbeKind: String, Codable, CaseIterable {
    case icmp = "ICMP", tcp = "TCP", udpDNS = "UDP DNS", udpBeacon = "UDP Beacon"
    /// Arabic-first display label; the raw value stays the stored
    /// record code and never reaches the screen on its own.
    var label: String {
        switch self {
        case .icmp: return "صدى ICMP"
        case .tcp: return "اتصال TCP"
        case .udpDNS: return "أسماء DNS عبر UDP"
        case .udpBeacon: return "منارة صدى UDP"
        }
    }
    var explanation: String {
        switch self {
        case .icmp: return "زمن رد المضيف نفسه على رسائل الصدى (ICMP)."
        case .tcp: return "زمن إنشاء اتصال TCP حتى اكتمال المصافحة."
        case .udpDNS: return "زمن رد خادم الأسماء على استعلام DNS عبر UDP (المنفذ 53)."
        case .udpBeacon: return "زمن رد منارة الصدى الموثقة لمنطقة الاستضافة عبر UDP."
        }
    }
    /// Per-sample timeout, displayed next to the timeout count.
    var timeoutSeconds: Int {
        switch self {
        case .tcp: return 3
        case .icmp, .udpDNS, .udpBeacon: return 2
        }
    }
}
/// Failure taxonomy, identical for every method: a matching reply
/// is `reply`; silence until the deadline is `timeout` (counted as
/// loss); an explicit refusal/error answer (DNS SERVFAIL, ICMP
/// destination-unreachable, TCP/UDP refusal) or a local setup
/// failure (resolution, non-public address, no Wi-Fi interface,
/// NWConnection `.waiting` for a viable path) is `unavailable` and
/// aborts without counting as loss. `.waiting` in particular must
/// not ride out the deadline and be reported as packet loss: the
/// probe never reached the wire.
enum EchoResult: Equatable { case reply(Double), timeout, unavailable, cancelled }

enum NetworkProbe {
    /// Legacy fixed destination, kept so old records stay comparable.
    static func sample() async -> EchoResult {
        await sampleTCP(host: "1.1.1.1", port: 443, token: nil)
    }

    static func sampleTCP(host: String, port: UInt16, token: ProbeCancellation?) async -> EchoResult {
        // Same public-IPv4 guard as every other method: resolve
        // first and connect to that address, so a hostname can
        // never rebind the probe onto the LAN.
        guard let resolved = await resolveTimed(host, token: token) else { return .unavailable }
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return .unavailable }
        return await withCheckedContinuation { continuation in
            let params = NWParameters.tcp
            params.requiredInterfaceType = .wifi
            let connection = NWConnection(host: NWEndpoint.Host(resolved.ip), port: nwPort, using: params)
            let queue = DispatchQueue(label: "zte.probe.tcp")
            let waiter = ProbeWaiter(connection: connection, continuation: continuation,
                                     start: DispatchTime.now().uptimeNanoseconds)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: waiter.finish(.reply(waiter.elapsedMS))
                case .failed, .cancelled, .waiting: waiter.finish(.unavailable)
                default: break
                }
            }
            let handlerID = token?.onCancel { queue.async { waiter.finish(.cancelled) } } ?? -1
            waiter.onFinish = { token?.removeHandler(handlerID) }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 3) { waiter.finish(.timeout) }
        }
    }

    /// UDP DNS query to a public resolver. Timing starts at send;
    /// only a reply with matching transaction id and QR bit counts.
    static func sampleDNS(host: String, token: ProbeCancellation?) async -> EchoResult {
        guard PublicIPv4.isPublic(host) else { return .unavailable }
        let id = UInt16.random(in: UInt16.min...UInt16.max)
        guard let query = DNSProbePacket.query(id: id) else { return .unavailable }
        return await withCheckedContinuation { continuation in
            let params = NWParameters.udp
            params.requiredInterfaceType = .wifi
            let connection = NWConnection(host: NWEndpoint.Host(host), port: 53, using: params)
            let queue = DispatchQueue(label: "zte.probe.dns")
            let waiter = ProbeWaiter(connection: connection, continuation: continuation,
                                     start: DispatchTime.now().uptimeNanoseconds)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    waiter.markSent()
                    connection.send(content: Data(query), completion: .contentProcessed { error in
                        if error != nil { waiter.finish(.unavailable); return }
                        Self.receiveDNS(connection: connection, waiter: waiter, id: id)
                    })
                case .failed, .cancelled, .waiting: waiter.finish(.unavailable)
                default: break
                }
            }
            let handlerID = token?.onCancel { queue.async { waiter.finish(.cancelled) } } ?? -1
            waiter.onFinish = { token?.removeHandler(handlerID) }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 2) { waiter.finish(.timeout) }
        }
    }

    /// Documented UDP echo beacon (AWS GameLift / Azure PlayFab).
    /// The hostname is resolved first and every A record must be
    /// public; the datagram then goes to that IP so DNS rebinding
    /// cannot redirect it. Only a reply matching the documented
    /// wire format and this probe's nonce counts.
    static func sampleBeacon(host: String, port: UInt16, beacon: BeaconKind,
                             token: ProbeCancellation?) async -> EchoResult {
        guard let resolved = await resolveTimed(host, token: token) else { return .unavailable }
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return .unavailable }
        let nonce = UInt64.random(in: UInt64.min...UInt64.max)
        let payload = BeaconPacket.payload(kind: beacon, nonce: nonce)
        return await withCheckedContinuation { continuation in
            let params = NWParameters.udp
            params.requiredInterfaceType = .wifi
            let connection = NWConnection(host: NWEndpoint.Host(resolved.ip), port: nwPort, using: params)
            let queue = DispatchQueue(label: "zte.probe.beacon")
            let waiter = ProbeWaiter(connection: connection, continuation: continuation,
                                     start: DispatchTime.now().uptimeNanoseconds)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    waiter.markSent()
                    connection.send(content: Data(payload), completion: .contentProcessed { error in
                        if error != nil { waiter.finish(.unavailable); return }
                        Self.receiveBeacon(connection: connection, waiter: waiter,
                                           beacon: beacon, nonce: nonce)
                    })
                case .failed, .cancelled, .waiting: waiter.finish(.unavailable)
                default: break
                }
            }
            let handlerID = token?.onCancel { queue.async { waiter.finish(.cancelled) } } ?? -1
            waiter.onFinish = { token?.removeHandler(handlerID) }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 2) { waiter.finish(.timeout) }
        }
    }

    /// Times system-resolver DNS resolution of a catalog hostname
    /// (the resolver may answer from cache; the UI says so) and
    /// returns one public IPv4. IP literals need no resolution and
    /// report `ms == nil`.
    /// A stray or mismatched datagram is not a verdict: keep
    /// receiving until the waiter's deadline. A matching DNS error
    /// answer (SERVFAIL/REFUSED) is `unavailable`, never a reply.
    private static func receiveDNS(connection: NWConnection,
                                   waiter: ProbeWaiter, id: UInt16) {
        connection.receiveMessage { data, _, _, error in
            if error != nil { waiter.finish(.unavailable); return }
            guard let data else {
                receiveDNS(connection: connection, waiter: waiter, id: id); return
            }
            switch DNSProbePacket.responseCode([UInt8](data), id: id) {
            case .some(0): waiter.finish(.reply(waiter.elapsedMS))
            case .some: waiter.finish(.unavailable)
            case .none:
                receiveDNS(connection: connection, waiter: waiter, id: id)
            }
        }
    }

    private static func receiveBeacon(connection: NWConnection,
                                      waiter: ProbeWaiter,
                                      beacon: BeaconKind, nonce: UInt64) {
        connection.receiveMessage { data, _, _, error in
            if error != nil { waiter.finish(.unavailable); return }
            if let data, BeaconPacket.matches([UInt8](data), kind: beacon, nonce: nonce) {
                waiter.finish(.reply(waiter.elapsedMS))
            } else {
                receiveBeacon(connection: connection, waiter: waiter,
                              beacon: beacon, nonce: nonce)
            }
        }
    }

    /// `getaddrinfo` itself cannot be interrupted, so it runs on a
    /// background queue and the caller stops waiting after
    /// `timeoutSeconds` or on cancellation; a late answer is
    /// discarded. Abandoned lookups keep their thread until the
    /// resolver answers, so concurrency is capped: past the cap a
    /// new resolution fails as unavailable instead of piling more
    /// stuck threads onto a hung resolver (discovery resolves many
    /// hostnames back to back).
    private static let resolveGate = ResolveGate(limit: 2)
    static func resolveTimed(_ host: String,
                             token: ProbeCancellation? = nil,
                             timeoutSeconds: Double = 2) async -> (ip: String, ms: Double?)? {
        if PublicIPv4.isPublic(host) { return (host, nil) }
        if token?.isCancelled == true { return nil }
        return await withCheckedContinuation { continuation in
            let waiter = ResolveWaiter(continuation: continuation)
            let handlerID = token?.onCancel { waiter.finish(nil) } ?? -1
            waiter.onFinish = { token?.removeHandler(handlerID) }
            DispatchQueue.global(qos: .utility).asyncAfter(
                deadline: .now() + timeoutSeconds) { waiter.finish(nil) }
            DispatchQueue.global(qos: .utility).async {
                guard resolveGate.acquire() else { waiter.finish(nil); return }
                defer { resolveGate.release() }
                let start = DispatchTime.now().uptimeNanoseconds
                guard let ip = resolvePublicIPv4(host) else {
                    waiter.finish(nil); return
                }
                let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                waiter.finish((ip, ms))
            }
        }
    }
}

private final class ProbeWaiter: @unchecked Sendable {
    private let connection: NWConnection
    private var continuation: CheckedContinuation<EchoResult, Never>?
    private var start: UInt64
    // All calls are serialized on the same dedicated connection queue.
    init(connection: NWConnection, continuation: CheckedContinuation<EchoResult, Never>, start: UInt64) {
        self.connection = connection; self.continuation = continuation; self.start = start
    }
    var elapsedMS: Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }
    var onFinish: (() -> Void)?
    func markSent() { start = DispatchTime.now().uptimeNanoseconds }
    func finish(_ result: EchoResult) {
        guard let continuation else { return }
        self.continuation = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
        onFinish?(); onFinish = nil
        continuation.resume(returning: result)
    }
}

private final class ResolveWaiter: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<(ip: String, ms: Double?)?, Never>?
    var onFinish: (() -> Void)?
    init(continuation: CheckedContinuation<(ip: String, ms: Double?)?, Never>) {
        self.continuation = continuation
    }
    func finish(_ value: (ip: String, ms: Double?)?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        if pending != nil { onFinish?(); onFinish = nil }
        pending?.resume(returning: value)
    }
}

/// Counting gate for uninterruptible `getaddrinfo` calls.
private final class ResolveGate: @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int
    private var inFlight = 0
    init(limit: Int) { self.limit = limit }
    func acquire() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard inFlight < limit else { return false }
        inFlight += 1
        return true
    }
    func release() {
        lock.lock(); defer { lock.unlock() }
        inFlight = max(0, inFlight - 1)
    }
}

/// RFC 792 echo framing. A unique payload plus sequence identifies the reply on each datagram socket.
enum ICMPEchoPacket {
    static func checksum(_ bytes:[UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i < bytes.count {
            sum += UInt32(bytes[i]) << 8
            if i+1 < bytes.count { sum += UInt32(bytes[i+1]) }
            sum = (sum & 0xffff) + (sum >> 16)
            i += 2
        }
        return ~UInt16(truncatingIfNeeded:sum)
    }
    static func request(sequence:UInt16,nonce:UInt64) -> [UInt8] {
        let identifier = UInt16(truncatingIfNeeded:nonce >> 32)
        var bytes:[UInt8] = [8,0,0,0,UInt8(identifier >> 8),UInt8(truncatingIfNeeded:identifier),
                            UInt8(sequence >> 8),UInt8(truncatingIfNeeded:sequence)]
        for shift in stride(from:56,through:0,by:-8) { bytes.append(UInt8(truncatingIfNeeded:nonce >> shift)) }
        let sum = checksum(bytes)
        bytes[2] = UInt8(sum >> 8); bytes[3] = UInt8(truncatingIfNeeded:sum)
        return bytes
    }
    static func matches(_ datagram:[UInt8],request:[UInt8]) -> Bool {
        guard let first = datagram.first, request.count == 16 else { return false }
        var offset = 0
        if first >> 4 == 4 {
            offset = Int(first & 0x0f) * 4
            guard offset >= 20, datagram.count >= offset, datagram[9] == 1 else { return false }
        }
        guard datagram.count == offset + request.count else { return false }
        let reply = Array(datagram.dropFirst(offset))
        // Datagram ICMP implementations can rewrite the identifier, so compare the complete random payload and sequence.
        return reply[0] == 0 && reply[1] == 0 && checksum(reply) == 0 &&
            Array(reply[6...]) == Array(request[6...])
    }
    /// ICMP destination-unreachable (type 3): an explicit refusal,
    /// classified `unavailable` like a TCP/UDP refusal instead of
    /// silently counting as packet loss.
    static func isUnreachable(_ datagram:[UInt8]) -> Bool {
        guard let first = datagram.first else { return false }
        var offset = 0
        if first >> 4 == 4 {
            offset = Int(first & 0x0f) * 4
            guard offset >= 20, datagram.count > offset, datagram[9] == 1 else { return false }
        }
        return datagram.count > offset && datagram[offset] == 3
    }
    /// Destination-unreachable answering *this* request. The error
    /// usually comes from an intermediate router, not the target,
    /// so a source-address check alone ignores it and the refusal
    /// is miscounted as loss. RFC 792 embeds the original IP header
    /// plus the first 8 bytes of the request: accept the error
    /// from any source only when that embedded copy names the
    /// target and carries this request's sequence.
    static func isUnreachable(_ datagram:[UInt8],request:[UInt8],
                              targetOctets:[UInt8]) -> Bool {
        guard isUnreachable(datagram), request.count == 16,
              targetOctets.count == 4, let first = datagram.first else { return false }
        var offset = 0
        if first >> 4 == 4 { offset = Int(first & 0x0f) * 4 }
        let embedded = offset + 8
        guard embedded + 20 <= datagram.count,
              datagram[embedded] >> 4 == 4 else { return false }
        let embeddedHeader = Int(datagram[embedded] & 0x0f) * 4
        guard embeddedHeader >= 20,
              embedded + embeddedHeader + 8 <= datagram.count,
              datagram[embedded + 9] == 1,
              Array(datagram[(embedded + 16)..<(embedded + 20)]) == targetOctets
        else { return false }
        let embeddedICMP = embedded + embeddedHeader
        return datagram[embeddedICMP] == 8
            && datagram[embeddedICMP + 6] == request[6]
            && datagram[embeddedICMP + 7] == request[7]
    }
}

extension NetworkProbe {
    static func wifiInterface(timeoutSeconds: Double = 2) async -> UInt32? {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor(requiredInterfaceType:.wifi)
            let queue = DispatchQueue(label:"zte.echo.wifi")
            let wait = InterfaceWaiter(monitor:monitor,continuation:continuation)
            monitor.pathUpdateHandler = { path in
                // An initially unsatisfied path is not a verdict:
                // keep waiting until Wi-Fi appears or the timeout.
                guard path.status == .satisfied, path.usesInterfaceType(.wifi),
                      let iface = path.availableInterfaces.first(where:{$0.type == .wifi}) else { return }
                let index = iface.name.withCString { if_nametoindex($0) }
                wait.finish(index == 0 ? nil : index)
            }
            monitor.start(queue:queue)
            queue.asyncAfter(deadline:.now()+max(0.05,timeoutSeconds)) { wait.finish(nil) }
        }
    }

    static func echo(interface:UInt32,sequence:UInt16) async -> EchoResult {
        await echo(host: "1.1.1.1", interface: interface, sequence: sequence, token: nil)
    }

    static func echo(host:String,interface:UInt32,sequence:UInt16,token:ProbeCancellation?) async -> EchoResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos:.utility).async {
                continuation.resume(returning: echoSync(host:host,interface:interface,sequence:sequence,token:token))
            }
        }
    }

    /// Resolves a catalog hostname to one public IPv4. Every A record
    /// must be public; a single private answer refuses the target so
    /// DNS rebinding cannot aim the probe at the LAN.
    static func resolvePublicIPv4(_ host:String) -> String? {
        if PublicIPv4.isPublic(host) { return host }
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return nil }
        defer { freeaddrinfo(first) }
        var addresses = [String]()
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let node = cursor {
            if node.pointee.ai_family == AF_INET, let raw = node.pointee.ai_addr {
                var addr = raw.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                let rendered = withUnsafePointer(to: &addr.sin_addr) {
                    inet_ntop(AF_INET, $0, &buffer, socklen_t(INET_ADDRSTRLEN))
                }
                if rendered != nil {
                    addresses.append(String(cString: buffer))
                }
            }
            cursor = node.pointee.ai_next
        }
        guard !addresses.isEmpty, addresses.allSatisfy(PublicIPv4.isPublic) else { return nil }
        return addresses[0]
    }

    private static func echoSync(host:String,interface:UInt32,sequence:UInt16,token:ProbeCancellation?) -> EchoResult {
        guard interface != 0, let ipv4 = resolvePublicIPv4(host) else { return .unavailable }
        if token?.isCancelled == true { return .cancelled }
        let fd = Darwin.socket(AF_INET,SOCK_DGRAM,IPPROTO_ICMP)
        guard fd >= 0 else { return .unavailable }
        defer { Darwin.close(fd) }
        var index = interface
        guard Darwin.setsockopt(fd,IPPROTO_IP,IP_BOUND_IF,&index,socklen_t(MemoryLayout<UInt32>.size)) == 0 else { return .unavailable }
        let flags = Darwin.fcntl(fd,F_GETFL,0)
        guard flags >= 0, Darwin.fcntl(fd,F_SETFL,flags | O_NONBLOCK) == 0 else { return .unavailable }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        guard ipv4.withCString({ Darwin.inet_pton(AF_INET,$0,&addr.sin_addr) }) == 1 else { return .unavailable }
        let packet = ICMPEchoPacket.request(sequence:sequence,nonce:UInt64.random(in:UInt64.min...UInt64.max))
        let start = DispatchTime.now().uptimeNanoseconds
        let sent = packet.withUnsafeBytes { bytes in
            withUnsafePointer(to:&addr) { pointer in
                pointer.withMemoryRebound(to:sockaddr.self,capacity:1) {
                    Darwin.sendto(fd,bytes.baseAddress,bytes.count,0,$0,socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent == packet.count else { return .unavailable }
        let deadline = start + 2_000_000_000
        while DispatchTime.now().uptimeNanoseconds < deadline {
            if token?.isCancelled == true { return .cancelled }
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { break }
            // Poll in slices so cancellation interrupts the wait
            // instead of only discarding its result afterwards.
            let ms = max(1,min(100,Int32((deadline-now)/1_000_000)))
            var event = pollfd(fd:fd,events:Int16(POLLIN),revents:0)
            let available = Darwin.poll(&event,1,ms)
            if available == 0 { continue }
            if available < 0 {
                if errno == EINTR { continue }
                return .unavailable
            }
            if event.revents & Int16(POLLIN) == 0 { return .unavailable }
            var source = sockaddr_in()
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            var buffer = [UInt8](repeating:0,count:2048)
            let count = buffer.withUnsafeMutableBytes { bytes in
                withUnsafeMutablePointer(to:&source) { pointer in
                    pointer.withMemoryRebound(to:sockaddr.self,capacity:1) {
                        Darwin.recvfrom(fd,bytes.baseAddress,bytes.count,0,$0,&size)
                    }
                }
            }
            if count < 0 {
                if errno == EAGAIN || errno == EINTR { continue }
                return .unavailable
            }
            guard count > 0, source.sin_family == sa_family_t(AF_INET) else { continue }
            let datagram = Array(buffer.prefix(count))
            // An intermediate router's unreachable carries a
            // different source address; the embedded original
            // packet is what ties it to this request.
            let targetOctets = ipv4.split(separator:".").compactMap { UInt8($0) }
            if ICMPEchoPacket.isUnreachable(datagram,request:packet,
                                            targetOctets:targetOctets) {
                return .unavailable
            }
            guard source.sin_addr.s_addr == addr.sin_addr.s_addr else { continue }
            if ICMPEchoPacket.matches(datagram,request:packet) {
                return .reply(Double(DispatchTime.now().uptimeNanoseconds-start)/1_000_000)
            }
            if ICMPEchoPacket.isUnreachable(datagram) {
                return .unavailable
            }
        }
        return token?.isCancelled == true ? .cancelled : .timeout
    }
}

private final class InterfaceWaiter: @unchecked Sendable {
    private let monitor: NWPathMonitor
    private var continuation: CheckedContinuation<UInt32?,Never>?
    init(monitor:NWPathMonitor,continuation:CheckedContinuation<UInt32?,Never>) {
        self.monitor = monitor; self.continuation = continuation
    }
    // Both the monitor handler and timeout run on the same serial queue.
    func finish(_ index:UInt32?) {
        guard let continuation else { return }
        self.continuation = nil
        monitor.pathUpdateHandler = nil
        monitor.cancel()
        continuation.resume(returning:index)
    }
}
