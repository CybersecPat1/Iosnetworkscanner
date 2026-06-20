import Foundation
import Network

@MainActor
final class BonjourBrowser: ObservableObject {
    struct Service: Identifiable, Equatable {
        let name: String
        let type: String
        let domain: String
        let endpoint: String?

        var id: String { "\(name)|\(type)|\(domain)|\(endpoint ?? "")" }
    }

    @Published var services: [Service] = []
    @Published var isBrowsing = false

    private var browsers: [NWBrowser] = []
    private let serviceTypes = [
        "_http._tcp",
        "_https._tcp",
        "_ssh._tcp",
        "_smb._tcp",
        "_ipp._tcp",
        "_printer._tcp",
        "_workstation._tcp"
    ]

    func start() {
        guard !isBrowsing else { return }
        isBrowsing = true
        services = []

        browsers = serviceTypes.map { type in
            let descriptor = NWBrowser.Descriptor.bonjour(type: type, domain: nil)
            let browser = NWBrowser(for: descriptor, using: .tcp)
            browser.stateUpdateHandler = { [weak self] state in
                switch state {
                case .failed, .cancelled:
                    Task { @MainActor in self?.refreshBrowsingState() }
                default:
                    break
                }
            }
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                Task { @MainActor in
                    self?.updateServices(from: results)
                }
            }
            browser.start(queue: .global(qos: .userInitiated))
            return browser
        }
    }

    func stop() {
        browsers.forEach { $0.cancel() }
        browsers.removeAll()
        services = []
        isBrowsing = false
    }

    private func refreshBrowsingState() {
        isBrowsing = browsers.contains { browser in
            switch browser.state {
            case .setup, .preparing, .ready:
                return true
            default:
                return false
            }
        }
    }

    private func updateServices(from results: Set<NWBrowser.Result>) {
        var combined: [Service] = []
        for result in results {
            guard case let .service(name, type, domain, _) = result.endpoint else { continue }
            combined.append(Service(name: name, type: type, domain: domain, endpoint: result.endpoint.debugDescription))
        }
        services = combined.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        refreshBrowsingState()
    }
}
