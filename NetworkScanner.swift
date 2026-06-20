import Foundation
import Network
import SwiftUI

@MainActor
final class NetworkScanner: ObservableObject {
    struct Host: Identifiable, Equatable {
        let ipAddress: String
        let hostName: String?
        let openPorts: [Int]
        let lastSeen: Date

        var id: String { ipAddress }

        var displayName: String {
            if let hostName, !hostName.isEmpty {
                return hostName
            }
            return ipAddress
        }

        var details: String {
            let formatter = DateFormatter()
            formatter.timeStyle = .short
            formatter.dateStyle = .none
            let seen = formatter.string(from: lastSeen)
            return "Last seen \(seen)"
        }
    }

    @Published var hosts: [Host] = []
    @Published var isScanning = false
    @Published var localIP: String?
    @Published var subnetDescription: String?

    private let probePorts = [22, 80, 135, 139, 443, 445, 548, 8080]
    private let connectionTimeout: UInt64 = 900_000_000

    var progressText: String {
        isScanning ? "Scanning..." : "Idle"
    }

    func scan() {
        guard !isScanning else { return }
        isScanning = true
        hosts = []

        Task {
            defer { isScanning = false }

            guard let local = Self.findLocalIPv4Address() else {
                localIP = nil
                subnetDescription = nil
                return
            }

            localIP = local.address
            let subnet = Self.subnetRange(for: local.address, netmask: local.netmask)
            subnetDescription = "\(subnet.network)/\(subnet.prefixLength)"

            let candidates = Self.addresses(in: subnet)
                .filter { $0 != local.address }
                .prefix(254)

            var results: [Host] = []
            await withTaskGroup(of: Host?.self) { group in
                for address in candidates {
                    group.addTask { [probePorts, connectionTimeout] in
                        let openPorts = await Self.probe(address: address, ports: probePorts, timeoutNanoseconds: connectionTimeout)
                        guard !openPorts.isEmpty else { return nil }
                        let name = Self.reverseDNS(for: address)
                        return Host(ipAddress: address, hostName: name, openPorts: openPorts.sorted(), lastSeen: Date())
                    }
                }

                for await result in group {
                    if let result {
                        results.append(result)
                        results.sort { $0.ipAddress.localizedStandardCompare($1.ipAddress) == .orderedAscending }
                        hosts = results
                    }
                }
            }
        }
    }

    private static func probe(address: String, ports: [Int], timeoutNanoseconds: UInt64) async -> [Int] {
        var openPorts: [Int] = []

        for port in ports {
            if await canConnect(to: address, port: port, timeoutNanoseconds: timeoutNanoseconds) {
                openPorts.append(port)
            }
        }

        return openPorts
    }

    private static func canConnect(to address: String, port: Int, timeoutNanoseconds: UInt64) async -> Bool {
        await withCheckedContinuation { continuation in
            let endpoint = NWEndpoint.Host(address)
            let connection = NWConnection(
                host: endpoint,
                port: NWEndpoint.Port(rawValue: UInt16(port))!,
                using: .tcp
            )
            let queue = DispatchQueue(label: "scanner.connection.\(address).\(port)")
            var finished = false

            func complete(_ value: Bool) {
                guard !finished else { return }
                finished = true
                connection.cancel()
                continuation.resume(returning: value)
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    complete(true)
                case .failed, .cancelled:
                    complete(false)
                default:
                    break
                }
            }

            connection.start(queue: queue)

            queue.asyncAfter(deadline: .now() + .nanoseconds(Int(timeoutNanoseconds))) {
                complete(false)
            }
        }
    }

    private static func reverseDNS(for address: String) -> String? {
        var storage = sockaddr_in()
        storage.sin_len = __uint8_t(MemoryLayout<sockaddr_in>.size)
        storage.sin_family = sa_family_t(AF_INET)
        inet_pton(AF_INET, address, &storage.sin_addr)

        var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let result = withUnsafePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in>.size), &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NAMEREQD)
            }
        }

        guard result == 0 else { return nil }
        return String(cString: hostBuffer)
    }

    private struct LocalAddress {
        let address: String
        let netmask: String
    }

    private struct Subnet {
        let network: String
        let prefixLength: Int
        let hostCount: Int
    }

    private static func findLocalIPv4Address() -> LocalAddress? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let addr = current.pointee
            let family = addr.ifa_addr.pointee.sa_family
            guard family == UInt8(AF_INET), let name = String(validatingUTF8: addr.ifa_name), name != "lo0" else {
                pointer = addr.ifa_next
                continue
            }

            let address = ipv4String(from: addr.ifa_addr)
            let netmask = ipv4String(from: addr.ifa_netmask)
            if let address, let netmask {
                return LocalAddress(address: address, netmask: netmask)
            }

            pointer = addr.ifa_next
        }

        return nil
    }

    private static func ipv4String(from pointer: UnsafeMutablePointer<sockaddr>?) -> String? {
        guard let pointer else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        let family = pointer.pointee.sa_family
        guard family == UInt8(AF_INET) else { return nil }
        let address = withUnsafePointer(to: pointer.pointee) {
            $0.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sockaddr in
                inet_ntop(AF_INET, &sockaddr.pointee.sin_addr, &buffer, socklen_t(buffer.count))
            }
        }
        guard address != nil else { return nil }
        return String(cString: buffer)
    }

    private static func subnetRange(for address: String, netmask: String) -> Subnet {
        let addressInt = ipv4ToUInt32(address)
        let maskInt = ipv4ToUInt32(netmask)
        let networkInt = addressInt & maskInt
        let prefixLength = maskInt.nonzeroBitCount
        let hostBits = max(0, 32 - prefixLength)
        let hostCount = hostBits >= 31 ? Int(UInt32.max) : max(0, (1 << hostBits) - 2)
        return Subnet(network: uint32ToIPv4(networkInt), prefixLength: prefixLength, hostCount: hostCount)
    }

    private static func addresses(in subnet: Subnet) -> [String] {
        let networkInt = ipv4ToUInt32(subnet.network)
        guard subnet.prefixLength < 31 else { return [subnet.network] }
        let firstHost = networkInt + 1
        let lastHost = networkInt + UInt32(subnet.hostCount)
        guard firstHost <= lastHost else { return [] }
        return (firstHost...lastHost).map(uint32ToIPv4(_:))
    }

    private static func ipv4ToUInt32(_ string: String) -> UInt32 {
        var addr = in_addr()
        inet_pton(AF_INET, string, &addr)
        return UInt32(bigEndian: addr.s_addr)
    }

    private static func uint32ToIPv4(_ value: UInt32) -> String {
        var value = value.bigEndian
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &value, &buffer, socklen_t(buffer.count))
        return String(cString: buffer)
    }
}
