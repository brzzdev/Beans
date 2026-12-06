import Foundation
import IOKit.ps
import IOKit.pwr_mgt
import LidClosedOverride
import OSLog

/// The helper's I/O, at the lowest seam each one has.
struct HelperEnvironment {
	var isLidClosed: @Sendable () -> Bool
	/// `nil` when the root power domain can't be read.
	var isSleepDisabled: @Sendable () -> Bool?
	/// Whether macOS sleeps for the lid being shut: false when docked to an external display.
	var lidClosureCausesSleep: @Sendable () -> Bool
	var now: @Sendable () -> ContinuousClock.Instant
	var ownsSetting: @Sendable () -> Bool
	var powerSource: @Sendable () -> PowerSource
	/// Whether `pmset` exited cleanly.
	var runPMSet: @Sendable (_ sleepDisabled: Bool) -> Bool
	/// Whether the record was written.
	var setOwnsSetting: @Sendable (Bool) -> Bool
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
		isLidClosed: { rootDomainProperty(kAppleClamshellStateKey) ?? false },
		isSleepDisabled: { rootDomainProperty(sleepDisabledKey) },
		lidClosureCausesSleep: {
			rootDomainProperty(kAppleClamshellStateKey) == true
				&& rootDomainProperty(kAppleClamshellCausesSleepKey) == true
		},
		now: { ContinuousClock.now },
		ownsSetting: {
			FileManager.default.fileExists(atPath: ownershipMarker.path(percentEncoded: false))
		},
		powerSource: { internalBatteryPowerSource() },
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
				return true
			} catch {
				logger.error("Failed to record ownership of SleepDisabled: \(error)")
				return false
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

	/// The kernel's own key; IOKit publishes no constant for it.
	private static let sleepDisabledKey = "SleepDisabled"

	/// `IOPSGetProvidingPowerSourceType` answers "AC Power" when its own lookup fails, so read the
	/// internal battery's state, which is simply missing on failure.
	private static func internalBatteryPowerSource() -> PowerSource {
		guard
			let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
			let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
		else {
			return .unknown
		}
		let battery = sources.lazy
			.compactMap {
				IOPSGetPowerSourceDescription(snapshot, $0)?.takeUnretainedValue() as? [String: Any]
			}
			.first { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType }
		switch battery?[kIOPSPowerSourceStateKey] as? String {
		case kIOPSACPowerValue: return .ac
		case kIOPSBatteryPowerValue: return .battery
		default: return .unknown
		}
	}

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
