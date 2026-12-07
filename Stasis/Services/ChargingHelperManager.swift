import Foundation
import ServiceManagement
import os
import os.log

enum ChargingHelperStatus {
    case notInstalled
    case requiresApproval
    case installed
    /// Registered and enabled, but the daemon doesn't answer: launchd still holds a registration
    /// from an older copy of the app (moved, or signed by another team), so it can't launch for this one.
    case notResponding
}

@MainActor
@Observable
class ChargingHelperManager {
    static let shared = ChargingHelperManager()

    private static let machServiceName = "com.yashmouje.stasis.charging-helper"
    private static let plistName = "com.yashmouje.stasis.charging-helper.plist"

    private let service: SMAppService
    private var connection: NSXPCConnection?
    private let logger = Logger(
        subsystem: "com.yashmouje.stasis",
        category: "ChargingHelperManager"
    )

    private(set) var helperStatus: ChargingHelperStatus
    private(set) var repairError: String?
    /// The result of the last ping while enabled; nil until checked.
    private var respondsToPing: Bool?

    var isInstalled: Bool {
        service.status == .enabled
    }

    private init() {
        service = SMAppService.daemon(plistName: Self.plistName)
        switch service.status {
        case .enabled: helperStatus = .installed
        case .requiresApproval: helperStatus = .requiresApproval
        default: helperStatus = .notInstalled
        }
    }

    func install() throws {
        try register()
        if service.status == .enabled {
            Task { await verifyRepairingOnce(attempts: 2) }
        }
    }

    private func register() throws {
        logger.info("Registering charging helper daemon")

        do {
            try service.register()
        } catch {
            // register() commonly throws "Operation not permitted" while macOS
            // processes the background item notification, even though the
            // registration advanced to requiresApproval or enabled.
            if service.status != .enabled && service.status != .requiresApproval {
                throw error
            }
        }

        refreshStatus()
    }

    func uninstall() throws {
        logger.info("Unregistering charging helper daemon")
        disconnect()
        // BTM can drop the record (e.g. across OS upgrades) while the stored
        // preference still says installed; unregister() then throws "record not found".
        if service.status != .notRegistered && service.status != .notFound {
            try service.unregister()
        }
        respondsToPing = nil
        repairError = nil
        helperStatus = .notInstalled
    }

    func refreshStatus() {
        switch service.status {
        case .enabled:
            helperStatus = respondsToPing == false ? .notResponding : .installed
        case .requiresApproval:
            respondsToPing = nil
            helperStatus = .requiresApproval
        default:
            respondsToPing = nil
            helperStatus = .notInstalled
        }
    }

    func verifyHelper(attempts: Int = 1) async {
        refreshStatus()
        guard service.status == .enabled else { return }
        var responds = false
        for attempt in 1...max(attempts, 1) {
            responds = await ping()
            if responds { break }
            if attempt < attempts {
                try? await Task.sleep(for: .seconds(2))
            }
        }
        if !responds {
            logger.warning("Charging helper is enabled but not responding")
        }
        respondsToPing = responds
        if responds {
            repairError = nil
        }
        refreshStatus()
    }

    /// Re-points a stale registration at this copy of the app. macOS usually asks the user to
    /// approve the helper again afterwards.
    func repair() throws {
        logger.info("Re-registering charging helper daemon")
        disconnect()
        repairError = nil
        if service.status != .notRegistered && service.status != .notFound {
            do {
                try service.unregister()
            } catch {
                // A stale record can refuse to unregister; registering again may still replace it.
                logger.error("Failed to unregister stale charging helper: \(error)")
            }
        }
        respondsToPing = nil
        do {
            try register()
        } catch {
            repairError = error.localizedDescription
            throw error
        }
        if service.status == .enabled {
            Task { await verifyHelper() }
        }
    }

    /// Run once at launch: an app that moved or was re-signed leaves the helper enabled but dead.
    func verifyAtLaunch() async {
        guard service.status == .enabled else { return }
        // Launchd can be slow right after login, so retry before treating the helper as broken.
        await verifyRepairingOnce(attempts: 3)
    }

    /// When macOS reports the helper as not registered, register() leaves a stale launchd job from
    /// another copy of the app in place. Once registered, unregistering removes it, so a fresh
    /// registration replaces it. Repairs at most once; the user can retry from Settings.
    private func verifyRepairingOnce(attempts: Int) async {
        await verifyHelper(attempts: attempts)
        guard helperStatus == .notResponding else { return }
        do {
            try repair()
        } catch {
            logger.error("Failed to repair charging helper automatically: \(error)")
        }
    }

    private func ping() async -> Bool {
        let responded = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let finished = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable (Bool) -> Void = { result in
                let isFirst = finished.withLock { done in
                    defer { done = true }
                    return !done
                }
                if isFirst {
                    continuation.resume(returning: result)
                }
            }
            guard let helper = getHelper(errorHandler: { _ in finish(false) }) else {
                finish(false)
                return
            }
            helper.ping { finish(true) }
            // A daemon launchd refuses to start may never invalidate the connection.
            Task {
                try? await Task.sleep(for: .seconds(5))
                finish(false)
            }
        }
        if !responded {
            disconnect()
        }
        return responded
    }

    func getHelper(errorHandler: @escaping @Sendable (Error) -> Void) -> ChargingHelperProtocol? {
        if connection == nil {
            connect()
        }
        guard let connection else { return nil }
        return connection.remoteObjectProxyWithErrorHandler(errorHandler)
            as? ChargingHelperProtocol
    }

    private func connect() {
        logger.info("Setting up XPC connection to charging helper daemon")
        let newConnection = NSXPCConnection(
            machServiceName: Self.machServiceName
        )
        newConnection.remoteObjectInterface = NSXPCInterface(
            with: ChargingHelperProtocol.self
        )

        newConnection.invalidationHandler = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.logger.warning("Charging helper XPC connection invalidated")
                self.connection = nil
            }
        }

        newConnection.interruptionHandler = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.logger.warning("Charging helper XPC connection interrupted")
                self.connection = nil
            }
        }

        newConnection.resume()
        connection = newConnection
    }

    func disconnect() {
        connection?.invalidate()
        connection = nil
    }
}
