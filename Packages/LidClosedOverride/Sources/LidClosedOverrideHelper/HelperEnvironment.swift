import Foundation
import IOKit.ps
import IOKit.pwr_mgt
import LidClosedOverride
import OSLog

private let logger = Logger(subsystem: "com.brzzdev.Beans", category: "Helper")

/// The helper's I/O, at the lowest seam each one has.
struct HelperEnvironment {
	var isLidClosed: @Sendable () -> Bool
	/// `nil` when the root power domain can't be read.
	var isSleepDisabled: @Sendable () -> Bool?
	var now: @Sendable () -> ContinuousClock.Instant
	var ownsSetting: @Sendable () -> Bool
	var powerSource: @Sendable () -> PowerSource
	/// Whether `pmset` exited cleanly.
	var runPMSet: @Sendable (_ sleepDisabled: Bool) -> Bool
	var setOwnsSetting: @Sendable (Bool) -> Void
	/// Whether the kernel accepted the request.
	var sleepSystem: @Sendable () -> Bool
	var thermalState: @Sendable () -> ProcessInfo.ThermalState
	var wait: @Sendable (Duration) -> Void

	func readings() -> Readings {
		Readings(isLidClosed: isLidClosed(), powerSource: powerSource(), thermalState: thermalState())
	}
}

extension HelperEnvironment {
	static let live = Self(
		isLidClosed: { rootDomainProperty("AppleClamshellState") ?? false },
		isSleepDisabled: { rootDomainProperty("SleepDisabled") },
		now: { ContinuousClock.now },
		ownsSetting: {
			FileManager.default.fileExists(atPath: ownershipMarker.path(percentEncoded: false))
		},
		powerSource: {
			guard
				let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
				let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue()
			else {
				return .unknown
			}
			switch type as String {
			case kIOPMACPowerKey: return .ac
			case kIOPMBatteryPowerKey: return .battery
			default: return .unknown
			}
		},
		runPMSet: { sleepDisabled in
			let process = Process()
			process.executableURL = URL(filePath: "/usr/bin/pmset")
			process.arguments = ["-a", "disablesleep", sleepDisabled ? "1" : "0"]
			do {
				try process.run()
				process.waitUntilExit()
			} catch {
				logger.error("Failed to run pmset: \(error)")
				return false
			}
			return process.terminationStatus == 0
		},
		setOwnsSetting: { owns in
			let fileManager = FileManager.default
			do {
				if owns {
					try fileManager.createDirectory(
						at: ownershipMarker.deletingLastPathComponent(),
						withIntermediateDirectories: true,
					)
					try Data().write(to: ownershipMarker)
				} else if fileManager.fileExists(atPath: ownershipMarker.path(percentEncoded: false)) {
					try fileManager.removeItem(at: ownershipMarker)
				}
			} catch {
				logger.error("Failed to record ownership of SleepDisabled: \(error)")
			}
		},
		sleepSystem: {
			let connection = IOPMFindPowerManagement(kIOMainPortDefault)
			defer { IOServiceClose(connection) }
			return IOPMSleepSystem(connection) == kIOReturnSuccess
		},
		thermalState: { ProcessInfo.processInfo.thermalState },
		wait: { duration in Thread.sleep(forTimeInterval: duration.timeInterval) },
	)

	private static let ownershipMarker = URL(
		filePath: "/Library/Application Support/com.brzzdev.Beans.Helper/owns-sleep-disabled",
	)

	private static func rootDomainProperty(_ key: String) -> Bool? {
		let rootDomain = IOServiceGetMatchingService(
			kIOMainPortDefault,
			IOServiceMatching("IOPMrootDomain"),
		)
		defer { IOObjectRelease(rootDomain) }
		return IORegistryEntryCreateCFProperty(rootDomain, key as CFString, kCFAllocatorDefault, 0)?
			.takeRetainedValue() as? Bool
	}
}

extension Duration {
	fileprivate var timeInterval: TimeInterval {
		let (seconds, attoseconds) = components
		return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
	}
}
