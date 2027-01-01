@testable import App
import ComposableArchitecture
import DependenciesTestSupport
import DepLidClosedOverride
import DepNSApp
import DepNSEvent
import DepPowerAssertion
import DepPowerSource
import DepSMAppService
import LidClosedOverride
import Synchronization
import Testing

@MainActor
@Suite(.dependencies)
struct AppReducerTests {
	final class Counter: Sendable {
		private let value = Mutex(0)

		func increment() {
			value.withLock { $0 += 1 }
		}

		func get() -> Int {
			value.withLock { $0 }
		}
	}

	struct MiddleClick: CustomTestStringConvertible {
		/// The helper's reply, or `nil` when the click sends no request.
		let expectedOverrideState: OverrideState?
		var isRequestPending = false
		let lidClosedOverride: OverrideState
		let powerSource: PowerSource
		let testDescription: String
	}

	private let activateCount = Counter()
	private let deactivateCount = Counter()

	@Test
	func `activate indefinitely`() async {
		let store = makeStore()

		await store.send(.view(.activateIndefinitely)) {
			$0.activation = .indefinite
		}

		#expect(activateCount.get() == 1)
	}

	@Test
	func `activate for duration`() async {
		let clock = TestClock()
		let store = makeStore {
			$0.continuousClock = clock
		}

		let duration = Duration.seconds(1_800)
		await store.send(.view(.activateForDuration(duration))) {
			$0.activation = .timed(duration)
		}

		#expect(activateCount.get() == 1)

		await clock.advance(by: duration)
		await store.receive(\.timerFinished) {
			$0.activation = .inactive
		}

		#expect(deactivateCount.get() == 1)
	}

	@Test
	func deactivate() async {
		let store = makeStore()

		await store.send(.view(.activateIndefinitely)) {
			$0.activation = .indefinite
		}

		await store.send(.view(.deactivate)) {
			$0.activation = .inactive
		}

		#expect(activateCount.get() == 1)
		#expect(deactivateCount.get() == 1)
	}

	@Test
	func `deactivate cancels timer`() async {
		let clock = TestClock()
		let store = makeStore {
			$0.continuousClock = clock
		}

		let duration = Duration.seconds(3_600)
		await store.send(.view(.activateForDuration(duration))) {
			$0.activation = .timed(duration)
		}

		await store.send(.view(.deactivate)) {
			$0.activation = .inactive
		}

		#expect(deactivateCount.get() == 1)
	}

	@Test
	func `activate indefinitely cancels existing timer`() async {
		let clock = TestClock()
		let store = makeStore {
			$0.continuousClock = clock
		}

		let duration = Duration.seconds(3_600)
		await store.send(.view(.activateForDuration(duration))) {
			$0.activation = .timed(duration)
		}

		await store.send(.view(.activateIndefinitely)) {
			$0.activation = .indefinite
		}

		#expect(activateCount.get() == 2)
	}

	@Test
	func `activate for duration replaces existing`() async {
		let clock = TestClock()
		let store = makeStore {
			$0.continuousClock = clock
		}

		await store.send(.view(.activateForDuration(.seconds(1_800)))) {
			$0.activation = .timed(.seconds(1_800))
		}

		await store.send(.view(.activateForDuration(.seconds(7_200)))) {
			$0.activation = .timed(.seconds(7_200))
		}

		#expect(activateCount.get() == 2)

		await clock.advance(by: .seconds(7_200))
		await store.receive(\.timerFinished) {
			$0.activation = .inactive
		}

		#expect(deactivateCount.get() == 1)
	}

	@Test
	func `timer finished`() async {
		let store = makeStore(state: AppReducer.State(activation: .timed(.seconds(1_800))))

		await store.send(.timerFinished) {
			$0.activation = .inactive
		}

		#expect(deactivateCount.get() == 1)
	}

	@Test
	func quit() async {
		let terminateCount = Counter()
		let store = makeStore {
			$0.nsApp.terminate = { terminateCount.increment() }
		}

		await store.send(.view(.quit))
		#expect(terminateCount.get() == 1)
		#expect(deactivateCount.get() == 1)
	}

