import Foundation
import LidClosedOverride
import OSLog

private let logger = Logger(subsystem: "com.brzzdev.Beans", category: "Helper")

/// The helper daemon's state and decisions. Every call runs on the daemon's one queue.
///
/// `SleepDisabled` survives this process, so whether the helper set it is kept on disk:
/// the helper clears only a setting it made, and clears it again on its next start.
struct HelperCore {
	private struct Armed {
		var policy: OverridePolicy
		var session: UUID
	}

	private static let applyAttempts = 50
	private static let applyPollInterval = Duration.milliseconds(100)
	private static let sleepAttempts = 3
	private static let sleepRetryInterval = Duration.seconds(1)

	private let environment: HelperEnvironment
	private var armed: Armed?
	private var lastEndReason: EndReason?
	private var ownsSetting: Bool

	var state: OverrideState {
		armed == nil ? .off(lastEndReason) : .on
	}

	init(environment: HelperEnvironment) {
		self.environment = environment
		ownsSetting = environment.ownsSetting()
	}

	mutating func start() {
		releaseSetting(sleepIfLidClosed: false)
	}

	mutating func handle(_ request: HelperRequest, from session: UUID) -> OverrideState {
		switch request {
		case .arm:
			arm(from: session)

		case .disarm:
			end(reason: nil)

		case .renewLease:
			let now = environment.now()
			if armed?.session == session {
				armed?.policy.renewLease(now: now)
			}
		}
		return state
	}

	mutating func sessionEnded(_ session: UUID) {
		guard armed?.session == session else { return }
		end(reason: .appDisconnected)
	}

	mutating func tick() {
		guard var current = armed else {
			releaseSetting(sleepIfLidClosed: true)
			return
		}
		let reason = current.policy.endReason(for: environment.readings(), now: environment.now())
		armed = current
		if let reason {
			end(reason: reason)
		}
	}

	mutating func shutdown() {
		armed = nil
		releaseSetting(sleepIfLidClosed: false)
	}

	private mutating func arm(from session: UUID) {
		if let refusal = OverridePolicy.refusal(for: environment.readings()) {
			end(reason: refusal)
			return
		}
		if environment.isSleepDisabled() != true {
			ownsSetting = true
			environment.setOwnsSetting(true)
			guard apply(sleepDisabled: true) else {
				end(reason: .sleepSettingFailed)
				return
			}
		}
		armed = Armed(policy: OverridePolicy(now: environment.now()), session: session)
		lastEndReason = nil
		logger.info("Lid-closed override on")
	}

	private mutating func end(reason: EndReason?) {
		if armed != nil {
			logger.info("Lid-closed override off: \(reason?.rawValue ?? "disarmed")")
		}
		armed = nil
		lastEndReason = reason
		releaseSetting(sleepIfLidClosed: true)
	}

	/// Leaves `ownsSetting` set on failure, so the next tick tries again.
	private mutating func releaseSetting(sleepIfLidClosed: Bool) {
		guard ownsSetting else { return }
		guard apply(sleepDisabled: false) else {
			logger.error("Failed to clear SleepDisabled")
			return
		}
		ownsSetting = false
		environment.setOwnsSetting(false)
		guard sleepIfLidClosed, environment.readings().isLidClosed else { return }
		sleepNow()
	}

	/// `pmset` hands the change to powerd, which applies it later, so wait for the kernel to agree.
	private func apply(sleepDisabled: Bool) -> Bool {
		guard environment.runPMSet(sleepDisabled) else { return false }
		for _ in 0 ..< Self.applyAttempts {
			if environment.isSleepDisabled() == sleepDisabled {
				return true
			}
			environment.wait(Self.applyPollInterval)
		}
		return false
	}

	/// The kernel doesn't re-check the lid when `SleepDisabled` clears, so a shut Mac stays awake.
	private func sleepNow() {
		for _ in 0 ..< Self.sleepAttempts {
			if environment.sleepSystem() {
				logger.info("Lid closed, sleeping")
				return
			}
			environment.wait(Self.sleepRetryInterval)
		}
		logger.error("Failed to sleep with the lid closed")
	}
}
