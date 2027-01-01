import Foundation
import Network
import Darwin

// User-initiated TCP handshake probe, explicitly restricted to Wi-Fi. No router credentials or HTTP request.
enum NetworkProbe {
    static func sample() async -> EchoResult {
        await withCheckedContinuation { continuation in
            let params = NWParameters.tcp
            params.requiredInterfaceType = .wifi
            let connection = NWConnection(host:"1.1.1.1",port:443,using:params)
            let queue = DispatchQueue(label:"zte.probe.sample")
            let start = DispatchTime.now().uptimeNanoseconds
            let waiter = ProbeWaiter(connection:connection,continuation:continuation,start:start)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: waiter.finish(success:true)
                case .failed,.cancelled: waiter.finish(success:false)
                default: break
                }
            }
            connection.start(queue:queue)
            queue.asyncAfter(deadline:.now()+3) { waiter.finish(success:false,timedOut:true) }
        }
    }
}
private final class ProbeWaiter: @unchecked Sendable {
    private let connection: NWConnection
    private var continuation: CheckedContinuation<EchoResult,Never>?
    private let start: UInt64
    // All calls are serialized on the same dedicated connection queue.
    init(connection: NWConnection,continuation: CheckedContinuation<EchoResult,Never>,start: UInt64) {
        self.connection = connection; self.continuation = continuation; self.start = start
    }
    func finish(success:Bool,timedOut:Bool = false) {
        guard let continuation else { return }
        self.continuation = nil
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds-start)/1_000_000
        connection.stateUpdateHandler = nil
        connection.cancel()
        continuation.resume(returning:success ? .reply(elapsed) : (timedOut ? .timeout : .unavailable))
    }
}

enum ProbeKind: String, Codable { case icmp = "ICMP", tcp = "TCP" }
enum EchoResult { case reply(Double), timeout, unavailable }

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
}

extension NetworkProbe {
    static func wifiInterface() async -> UInt32? {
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
            queue.asyncAfter(deadline:.now()+2) { wait.finish(nil) }
        }
    }
    static func echo(interface:UInt32,sequence:UInt16) async -> EchoResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos:.utility).async {
                let result = echoSync(interface:interface,sequence:sequence)
                continuation.resume(returning:result)
            }
        }
    }
    private static func echoSync(interface:UInt32,sequence:UInt16) -> EchoResult {
        guard interface != 0 else { return .unavailable }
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
        guard "1.1.1.1".withCString({ Darwin.inet_pton(AF_INET,$0,&addr.sin_addr) }) == 1 else { return .unavailable }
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
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { break }
            let ms = max(1,Int32((deadline-now)/1_000_000))
            var event = pollfd(fd:fd,events:Int16(POLLIN),revents:0)
            let available = Darwin.poll(&event,1,ms)
            if available == 0 { break }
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
            guard count > 0, source.sin_family == sa_family_t(AF_INET), source.sin_addr.s_addr == addr.sin_addr.s_addr else { continue }
            if ICMPEchoPacket.matches(Array(buffer.prefix(count)),request:packet) {
                return .reply(Double(DispatchTime.now().uptimeNanoseconds-start)/1_000_000)
            }
        }
        return .timeout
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
