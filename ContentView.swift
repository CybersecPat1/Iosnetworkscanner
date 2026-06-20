import SwiftUI

struct ContentView: View {
    @StateObject private var scanner = NetworkScanner()
    @StateObject private var browser = BonjourBrowser()

    var body: some View {
        NavigationStack {
            List {
                Section("Scan Status") {
                    LabeledContent("Local IP", value: scanner.localIP ?? "Unknown")
                    LabeledContent("Subnet", value: scanner.subnetDescription ?? "Unknown")
                    LabeledContent("Progress", value: scanner.progressText)
                }

                Section("Discovered Hosts") {
                    if scanner.hosts.isEmpty {
                        ContentUnavailableView(
                            "No hosts yet",
                            systemImage: "network.slash",
                            description: Text("Tap Scan to probe the local network and browse Bonjour services.")
                        )
                    } else {
                        ForEach(scanner.hosts) { host in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(host.displayName)
                                        .font(.headline)
                                    Spacer()
                                    Text(host.ipAddress)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }

                                if !host.openPorts.isEmpty {
                                    Text("Open ports: \(host.openPorts.map(String.init).joined(separator: ", "))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Text(host.details)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section("Bonjour Services") {
                    if browser.services.isEmpty {
                        Text("No Bonjour services found yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(browser.services) { service in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(service.name)
                                    .font(.headline)
                                Text("\(service.type) • \(service.domain)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if let endpoint = service.endpoint {
                                    Text(endpoint)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("Local Scanner")
            .refreshable {
                scanner.scan()
                browser.stop()
                browser.start()
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(browser.isBrowsing ? "Stop Bonjour" : "Bonjour") {
                        browser.isBrowsing ? browser.stop() : browser.start()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(scanner.isScanning ? "Scanning..." : "Scan") {
                        scanner.scan()
                    }
                    .disabled(scanner.isScanning)
                }
            }
        }
    }
}

#Preview {
    ContentView()
}
