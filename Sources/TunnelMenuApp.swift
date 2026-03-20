import SwiftUI
import Combine

// MARK: - ServerConfig

struct ServerConfig: Identifiable {
    let id: String
    let name: String
    let host: String
    var monitorPort: Int = 20000
    var portForwards: [(Int, Int)] = [(3000, 3000), (8080, 8080), (3007, 3007), (18080, 18080)]
    var bindAddress: String = "0.0.0.0"
    var serverAliveInterval: Int = 30
    var gatewayPorts: Bool = true
}

extension ServerConfig {
    static let all: [ServerConfig] = [
        ServerConfig(id: "builder", name: "Builder", host: "builder"),
        ServerConfig(id: "grappa", name: "Grappa", host: "goro@grappa"),
        ServerConfig(id: "tequila", name: "Tequila", host: "tequila"),
        ServerConfig(id: "ntmgworkspace", name: "NtmgWorkspace", host: "ntmgworkspace"),
    ]
}

// MARK: - ConnectionState

enum ConnectionState: Equatable {
    case disconnected
    case connecting(serverId: String)
    case connected(serverId: String)
    case error(message: String)

    var connectedServerId: String? {
        switch self {
        case .connected(let id): return id
        case .connecting(let id): return id
        default: return nil
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var statusText: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .connecting(let id):
            let name = ServerConfig.all.first { $0.id == id }?.name ?? id
            return "Connecting to \(name)..."
        case .connected(let id):
            let name = ServerConfig.all.first { $0.id == id }?.name ?? id
            return "Connected to \(name)"
        case .error(let msg): return "Error: \(msg)"
        }
    }
}

// MARK: - TunnelManager

@MainActor
class TunnelManager: ObservableObject {
    @Published var state: ConnectionState = .disconnected

    private var process: Process?
    private var connectTimer: DispatchWorkItem?

    static let autosshPath = "/opt/homebrew/bin/autossh"

    func connect(to server: ServerConfig) {
        disconnect()

        state = .connecting(serverId: server.id)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: Self.autosshPath)
        proc.environment = [
            "AUTOSSH_GATETIME": "0",
            "AUTOSSH_LOGLEVEL": "7",
            "PATH": "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": NSHomeDirectory(),
            "SSH_AUTH_SOCK": ProcessInfo.processInfo.environment["SSH_AUTH_SOCK"] ?? "",
        ]

        var args = ["-M", "\(server.monitorPort)", "-N"]
        args += ["-o", "ServerAliveInterval=\(server.serverAliveInterval)"]
        args += ["-o", "ServerAliveCountMax=3"]
        if server.gatewayPorts {
            args += ["-o", "GatewayPorts=yes"]
        }
        for (local, remote) in server.portForwards {
            args += ["-L", "\(server.bindAddress):\(local):localhost:\(remote)"]
        }
        args.append(server.host)
        proc.arguments = args

        let serverId = server.id
        proc.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self else { return }
                if case .connected(let id) = self.state, id == serverId {
                    if proc.terminationStatus != 0 {
                        self.state = .error(message: "\(server.name) exited (\(proc.terminationStatus))")
                    } else {
                        self.state = .disconnected
                    }
                } else if case .connecting(let id) = self.state, id == serverId {
                    self.state = .error(message: "\(server.name) failed to start")
                }
                self.process = nil
            }
        }

        do {
            try proc.run()
        } catch {
            state = .error(message: error.localizedDescription)
            return
        }

        self.process = proc

        // Check after 2 seconds if process is still alive → connected
        let timer = DispatchWorkItem { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                if case .connecting(let id) = self.state, id == serverId,
                   self.process?.isRunning == true {
                    self.state = .connected(serverId: serverId)
                }
            }
        }
        connectTimer = timer
        DispatchQueue.global().asyncAfter(deadline: .now() + 2, execute: timer)
    }

    func disconnect() {
        connectTimer?.cancel()
        connectTimer = nil

        guard let proc = process, proc.isRunning else {
            process = nil
            state = .disconnected
            return
        }

        // Clear the termination handler so it doesn't interfere
        proc.terminationHandler = nil
        proc.terminate() // SIGTERM

        // Wait up to 2 seconds, then SIGINT
        DispatchQueue.global().async {
            let deadline = Date().addingTimeInterval(2)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.1)
            }
            if proc.isRunning {
                proc.interrupt() // SIGINT
                proc.waitUntilExit()
            }
        }

        process = nil
        state = .disconnected
    }

    func toggle(server: ServerConfig) {
        if state.connectedServerId == server.id {
            disconnect()
        } else {
            connect(to: server)
        }
    }

    func cleanup() {
        disconnect()
    }
}

// MARK: - App

@main
struct TunnelMenuApp: App {
    @StateObject private var manager = TunnelManager()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        MenuBarExtra {
            MenuContent(manager: manager)
        } label: {
            MenuBarLabel(state: manager.state)
        }
    }

    init() {
        // Hide dock icon
        DispatchQueue.main.async {
            NSApp.setActivationPolicy(.accessory)
        }

        // Cleanup on app termination
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            // Note: manager cleanup is handled via MenuContent's onDisappear
        }
    }
}

// MARK: - Menu Bar Label

struct MenuBarLabel: View {
    let state: ConnectionState

    var body: some View {
        switch state {
        case .connected(let id):
            let name = ServerConfig.all.first { $0.id == id }?.name ?? id
            Label(name, systemImage: "network")
        case .connecting:
            Label("Connecting", systemImage: "network.badge.shield.half.filled")
        case .error:
            Label("Error", systemImage: "network.slash")
        case .disconnected:
            Label("Tunnel", systemImage: "network.slash")
        }
    }
}

// MARK: - Menu Content

struct MenuContent: View {
    @ObservedObject var manager: TunnelManager

    var body: some View {
        // Status header
        Text(manager.state.statusText)
            .font(.headline)

        Divider()

        // Server list
        ForEach(ServerConfig.all) { server in
            Button {
                manager.toggle(server: server)
            } label: {
                HStack {
                    if manager.state.connectedServerId == server.id {
                        Image(systemName: "checkmark")
                    }
                    Text(server.name)
                }
            }
        }

        // Disconnect button (only when connected)
        if manager.state.isConnected {
            Divider()
            Button("Disconnect") {
                manager.disconnect()
            }
        }

        Divider()

        Button("Quit") {
            manager.cleanup()
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
