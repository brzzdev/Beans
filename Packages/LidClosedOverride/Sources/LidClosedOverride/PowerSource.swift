import IOKit.ps

public enum PowerSource: Equatable, Sendable {
	case ac
	case battery
	case unknown

	/// `IOPSGetProvidingPowerSourceType` answers "AC Power" when its own lookup fails, so read the
	/// internal battery's state, which is simply missing on failure.
	public static var current: Self {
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
}