	@Test
	func `setup activates on launch`() async {
		let store = makeStore {
			$0.smAppService = SMAppServiceDependency(
				isEnabled: { false },
				register: {},
				unregister: {},
			)
		}

		store.state.$activateOnLaunch.withLock { $0 = true }

		await store.send(.view(.setup)) {
			$0.activation = .indefinite
		}

		#expect(activateCount.get() == 1)
	}

	@Test
	func `setup does not activate when disabled`() async {
		let store = makeStore {
			$0.smAppService = SMAppServiceDependency(
				isEnabled: { false },
				register: {},
				unregister: {},
			)
		}

		await store.send(.view(.setup))

		#expect(activateCount.get() == 0)
	}

	@Test
	func `setup reads launch at login status`() async {
		let store = makeStore {
			$0.smAppService = SMAppServiceDependency(
				isEnabled: { true },
				register: {},
				unregister: {},
			)
		}

		await store.send(.view(.setup)) {
			$0.launchAtLogin = true
		}
	}

	@Test
	func `set activate on launch`() async {
		let store = makeStore()

		await store.send(.view(.setActivateOnLaunch(true))) {
			$0.$activateOnLaunch.withLock { $0 = true }
		}

		await store.send(.view(.setActivateOnLaunch(false))) {
			$0.$activateOnLaunch.withLock { $0 = false }
		}
	}

	@Test
	func `set launch at login registers`() async {
		let registerCount = Counter()
		let store = makeStore {
			$0.smAppService = SMAppServiceDependency(
				isEnabled: { false },
				register: { registerCount.increment() },
				unregister: {},
			)
		}

		await store.send(.view(.setLaunchAtLogin(true))) {
			$0.launchAtLogin = true
		}

		#expect(registerCount.get() == 1)
	}

	@Test
	func `set launch at login unregisters`() async {
		let unregisterCount = Counter()
		let store = makeStore(state: AppReducer.State(launchAtLogin: true)) {
			$0.smAppService = SMAppServiceDependency(
				isEnabled: { true },
				register: {},
				unregister: { unregisterCount.increment() },
			)
		}

		await store.send(.view(.setLaunchAtLogin(false))) {
			$0.launchAtLogin = false
		}

		#expect(unregisterCount.get() == 1)
	}

	@Test
	func `set deactivate on low battery`() async {
		let store = makeStore()

		await store.send(.view(.setDeactivateOnLowBattery(true))) {
			$0.$deactivateOnLowBattery.withLock { $0 = true }
		}

		await store.send(.view(.setDeactivateOnLowBattery(false))) {
			$0.$deactivateOnLowBattery.withLock { $0 = false }
		}
	}

	@Test
	func `deactivates when battery drops to 10 percent`() async {
		let store = makeStore(state: AppReducer.State(activation: .indefinite))
		store.state.$deactivateOnLowBattery.withLock { $0 = true }

		await store.send(.batteryLevelUpdated(10)) {
			$0.activation = .inactive
		}

		#expect(deactivateCount.get() == 1)
	}

	@Test
	func `deactivates when battery drops below 10 percent`() async {
		let store = makeStore(state: AppReducer.State(activation: .indefinite))
		store.state.$deactivateOnLowBattery.withLock { $0 = true }

		await store.send(.batteryLevelUpdated(5)) {
			$0.activation = .inactive
		}

		#expect(deactivateCount.get() == 1)
	}

	@Test
	func `does not deactivate when battery above 10 percent`() async {
		let store = makeStore(state: AppReducer.State(activation: .indefinite))
		store.state.$deactivateOnLowBattery.withLock { $0 = true }

		await store.send(.batteryLevelUpdated(11))

		#expect(deactivateCount.get() == 0)
	}

	@Test
	func `does not deactivate when setting disabled`() async {
		let store = makeStore(state: AppReducer.State(activation: .indefinite))

		await store.send(.batteryLevelUpdated(5))

		#expect(deactivateCount.get() == 0)
	}

	@Test
	func `does not deactivate when already inactive`() async {
		let store = makeStore()
		store.state.$deactivateOnLowBattery.withLock { $0 = true }

		await store.send(.batteryLevelUpdated(5))

		#expect(deactivateCount.get() == 0)
	}

