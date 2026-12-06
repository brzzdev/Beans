import Foundation
import LidClosedOverride
@testable import LidClosedOverrideHelper
import Synchronization
import Testing

struct HelperCoreTests {
	private let session = UUID()

	@Test
	func `a setting left by a crash is cleared at start, sleeping a shut Mac`() {
		let system = FakeSystem(isLidClosed: true, ownsSetting: true, sleepDisabled: true)
		var core = HelperCore(environment: system.environment)

		core.start()

		#expect(system.events == [.pmset(sleepDisabled: false), .sleep])
		#expect(!system.ownsSetting)
	}

	@Test
	func `a docked Mac with its lid shut is not put to sleep`() {
		let system = FakeSystem(
			isDocked: true,
			isLidClosed: true,
			ownsSetting: true,
			sleepDisabled: true,
		)
		var core = HelperCore(environment: system.environment)

		core.start()

		#expect(system.events == [.pmset(sleepDisabled: false)])
	}

	@Test
	func `a failed clear is reported and retried on the next tick`() {
		let system = FakeSystem(
			isLidClosed: true,
			ownsSetting: true,
			pmsetFailures: 1,
			sleepDisabled: true,
		)
		var core = HelperCore(environment: system.environment)

		core.start()
		#expect(core.state == .off(.sleepSettingFailed))

		core.tick()
		#expect(core.state == .off(nil))
		#expect(
			system.events == [
				.pmset(sleepDisabled: false),
				.pmset(sleepDisabled: false),
				.sleep,
			],
		)
	}

	@Test
	func `a refused sleep is retried on later ticks`() {
		let system = FakeSystem(
			isLidClosed: true,
			ownsSetting: true,
			refusesSleep: true,
			sleepDisabled: true,
		)
		var core = HelperCore(environment: system.environment)

		core.start()
		core.tick()
		#expect(system.events == [.pmset(sleepDisabled: false)])

		system.allowSleep()
		core.tick()
		#expect(system.events == [.pmset(sleepDisabled: false), .sleep])
	}

	@Test
	func `a refused sleep is dropped once the lid opens`() {
		let system = FakeSystem(
			isLidClosed: true,
			ownsSetting: true,
			refusesSleep: true,
			sleepDisabled: true,
		)
		var core = HelperCore(environment: system.environment)
		core.start()

		system.openLid()
		system.allowSleep()
		core.tick()

		#expect(system.events == [.pmset(sleepDisabled: false)])
	}

	@Test
	func `arming on battery is refused without touching the setting`() {
		let system = FakeSystem()
		system.unplug()
		var core = HelperCore(environment: system.environment)

		#expect(core.handle(.arm, from: session) == .off(.onBattery))

		#expect(system.events.isEmpty)
	}

	@Test
	func `the setting is not made when its ownership cannot be recorded`() {
		let system = FakeSystem(recordingFails: true)
		var core = HelperCore(environment: system.environment)

		#expect(core.handle(.arm, from: session) == .off(.sleepSettingFailed))

		#expect(system.events.isEmpty)
	}

	@Test
	func `a setting another tool made is left alone`() {
		let system = FakeSystem(sleepDisabled: true)
		var core = HelperCore(environment: system.environment)

		#expect(core.handle(.arm, from: session) == .on)
		#expect(core.handle(.disarm, from: session) == .off(nil))

		#expect(system.events.isEmpty)
		#expect(system.sleepDisabled)
	}

	@Test
	func `ending with the lid shut sleeps once the clear has applied`() {
		let system = FakeSystem(kernelLag: 2)
		var core = HelperCore(environment: system.environment)
		#expect(core.handle(.arm, from: session) == .on)
		system.closeLid()

		core.tick()
		system.unplug()
		core.tick()

		#expect(core.state == .off(.onBattery))
		#expect(
			system.events == [
				.pmset(sleepDisabled: true),
				.pmset(sleepDisabled: false),
				.sleep,
			],
		)
		#expect(!system.ownsSetting)
	}

	@Test
	func `only the arming session disconnecting ends the override`() {
		let system = FakeSystem()
		var core = HelperCore(environment: system.environment)
		#expect(core.handle(.arm, from: session) == .on)

		core.sessionEnded(UUID())
		#expect(core.state == .on)

		core.sessionEnded(session)
		#expect(core.state == .off(.appDisconnected))
		#expect(!system.sleepDisabled)
	}
}

