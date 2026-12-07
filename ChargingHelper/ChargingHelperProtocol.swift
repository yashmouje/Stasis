import Foundation

@objc protocol ChargingHelperProtocol {
    func manageBatteryCharging(enabled: Bool, reply: @escaping @Sendable (Bool, String?) -> Void)
    func manageExternalPower(enabled: Bool, reply: @escaping @Sendable (Bool, String?) -> Void)
    func manageMagsafeLED(target: UInt8, reply: @escaping @Sendable (Bool, String?) -> Void)
    /// Lets the app confirm that the registered daemon actually launches and accepts it.
    func ping(reply: @escaping @Sendable () -> Void)
}