	@Test
	func `turning the override on activates and renews its lease until the helper ends both`() async {
		let clock = TestClock()
		let store = makeStore(state: AppReducer.State(helperStatus: .enabled)) {
			$0.continuousClock = clock
			$0.lidClosedOverride.arm = { .on }
			$0.lidClosedOverride.renewLease = { .off(.lidOpened) }
		}

		await store.send(.view(.setLidClosedOverride(true))) {
			$0.isLidClosedOverrideRequestPending = true
		}
		await store.receive(\.lidClosedOverrideUpdated, .on) {
			$0.isLidClosedOverrideRequestPending = false
			$0.activation = .indefinite
			$0.activationEndsWithLidClosedOverride = true
			$0.lidClosedOverride = .on
		}

		await clock.advance(by: OverridePolicy.leaseDuration / 2)
		await store.receive(\.lidClosedOverrideUpdated, .off(.lidOpened)) {
			$0.activation = .inactive
			$0.activationEndsWithLidClosedOverride = false
			$0.lidClosedOverride = .off(.lidOpened)
		}
		#expect(!store.state.isSleepStillDisabled)

		await clock.advance(by: OverridePolicy.leaseDuration)
		#expect(activateCount.get() == 1)
		#expect(deactivateCount.get() == 1)
	}

	@Test
	func `an activation started beforehand outlives the override`() async {
		let clock = TestClock()
		let state = AppReducer.State(activation: .indefinite, helperStatus: .enabled)
		let store = makeStore(state: state) {
			$0.continuousClock = clock
			$0.lidClosedOverride.arm = { .on }
			$0.lidClosedOverride.renewLease = { .off(.tooHot) }
		}

		await store.send(.view(.setLidClosedOverride(true))) {
			$0.isLidClosedOverrideRequestPending = true
		}
		await store.receive(\.lidClosedOverrideUpdated, .on) {
			$0.isLidClosedOverrideRequestPending = false
			$0.lidClosedOverride = .on
		}

		await clock.advance(by: OverridePolicy.leaseDuration / 2)
		await store.receive(\.lidClosedOverrideUpdated, .off(.tooHot)) {
			$0.lidClosedOverride = .off(.tooHot)
		}

		#expect(deactivateCount.get() == 0)
	}

	@Test
	func `a low battery doesn't end the override while it charges`() async {
		let clock = TestClock()
		let store = makeStore(state: AppReducer.State(helperStatus: .enabled)) {
			$0.continuousClock = clock
			$0.lidClosedOverride.arm = { .on }
			$0.lidClosedOverride.renewLease = { .off(.lidOpened) }
			$0.powerSource.batteryLevelUpdates = {
				AsyncStream {
					$0.yield(8)
					$0.finish()
				}
			}
		}
		store.state.$deactivateOnLowBattery.withLock { $0 = true }

		await store.send(.view(.setLidClosedOverride(true))) {
			$0.isLidClosedOverrideRequestPending = true
		}
		await store.receive(\.lidClosedOverrideUpdated, .on) {
			$0.isLidClosedOverrideRequestPending = false
			$0.activation = .indefinite
			$0.activationEndsWithLidClosedOverride = true
			$0.lidClosedOverride = .on
		}
		await store.receive(\.batteryLevelUpdated, 8)

		await clock.advance(by: OverridePolicy.leaseDuration / 2)
		await store.receive(\.lidClosedOverrideUpdated, .off(.lidOpened)) {
			$0.activation = .inactive
			$0.activationEndsWithLidClosedOverride = false
			$0.lidClosedOverride = .off(.lidOpened)
		}
	}

	@Test
	func `turning the override off ends the activation it started`() async {
		let clock = TestClock()
		let disarmCount = Counter()
		let store = makeStore(state: AppReducer.State(helperStatus: .enabled)) {
			$0.continuousClock = clock
			$0.lidClosedOverride.arm = { .on }
			$0.lidClosedOverride.disarm = {
				disarmCount.increment()
				return .off(nil)
			}
			$0.lidClosedOverride.renewLease = { .on }
		}

		await store.send(.view(.setLidClosedOverride(true))) {
			$0.isLidClosedOverrideRequestPending = true
		}
		await store.receive(\.lidClosedOverrideUpdated, .on) {
			$0.isLidClosedOverrideRequestPending = false
			$0.activation = .indefinite
			$0.activationEndsWithLidClosedOverride = true
			$0.lidClosedOverride = .on
		}

		await store.send(.view(.setLidClosedOverride(false))) {
			$0.activation = .inactive
			$0.activationEndsWithLidClosedOverride = false
			$0.isLidClosedOverrideRequestPending = true
		}
		await store.receive(\.lidClosedOverrideUpdated, .off(nil)) {
			$0.isLidClosedOverrideRequestPending = false
			$0.lidClosedOverride = .off(nil)
		}

		await clock.advance(by: OverridePolicy.leaseDuration)
		#expect(deactivateCount.get() == 1)
		#expect(disarmCount.get() == 1)
	}

