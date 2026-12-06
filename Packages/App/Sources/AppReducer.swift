public import ComposableArchitecture
import DepBatteryLevel
public import DepLidClosedOverride
import DepNSApp
import DepPowerAssertion
import DepSMAppService
public import LidClosedOverride
import OSLog

private let logger = Logger(subsystem: "com.brzzdev.Beans", category: "App")

@Reducer
public struct AppReducer: Reducer, Sendable {
	@ObservableState
	public struct State: Equatable {
		@Shared(.activateOnLaunch) public var activateOnLaunch
		@Shared(.deactivateOnLowBattery) public var deactivateOnLowBattery
		public var activation: Activation = .inactive
		public var hasLid = false
		public var helperStatus: HelperStatus = .notRegistered
		public var launchAtLogin = false
		public var lidClosedOverride: OverrideState = .off(nil)
		public var powerSource: PowerSource = .unknown

		public var isActive: Bool {
			activation != .inactive
		}

		public var isLidClosedOverrideOn: Bool {
			lidClosedOverride == .on
		}

		init() {}

		#if DEBUG
		init(
			activateOnLaunch: Bool = false,
			activation: Activation = .inactive,
			deactivateOnLowBattery: Bool = false,
			hasLid: Bool = false,
			helperStatus: HelperStatus = .notRegistered,
			launchAtLogin: Bool = false,
			lidClosedOverride: OverrideState = .off(nil),
			powerSource: PowerSource = .unknown,
		) {
			_activateOnLaunch = Shared(wrappedValue: activateOnLaunch, .activateOnLaunch)
			_deactivateOnLowBattery = Shared(
				wrappedValue: deactivateOnLowBattery,
				.deactivateOnLowBattery,
			)
			self.activation = activation
			self.hasLid = hasLid
			self.helperStatus = helperStatus
			self.launchAtLogin = launchAtLogin
			self.lidClosedOverride = lidClosedOverride
			self.powerSource = powerSource
		}
		#endif
	}

	public enum Action: ViewAction {
		case batteryLevelUpdated(Int)
		case helperStatusUpdated(HelperStatus)
		case lidClosedOverrideUpdated(OverrideState)
		case powerSourceUpdated(PowerSource)
		case timerFinished
		case view(View)

		@CasePathable
		public enum View {
			case activateForDuration(Duration)
			case activateIndefinitely
			case allowHelper
			case deactivate
			case quit
			case removeHelper
			case setActivateOnLaunch(Bool)
			case setDeactivateOnLowBattery(Bool)
			case setLaunchAtLogin(Bool)
			case setLidClosedOverride(Bool)
			case setup
		}
	}

	private enum CancelID {
		case batteryMonitor
		case helperApproval
		case lidClosedOverride
		case powerSourceMonitor
		case timer
	}

	private static let helperApprovalPollInterval = Duration.seconds(1)
	private static let helperApprovalPolls = 300

	/// Well inside the helper's lease, so one late renewal doesn't end the override.
	private static let leaseRenewalInterval = OverridePolicy.leaseDuration / 4

	/// Battery percentage at or below which an active session deactivates
	/// when "deactivate on low battery" is enabled.
	private static let lowBatteryThreshold = 10

	@Dependency(\.batteryLevel) var batteryLevel
	@Dependency(\.continuousClock) var clock
	@Dependency(\.lidClosedOverride) var lidClosedOverride
	@Dependency(\.nsApp) var nsApp
	@Dependency(\.powerAssertion) var powerAssertion
	@Dependency(\.smAppService) var smAppService

	public var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case let .batteryLevelUpdated(level):
				if state.isActive, state.deactivateOnLowBattery, level <= Self.lowBatteryThreshold {
					logger.info("Battery at \(level)%, deactivating")
					return deactivate(state: &state)
				}
				return .none

			case let .helperStatusUpdated(status):
				state.helperStatus = status
				return .none

