import Foundation
import Security
import os
import os.log
import smc_power

let logger = Logger(
    subsystem: "com.srimanachanta.stasis.charging-helper",
    category: "ServiceDelegate"
)

private let allowedClientIdentifier = "com.srimanachanta.stasis"

/// Reads the team ID this daemon was signed with, so the client requirement follows whoever built
/// and signed the app instead of a hardcoded team.
private func ownTeamIdentifier() -> String? {
    var selfCode: SecCode?
    guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let selfCode else { return nil }

    var staticCode: SecStaticCode?
    guard SecCodeCopyStaticCode(selfCode, [], &staticCode) == errSecSuccess, let staticCode else {
        return nil
    }

    var signingInformation: CFDictionary?
    guard
        SecCodeCopySigningInformation(
            staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &signingInformation
        ) == errSecSuccess,
        let information = signingInformation as? [String: Any],
        let teamIdentifier = information[kSecCodeInfoTeamIdentifier as String] as? String,
        !teamIdentifier.isEmpty
    else { return nil }

    return teamIdentifier
}

// This daemon runs as root, so without a requirement any local process could toggle charging.
// Fail closed: an unsigned or ad-hoc build has no team to pin, and accepts nobody.
guard let teamIdentifier = ownTeamIdentifier() else {
    logger.fault("Could not determine the daemon's signing team; refusing to serve clients")
    exit(1)
}
let clientRequirement =
    "identifier \"\(allowedClientIdentifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(teamIdentifier)\""

let battery: SMCBattery
let adapter: SMCAdapter
do {
    battery = try SMCBattery.probe()
    adapter = try SMCAdapter.probe()
} catch {
    logger.fault("Failed to probe SMC capabilities: \(error.localizedDescription)")
    exit(1)
}

final class ServiceDelegate: NSObject, NSXPCListenerDelegate {
    let helper: ChargingHelper
    private let activeConnectionCount = OSAllocatedUnfairLock(initialState: 0)

    init(helper: ChargingHelper) {
        self.helper = helper
    }

    func listener(
        _ listener: NSXPCListener,
        shouldAcceptNewConnection newConnection: NSXPCConnection
    ) -> Bool {
        // The requirement is checked against the client's audit token for every message, so a
        // process that doesn't match never reaches the exported object.
        newConnection.setCodeSigningRequirement(clientRequirement)
        newConnection.exportedInterface = NSXPCInterface(
            with: (any ChargingHelperProtocol).self
        )
        newConnection.exportedObject = helper

        activeConnectionCount.withLock { $0 += 1 }
        logger.info("XPC connection accepted")

        newConnection.invalidationHandler = { [weak self] in
            guard let self else { return }
            let remaining = self.activeConnectionCount.withLock { count in
                count -= 1
                return count
            }
            // Only the last client leaving may reset: a second connection closing must not undo
            // the charge state the app's still-open connection relies on.
            guard remaining == 0 else {
                logger.info("XPC connection invalidated, \(remaining) still active")
                return
            }
            logger.info("Last XPC connection invalidated, resetting SMC keys to defaults")
            self.helper.resetToDefaults()
            exit(0)
        }

        newConnection.resume()
        return true
    }
}

let helper = ChargingHelper(battery: battery, adapter: adapter)
let delegate = ServiceDelegate(helper: helper)
let listener = NSXPCListener(
    machServiceName: "com.srimanachanta.stasis.charging-helper"
)
listener.delegate = delegate
listener.resume()

dispatchMain()