	@Test
	func `ending the activation turns the override off and stops renewing its lease`() async {
		let clock = TestClock()
		let disarmCount = Counter()
		let store = makeStore(state: AppReducer.State(helperStatus: .enabled)) {
			$0.continuousClock = clock
			$0.lidClosedOverride.arm = { .on }
			$0.lidClosedOverride.disarm = {
				disarmCount.increment()
				return .off(nil)
			}
			$0.lidClosedOverride.renewLease = { .on }
		}

		await store.send(.view(.activateForDuration(.seconds(10)))) {
			$0.activation = .timed(.seconds(10))
		}
		await store.send(.view(.setLidClosedOverride(true))) {
			$0.isLidClosedOverrideRequestPending = true
		}
		await store.receive(\.lidClosedOverrideUpdated, .on) {
			$0.isLidClosedOverrideRequestPending = false
			$0.lidClosedOverride = .on
		}

		await clock.advance(by: .seconds(10))
		await store.receive(\.timerFinished) {
			$0.activation = .inactive
			$0.isLidClosedOverrideRequestPending = true
		}
		await store.receive(\.lidClosedOverrideUpdated, .off(nil)) {
			$0.isLidClosedOverrideRequestPending = false
			$0.lidClosedOverride = .off(nil)
		}

		await clock.advance(by: OverridePolicy.leaseDuration)
		#expect(disarmCount.get() == 1)
	}

	@Test
	func `a failed arm starts no activation and rechecks the helper's approval`() async {
		struct HelperUnreachable: Error {}
		let store = makeStore(state: AppReducer.State(helperStatus: .enabled)) {
			$0.lidClosedOverride.arm = { throw HelperUnreachable() }
			$0.lidClosedOverride.helperStatus = { .requiresApproval }
		}

		await store.send(.view(.setLidClosedOverride(true))) {
			$0.isLidClosedOverrideRequestPending = true
		}
		await store.receive(\.lidClosedOverrideRequestFailed, .requiresApproval) {
			$0.helperStatus = .requiresApproval
			$0.isLidClosedOverrideRequestPending = false
			$0.lidClosedOverride = .off(.appDisconnected)
		}
	}

	@Test
	func `sleep shows as still disabled until the helper clears the setting`() async {
		struct HelperUnreachable: Error {}
		let clock = TestClock()
		let disarmReplies = Mutex<[Result<OverrideState, HelperUnreachable>]>([
			.success(.off(.sleepSettingFailed)),
			.failure(HelperUnreachable()),
			.success(.off(nil)),
		])
		let state = AppReducer.State(activation: .indefinite, helperStatus: .enabled)
		let store = makeStore(state: state) {
			$0.continuousClock = clock
			$0.lidClosedOverride.arm = { .on }
			$0.lidClosedOverride.disarm = { try disarmReplies.withLock { $0.removeFirst() }.get() }
			$0.lidClosedOverride.helperStatus = { .enabled }
			$0.lidClosedOverride.renewLease = { .off(.sleepSettingFailed) }
		}

		await store.send(.view(.setLidClosedOverride(true))) {
			$0.isLidClosedOverrideRequestPending = true
		}
		await store.receive(\.lidClosedOverrideUpdated, .on) {
			$0.isLidClosedOverrideRequestPending = false
			$0.lidClosedOverride = .on
		}

		await clock.advance(by: OverridePolicy.leaseDuration / 4)
		await store.receive(\.lidClosedOverrideUpdated, .off(.sleepSettingFailed)) {
			$0.lidClosedOverride = .off(.sleepSettingFailed)
		}
		#expect(store.state.isSleepStillDisabled)

		await clock.advance(by: .seconds(15))
		await store.receive(\.lidClosedOverrideUpdated, .off(.sleepSettingFailed))

		await clock.advance(by: .seconds(15))
		await store.receive(\.lidClosedOverrideRequestFailed, .enabled)

		await clock.advance(by: .seconds(15))
		await store.receive(\.lidClosedOverrideUpdated, .off(nil)) {
			$0.lidClosedOverride = .off(nil)
		}
		#expect(!store.state.isSleepStillDisabled)
	}

