public enum HelperRequest: Codable, Sendable {
	case arm
	/// Also clears a setting left behind by an earlier crash, so the app sends it at launch.
	case disarm
	case renewLease
}

public enum OverrideState: Codable, Equatable, Sendable {
	/// `nil` when the override was never on, or the user turned it off.
	case off(EndReason?)
	case on
}

public enum EndReason: String, Codable, Sendable {
	case appDisconnected
	case appUnresponsive
	case lidOpened
	case onBattery
	case sleepSettingFailed
	case tooHot
}
