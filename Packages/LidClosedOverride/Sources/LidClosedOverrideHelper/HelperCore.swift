import Foundation
import LidClosedOverride
import OSLog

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
	private static let shutdownAttempts = 3
	private static let sleepAttempts = 3
	private static let sleepRetryInterval = Duration.seconds(1)

	private var armed: Armed?
	private let environment: HelperEnvironment
	private var isSleepPending = false
	private var lastEndReason: EndReason?
	private var ownsSetting: Bool

	var state: OverrideState {
		if armed != nil {
			return .on
		}
		return ownsSetting ? .off(.sleepSettingFailed) : .off(lastEndReason)
	}

	init(environment: HelperEnvironment) {
		self.environment = environment
		ownsSetting = environment.ownsSetting()
	}

	mutating func start() {
		releaseSetting(sleepIfLidClosed: true)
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
		guard armed != nil else {
			if ownsSetting {
				releaseSetting(sleepIfLidClosed: true)
			} else {
				sleepIfPending()
			}
			return
		}
		let readings = environment.readings()
		let now = environment.now()
		if let reason = armed?.policy.endReason(for: readings, now: now) {
			end(reason: reason)
		}
	}

	/// Doesn't sleep: launchd also sends SIGTERM when the Mac shuts down or restarts.
	mutating func shutdown() {
		armed = nil
		for _ in 0 ..< Self.shutdownAttempts where ownsSetting {
			releaseSetting(sleepIfLidClosed: false)
		}
	}

	private mutating func arm(from session: UUID) {
		if let refusal = OverridePolicy.refusal(for: environment.readings()) {
			end(reason: refusal)
			return
		}
		if environment.isSleepDisabled() != true {
			guard environment.setOwnsSetting(true) else {
				end(reason: .sleepSettingFailed)
				return
			}
			ownsSetting = true
			guard apply(sleepDisabled: true) else {
				end(reason: .sleepSettingFailed)
				return
			}
		}
		armed = Armed(policy: OverridePolicy(now: environment.now()), session: session)
		isSleepPending = false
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
		_ = environment.setOwnsSetting(false)
		isSleepPending = sleepIfLidClosed
		sleepIfPending()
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
	/// A refused request stays pending for the next tick.
	private mutating func sleepIfPending() {
		guard isSleepPending else { return }
		guard environment.isLidClosed(), environment.clamshellCausesSleep() else {
			isSleepPending = false
			return
		}
		for _ in 0 ..< Self.sleepAttempts {
			if environment.sleepSystem() {
				logger.info("Lid closed, sleeping")
				isSleepPending = false
				return
			}
			environment.wait(Self.sleepRetryInterval)
		}
		logger.error("Failed to sleep with the lid closed")
	}
}