	@Test
	func `an arm that failed without leaving sleep disabled doesn't say it did`() async {
		let store = makeStore(state: AppReducer.State(helperStatus: .enabled)) {
			$0.lidClosedOverride.arm = { .off(.sleepSettingFailed) }
			$0.lidClosedOverride.disarm = { .off(nil) }
		}

		await store.send(.view(.setLidClosedOverride(true))) {
			$0.isLidClosedOverrideRequestPending = true
		}
		await store.receive(\.lidClosedOverrideUpdated, .off(nil)) {
			$0.isLidClosedOverrideRequestPending = false
		}
	}

	@Test
	func `a refusal for heat shows until power or heat changes`() async {
		let state = AppReducer.State(
			activation: .indefinite,
			helperStatus: .enabled,
			powerSource: .ac,
		)
		let store = makeStore(state: state) {
			$0.lidClosedOverride.arm = { .off(.tooHot) }
			$0.lidClosedOverride.disarm = { .off(nil) }
		}

		for change in [AppReducer.Action.thermalStateChanged, .powerSourceUpdated(.battery)] {
			await store.send(.view(.setLidClosedOverride(true))) {
				$0.isLidClosedOverrideRequestPending = true
			}
			await store.receive(\.lidClosedOverrideUpdated, .off(.tooHot)) {
				$0.isLidClosedOverrideRequestPending = false
				$0.isTooHotForLidClosedOverride = true
				$0.lidClosedOverride = .off(.tooHot)
			}

			await store.send(.view(.deactivate)) {
				$0.activation = .inactive
				$0.isLidClosedOverrideRequestPending = true
			}
			await store.receive(\.lidClosedOverrideUpdated, .off(nil)) {
				$0.isLidClosedOverrideRequestPending = false
				$0.lidClosedOverride = .off(nil)
			}

			await store.send(change) {
				$0.isTooHotForLidClosedOverride = false
				if case let .powerSourceUpdated(powerSource) = change {
					$0.powerSource = powerSource
				}
			}
		}
	}

	@Test
	func `launch clears an override left by an earlier run`() async {
		let store = makeStore {
			$0.lidClosedOverride.disarm = { .off(nil) }
			$0.lidClosedOverride.hasLid = { true }
			$0.lidClosedOverride.helperStatus = { .enabled }
			$0.lidClosedOverride.thermalStateChanges = { .finished }
			$0.powerSource.updates = { .finished }
			$0.smAppService.isEnabled = { false }
		}

		await store.send(.view(.setup)) {
			$0.hasLid = true
			$0.helperStatus = .enabled
			$0.isLidClosedOverrideRequestPending = true
		}
		await store.receive(\.lidClosedOverrideUpdated, .off(nil)) {
			$0.isLidClosedOverrideRequestPending = false
		}
	}

	@Test(arguments: [
		MiddleClick(
			expectedOverrideState: .on,
			lidClosedOverride: .off(nil),
			powerSource: .ac,
			testDescription: "off arms",
		),
		MiddleClick(
			expectedOverrideState: .off(nil),
			lidClosedOverride: .on,
			powerSource: .battery,
			testDescription: "on disarms, even on battery",
		),
		MiddleClick(
			expectedOverrideState: nil,
			lidClosedOverride: .off(nil),
			powerSource: .battery,
			testDescription: "on battery is ignored",
		),
		MiddleClick(
			expectedOverrideState: nil,
			isRequestPending: true,
			lidClosedOverride: .off(nil),
			powerSource: .ac,
			testDescription: "a pending request is ignored",
		),
	])
	func `a middle click toggles the override when the menu toggle could`(
		_ click: MiddleClick,
	) async {
		let state = AppReducer.State(
			activation: .indefinite,
			hasLid: true,
			helperStatus: .enabled,
			isLidClosedOverrideRequestPending: click.isRequestPending,
			lidClosedOverride: click.lidClosedOverride,
			powerSource: click.powerSource,
		)
		let store = makeStore(state: state) {
			$0.continuousClock = TestClock()
			$0.lidClosedOverride.arm = { .on }
			$0.lidClosedOverride.disarm = { .off(nil) }
		}

		guard let expectedOverrideState = click.expectedOverrideState else {
			await store.send(.statusItemMiddleClicked)
			return
		}
		await store.send(.statusItemMiddleClicked) {
			$0.isLidClosedOverrideRequestPending = true
		}
		await store.receive(\.lidClosedOverrideUpdated, expectedOverrideState) {
			$0.isLidClosedOverrideRequestPending = false
			$0.lidClosedOverride = expectedOverrideState
		}
		await store.skipInFlightEffects(strict: false)
	}