			case let .lidClosedOverrideUpdated(overrideState):
				state.lidClosedOverride = overrideState
				// Only once the helper holds the override, so a refused arm leaves nothing running.
				guard overrideState == .on, !state.isActive else {
					return .none
				}
				return activate(state: &state, .indefinite)

			case let .powerSourceUpdated(powerSource):
				state.powerSource = powerSource
				return .none

			case .view(.setup):
				state.launchAtLogin = smAppService.isEnabled()
				let lidClosedOverrideSetup = setUpLidClosedOverride(state: &state)
				guard state.activateOnLaunch else {
					return lidClosedOverrideSetup
				}
				logger.info("Activate on launch enabled, activating")
				return .merge(lidClosedOverrideSetup, activate(state: &state, .indefinite))

			case let .view(.activateForDuration(duration)):
				logger.info("Activating for \(duration)")
				return activate(state: &state, .timed(duration))

			case .view(.activateIndefinitely):
				logger.info("Activating indefinitely")
				return activate(state: &state, .indefinite)

			case .view(.allowHelper):
				return allowHelperEffect()

			case .timerFinished, .view(.deactivate):
				logger.info("Deactivating")
				return deactivate(state: &state)

			case .view(.quit):
				logger.info("Quitting")
				powerAssertion.deactivate()
				return .run { [nsApp] _ in
					await nsApp.terminate()
				}

			case .view(.removeHelper):
				state.lidClosedOverride = .off(nil)
				return .merge(
					.cancel(id: CancelID.helperApproval),
					.cancel(id: CancelID.lidClosedOverride),
					removeHelperEffect(),
				)

			case let .view(.setActivateOnLaunch(enabled)):
				state.$activateOnLaunch.withLock { $0 = enabled }
				logger.info("Activate on launch: \(enabled)")
				return .none

			case let .view(.setDeactivateOnLowBattery(enabled)):
				state.$deactivateOnLowBattery.withLock { $0 = enabled }
				logger.info("Deactivate on low battery: \(enabled)")
				return monitorEffect(state: state)

			case let .view(.setLaunchAtLogin(enabled)):
				do {
					if enabled {
						try smAppService.register()
					} else {
						try smAppService.unregister()
					}
					state.launchAtLogin = enabled
					logger.info("Launch at login: \(enabled)")
				} catch {
					logger.error("Failed to set launch at login: \(error)")
				}
				return .none

			case .view(.setLidClosedOverride(false)):
				logger.info("Turning the lid-closed override off")
				return disarmEffect()

