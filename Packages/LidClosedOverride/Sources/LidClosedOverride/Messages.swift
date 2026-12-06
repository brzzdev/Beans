public enum HelperRequest: Codable, Sendable {
	case arm
	case disarm
	case renewLease
}

public enum OverrideState: Codable, Equatable, Sendable {
	/// `nil` when the override was never on, or the user turned it off. `sleepSettingFailed` also
	/// while the helper still holds a setting it failed to clear.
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