	@Test
	func `allowing the helper opens System Settings and picks up a setting it still holds`() async {
		let clock = TestClock()
		let disarmReplies = Mutex<[OverrideState]>([.off(.sleepSettingFailed), .off(nil)])
		let openCount = Counter()
		let statuses = Mutex<[HelperStatus]>([.requiresApproval, .requiresApproval, .enabled])
		let store = makeStore {
			$0.continuousClock = clock
			$0.lidClosedOverride.disarm = { disarmReplies.withLock { $0.removeFirst() } }
			$0.lidClosedOverride.helperStatus = { statuses.withLock { $0.removeFirst() } }
			$0.lidClosedOverride.openHelperSettings = { openCount.increment() }
			$0.lidClosedOverride.registerHelper = {}
		}

		await store.send(.view(.allowHelper))
		await store.receive(\.helperStatusUpdated, .requiresApproval) {
			$0.helperStatus = .requiresApproval
		}
		#expect(openCount.get() == 1)

		await clock.advance(by: .seconds(10))
		await store.receive(\.helperStatusUpdated, .enabled) {
			$0.helperStatus = .enabled
			$0.isLidClosedOverrideRequestPending = true
		}
		await store.receive(\.lidClosedOverrideUpdated, .off(.sleepSettingFailed)) {
			$0.isLidClosedOverrideRequestPending = false
			$0.lidClosedOverride = .off(.sleepSettingFailed)
		}

		await clock.advance(by: .seconds(15))
		await store.receive(\.lidClosedOverrideUpdated, .off(nil)) {
			$0.lidClosedOverride = .off(nil)
		}
	}

	@Test
	func `removing a helper that still holds the setting explains why it stays`() async {
		let alerts = Mutex<[String]>([])
		let clock = TestClock()
		let store = makeStore(state: AppReducer.State(helperStatus: .enabled)) {
			$0.continuousClock = clock
			$0.lidClosedOverride.disarm = { .off(nil) }
			$0.lidClosedOverride.helperStatus = { .enabled }
			$0.lidClosedOverride.removeHelper = { throw LidClosedOverrideError.settingStillHeld }
			$0.nsApp.showAlert = { message, _ in alerts.withLock { $0.append(message) } }
		}

		await store.send(.view(.removeHelper))
		await store.receive(\.helperRemovalBlocked) {
			$0.lidClosedOverride = .off(.sleepSettingFailed)
		}
		await store.receive(\.helperStatusUpdated, .enabled)

		#expect(alerts.withLock { $0 } == ["Beans can’t remove the helper yet"])

		await clock.advance(by: .seconds(15))
		await store.receive(\.lidClosedOverrideUpdated, .off(nil)) {
			$0.lidClosedOverride = .off(nil)
		}
	}

	private func makeStore(
		state: AppReducer.State = AppReducer.State(),
		_ withDependencies: (inout DependencyValues) -> Void = { _ in },
	) -> TestStoreOf<AppReducer> {
		TestStore(initialState: state) {
			AppReducer()
		} withDependencies: {
			$0.powerAssertion = PowerAssertionClient(
				activate: { activateCount.increment() },
				deactivate: { deactivateCount.increment() },
			)
			$0.lidClosedOverride.hasLid = { false }
			$0.nsEvent.statusItemMiddleClicks = { .finished }
			withDependencies(&$0)
		}
	}
}