private final class FakeSystem: Sendable {
	enum Event: Equatable {
		case pmset(sleepDisabled: Bool)
		case sleep
	}

	private struct State {
		var events: [Event] = []
		var isDocked: Bool
		var isLidClosed: Bool
		var kernelLag: Int
		var ownsSetting: Bool
		var pendingReads = 0
		var pmsetFailures: Int
		var powerSource = PowerSource.ac
		var recordingFails: Bool
		var refusesSleep: Bool
		var requestedSleepDisabled: Bool
		var sleepDisabled: Bool
	}

	private let state: Mutex<State>

	var events: [Event] {
		state.withLock(\.events)
	}

	var ownsSetting: Bool {
		state.withLock(\.ownsSetting)
	}

	var sleepDisabled: Bool {
		state.withLock(\.sleepDisabled)
	}

	var environment: HelperEnvironment {
		HelperEnvironment(
			clamshellCausesSleep: { self.state.withLock { !$0.isDocked } },
			isLidClosed: { self.state.withLock(\.isLidClosed) },
			isSleepDisabled: {
				self.state.withLock { state in
					if state.pendingReads > 0 {
						state.pendingReads -= 1
					} else {
						state.sleepDisabled = state.requestedSleepDisabled
					}
					return state.sleepDisabled
				}
			},
			now: { ContinuousClock.now },
			ownsSetting: { self.ownsSetting },
			powerSource: { self.state.withLock(\.powerSource) },
			runPMSet: { sleepDisabled in
				self.state.withLock { state in
					state.events.append(.pmset(sleepDisabled: sleepDisabled))
					guard state.pmsetFailures == 0 else {
						state.pmsetFailures -= 1
						return false
					}
					state.requestedSleepDisabled = sleepDisabled
					state.pendingReads = state.kernelLag
					return true
				}
			},
			setOwnsSetting: { owns in
				self.state.withLock { state in
					guard !state.recordingFails else { return false }
					state.ownsSetting = owns
					return true
				}
			},
			sleepSystem: {
				self.state.withLock { state in
					guard !state.sleepDisabled, !state.refusesSleep else { return false }
					state.events.append(.sleep)
					return true
				}
			},
			thermalState: { .nominal },
			wait: { _ in },
		)
	}

	/// `kernelLag` is how many reads report the old value after `pmset` runs. `sleepSystem`
	/// refuses while the kernel still reports sleep disabled, as the real kernel does.
	init(
		isDocked: Bool = false,
		isLidClosed: Bool = false,
		kernelLag: Int = 0,
		ownsSetting: Bool = false,
		pmsetFailures: Int = 0,
		recordingFails: Bool = false,
		refusesSleep: Bool = false,
		sleepDisabled: Bool = false,
	) {
		state = Mutex(
			State(
				isDocked: isDocked,
				isLidClosed: isLidClosed,
				kernelLag: kernelLag,
				ownsSetting: ownsSetting,
				pmsetFailures: pmsetFailures,
				recordingFails: recordingFails,
				refusesSleep: refusesSleep,
				requestedSleepDisabled: sleepDisabled,
				sleepDisabled: sleepDisabled,
			),
		)
	}

	func allowSleep() {
		state.withLock { $0.refusesSleep = false }
	}

	func closeLid() {
		state.withLock { $0.isLidClosed = true }
	}

	func openLid() {
		state.withLock { $0.isLidClosed = false }
	}

	func unplug() {
		state.withLock { $0.powerSource = .battery }
	}
}