			case .view(.setLidClosedOverride(true)):
				logger.info("Turning the lid-closed override on")
				return armEffect()
			}
		}
	}

	public init() {}

	private func activate(state: inout State, _ activation: Activation) -> Effect<Action> {
		powerAssertion.activate()
		state.activation = activation
		return .merge(
			timerEffect(for: activation),
			monitorEffect(state: state),
		)
	}

	private func deactivate(state: inout State) -> Effect<Action> {
		powerAssertion.deactivate()
		state.activation = .inactive
		return .merge(
			.cancel(id: CancelID.batteryMonitor),
			.cancel(id: CancelID.timer),
			state.helperStatus == .enabled ? disarmEffect() : .none,
		)
	}

	private func timerEffect(for activation: Activation) -> Effect<Action> {
		guard case let .timed(duration) = activation else {
			return .cancel(id: CancelID.timer)
		}
		return .run { send in
			try await clock.sleep(for: duration)
			await send(.timerFinished)
		}
		.cancellable(id: CancelID.timer, cancelInFlight: true)
	}

	private func monitorEffect(state: State) -> Effect<Action> {
		if state.deactivateOnLowBattery, state.isActive {
			return .run { send in
				for await level in batteryLevel.updates() {
					await send(.batteryLevelUpdated(level))
				}
			}
			.cancellable(id: CancelID.batteryMonitor, cancelInFlight: true)
		}
		return .cancel(id: CancelID.batteryMonitor)
	}

	/// The override is never restored on launch, so a setting left by an earlier run is cleared.
	private func setUpLidClosedOverride(state: inout State) -> Effect<Action> {
		state.hasLid = lidClosedOverride.hasLid()
		guard state.hasLid else {
			return .none
		}
		state.helperStatus = lidClosedOverride.helperStatus()
		let powerSourceMonitor = Effect<Action>.run { send in
			for await powerSource in batteryLevel.powerSourceUpdates() {
				await send(.powerSourceUpdated(powerSource))
			}
		}
		.cancellable(id: CancelID.powerSourceMonitor, cancelInFlight: true)
		guard state.helperStatus == .enabled else {
			return powerSourceMonitor
		}
		return .merge(powerSourceMonitor, disarmEffect())
	}

	private func armEffect() -> Effect<Action> {
		.run { send in
			var overrideState = try await lidClosedOverride.arm()
			await send(.lidClosedOverrideUpdated(overrideState))
			while overrideState == .on {
				try await clock.sleep(for: Self.leaseRenewalInterval)
				overrideState = try await lidClosedOverride.renewLease()
				await send(.lidClosedOverrideUpdated(overrideState))
			}
		} catch: { error, send in
			await helperRequestFailed(error, send: send)
		}
		.cancellable(id: CancelID.lidClosedOverride, cancelInFlight: true)
	}

	private func disarmEffect() -> Effect<Action> {
		.run { send in
			try await send(.lidClosedOverrideUpdated(lidClosedOverride.disarm()))
		} catch: { error, send in
			await helperRequestFailed(error, send: send)
		}
		.cancellable(id: CancelID.lidClosedOverride, cancelInFlight: true)
	}

	/// A failed request drops the app's session, and the helper ends the override when it does.
	/// The request may have failed because the helper's approval was revoked.
	private func helperRequestFailed(_ error: any Error, send: Send<Action>) async {
		logger.error("Lid-closed override request failed: \(error)")
		await send(.lidClosedOverrideUpdated(.off(.appDisconnected)))
		await send(.helperStatusUpdated(lidClosedOverride.helperStatus()))
	}

	private func allowHelperEffect() -> Effect<Action> {
		.run { send in
			do {
				try lidClosedOverride.registerHelper()
			} catch {
				logger.info("Helper registration needs approval: \(error)")
			}
			var status = lidClosedOverride.helperStatus()
			await send(.helperStatusUpdated(status))
			guard status != .enabled else { return }
			lidClosedOverride.openHelperSettings()
			for _ in 0 ..< Self.helperApprovalPolls {
				try await clock.sleep(for: Self.helperApprovalPollInterval)
				let newStatus = lidClosedOverride.helperStatus()
				guard newStatus != status else { continue }
				status = newStatus
				await send(.helperStatusUpdated(status))
				guard status != .enabled else { return }
			}
		}
		.cancellable(id: CancelID.helperApproval, cancelInFlight: true)
	}

	private func removeHelperEffect() -> Effect<Action> {
		.run { send in
			do {
				try await lidClosedOverride.removeHelper()
			} catch LidClosedOverrideError.settingStillHeld {
				logger.error("Helper still holds SleepDisabled, not removing it")
				await nsApp.showAlert(
					"Beans can’t remove the helper yet",
					"""
					The helper couldn’t turn system sleep back on, so removing it now would leave your Mac \
					unable to sleep. It keeps retrying; try again in a moment.
					""",
				)
			} catch {
				logger.error("Failed to remove the helper: \(error)")
			}
			await send(.helperStatusUpdated(lidClosedOverride.helperStatus()))
		}
	}
}

extension SharedReaderKey where Self == AppStorageKey<Bool>.Default {
	static var activateOnLaunch: Self {
		Self[.appStorage("activateOnLaunch"), default: false]
	}

	static var deactivateOnLowBattery: Self {
		Self[.appStorage("deactivateOnLowBattery"), default: false]
	}
}
