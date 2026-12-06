public import Foundation

public enum PowerSource: Sendable {
	case ac
	case battery
	case unknown
}

public struct Readings: Equatable, Sendable {
	public var isLidClosed: Bool
	public var powerSource: PowerSource
	public var thermalState: ProcessInfo.ThermalState

	public init(isLidClosed: Bool, powerSource: PowerSource, thermalState: ProcessInfo.ThermalState) {
		self.isLidClosed = isLidClosed
		self.powerSource = powerSource
		self.thermalState = thermalState
	}
}

/// Decides when a **lid-closed override** must end. Pure: readings and time come in as values.
public struct OverridePolicy: Sendable {
	public static let leaseDuration = Duration.seconds(60)

	private var hasLidClosed = false
	private var leaseExpiry: ContinuousClock.Instant

	public init(now: ContinuousClock.Instant) {
		leaseExpiry = now + Self.leaseDuration
	}

	/// Why the override can't start under these readings, if it can't.
	public static func refusal(for readings: Readings) -> EndReason? {
		if readings.powerSource != .ac {
			return .onBattery
		}
		if readings.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue {
			return .tooHot
		}
		return nil
	}

	public mutating func renewLease(now: ContinuousClock.Instant) {
		leaseExpiry = now + Self.leaseDuration
	}

	public mutating func endReason(
		for readings: Readings,
		now: ContinuousClock.Instant,
	) -> EndReason? {
		if let refusal = Self.refusal(for: readings) {
			return refusal
		}
		if now >= leaseExpiry {
			return .appUnresponsive
		}
		if readings.isLidClosed {
			hasLidClosed = true
			return nil
		}
		return hasLidClosed ? .lidOpened : nil
	}
}
