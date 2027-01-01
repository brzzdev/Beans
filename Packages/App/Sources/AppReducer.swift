public import ComposableArchitecture
public import DepLidClosedOverride
import DepNSApp
import DepNSEvent
import DepPowerAssertion
import DepPowerSource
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
		/// Whether heat refused the last arm, until the heat or power may have changed.
		public var isTooHotForLidClosedOverride = false
		public var launchAtLogin = false
		public var lidClosedOverride: OverrideState = .off(nil)
		public var powerSource: PowerSource = .unknown

		/// Whether the **lid-closed override** started the current **Activation**.
		var activationEndsWithLidClosedOverride = false
		/// Whether an arm or disarm request still awaits the helper's first reply.
		var isLidClosedOverrideRequestPending = false

		public var isActive: Bool {
			activation != .inactive
		}

		public var isLidClosedOverrideOn: Bool {
			lidClosedOverride == .on
		}

		/// The helper refuses to arm off power, so only turning the override off stays possible.
		public var isLidClosedOverrideUnavailable: Bool {
			powerSource != .ac && !isLidClosedOverrideOn
		}

		public var isSleepStillDisabled: Bool {
			lidClosedOverride == .off(.sleepSettingFailed)
		}

		init() {}

		#if DEBUG
		init(
			activateOnLaunch: Bool = false,
			activation: Activation = .inactive,
			deactivateOnLowBattery: Bool = false,
			hasLid: Bool = false,
			helperStatus: HelperStatus = .notRegistered,
			isLidClosedOverrideRequestPending: Bool = false,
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
			self.isLidClosedOverrideRequestPending = isLidClosedOverrideRequestPending
			self.launchAtLogin = launchAtLogin
			self.lidClosedOverride = lidClosedOverride
			self.powerSource = powerSource
		}
		#endif
	}

	public enum Action: ViewAction {
		case batteryLevelUpdated(Int)
		case helperRemovalBlocked
		case helperStatusUpdated(HelperStatus)
		case lidClosedOverrideRequestFailed(HelperStatus)
		case lidClosedOverrideUpdated(OverrideState)
		case powerSourceUpdated(PowerSource)
		case statusItemMiddleClicked
		case thermalStateChanged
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
		case middleClickMonitor
		case powerSourceMonitor
		case thermalStateMonitor
		case timer
	}

	private static let helperApprovalPollInterval = Duration.seconds(2)
	private static let helperApprovalPolls = 60

	/// Well inside the helper's lease, so one late renewal doesn't end the override.
	private static let leaseRenewalInterval = OverridePolicy.leaseDuration / 4

	/// Battery percentage at or below which an active session deactivates
	/// when "deactivate on low battery" is enabled.
	private static let lowBatteryThreshold = 10

	private static let sleepSettingRecheckInterval = Duration.seconds(15)

	@Dependency(\.continuousClock) var clock
	@Dependency(\.lidClosedOverride) var lidClosedOverride
	@Dependency(\.nsApp) var nsApp
	@Dependency(\.nsEvent) var nsEvent
	@Dependency(\.powerAssertion) var powerAssertion
	@Dependency(\.powerSource) var powerSource
	@Dependency(\.smAppService) var smAppService

	public var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case let .batteryLevelUpdated(level):
				// The override runs only on power, so a low battery is charging.
				if
					state.isActive,
					state.deactivateOnLowBattery,
					!state.isLidClosedOverrideOn,
					level <= Self.lowBatteryThreshold
				{
					logger.info("Battery at \(level)%, deactivating")
					return deactivate(state: &state)
				}
				return .none

			case .helperRemovalBlocked:
				// An override turned on since has its own reply.
				guard !state.isLidClosedOverrideOn, !state.isLidClosedOverrideRequestPending else {
					return .none
				}
				state.lidClosedOverride = .off(.sleepSettingFailed)
				return recheckSleepSettingEffect()

			case let .helperStatusUpdated(status):
				let isNewlyEnabled = status == .enabled && state.helperStatus != .enabled
				state.helperStatus = status
				// It may still hold a setting from before it was disabled.
				return isNewlyEnabled ? disarmEffect(state: &state) : .none

			case let .lidClosedOverrideRequestFailed(helperStatus):
				state.helperStatus = helperStatus
				state.isLidClosedOverrideRequestPending = false
				// Only a reply can say that the helper cleared the setting.
				if state.isSleepStillDisabled, helperStatus == .enabled {
					return recheckSleepSettingEffect()
				}
				state.lidClosedOverride = .off(.appDisconnected)
				return endActivationStartedByOverride(state: &state)

			case let .lidClosedOverrideUpdated(overrideState):
				state.isLidClosedOverrideRequestPending = false
				if overrideState == .off(.tooHot), !state.isLidClosedOverrideOn {
					state.isTooHotForLidClosedOverride = true
				}
				state.lidClosedOverride = overrideState
				guard overrideState == .on else {
					return .merge(
						endActivationStartedByOverride(state: &state),
						state.isSleepStillDisabled ? recheckSleepSettingEffect() : .none,
					)
				}
				// Only once the helper holds the override, so a refused arm leaves nothing running.
				guard !state.isActive else {
					return .none
				}
				state.activationEndsWithLidClosedOverride = true
				return activate(state: &state, .indefinite)

			case let .powerSourceUpdated(powerSource):
				state.isTooHotForLidClosedOverride = false
				state.powerSource = powerSource
				return .none

			case .statusItemMiddleClicked:
				logger.info("Status item middle-clicked")
				guard
					state.hasLid,
					state.helperStatus == .enabled,
					!state.isLidClosedOverrideUnavailable,
					!state.isLidClosedOverrideRequestPending
				else {
					return .none
				}
				return setLidClosedOverride(!state.isLidClosedOverrideOn, state: &state)

			case .thermalStateChanged:
				state.isTooHotForLidClosedOverride = false
				return .none

			case .view(.setup):
				state.launchAtLogin = smAppService.isEnabled()
				let setup = Effect.merge(middleClickMonitorEffect(), setUpLidClosedOverride(state: &state))
				guard state.activateOnLaunch else {
					return setup
				}
				logger.info("Activate on launch enabled, activating")
				return .merge(setup, activate(state: &state, .indefinite))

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
				state.isLidClosedOverrideRequestPending = false
				if !state.isSleepStillDisabled {
					state.lidClosedOverride = .off(nil)
				}
				return .merge(
					.cancel(id: CancelID.helperApproval),
					state.isSleepStillDisabled
						? recheckSleepSettingEffect()
						: .cancel(id: CancelID.lidClosedOverride),
					endActivationStartedByOverride(state: &state),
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

			case let .view(.setLidClosedOverride(isOn)):
				return setLidClosedOverride(isOn, state: &state)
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
		.merge(
			endActivation(state: &state),
			state.helperStatus == .enabled ? disarmEffect(state: &state) : .none,
		)
	}

	private func endActivationStartedByOverride(state: inout State) -> Effect<Action> {
		state.activationEndsWithLidClosedOverride ? endActivation(state: &state) : .none
	}

	/// Leaves the override alone, for when it has already ended.
	private func endActivation(state: inout State) -> Effect<Action> {
		powerAssertion.deactivate()
		state.activation = .inactive
		state.activationEndsWithLidClosedOverride = false
		return .merge(
			.cancel(id: CancelID.batteryMonitor),
			.cancel(id: CancelID.timer),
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
				for await level in powerSource.batteryLevelUpdates() {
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
			for await source in powerSource.updates() {
				await send(.powerSourceUpdated(source))
			}
		}
		.cancellable(id: CancelID.powerSourceMonitor, cancelInFlight: true)
		let thermalStateMonitor = Effect<Action>.run { send in
			for await _ in lidClosedOverride.thermalStateChanges() {
				await send(.thermalStateChanged)
			}
		}
		.cancellable(id: CancelID.thermalStateMonitor, cancelInFlight: true)
		return .merge(
			powerSourceMonitor,
			thermalStateMonitor,
			state.helperStatus == .enabled ? disarmEffect(state: &state) : .none,
		)
	}

	private func middleClickMonitorEffect() -> Effect<Action> {
		.run { send in
			for await _ in await nsEvent.statusItemMiddleClicks() {
				await send(.statusItemMiddleClicked)
			}
		}
		.cancellable(id: CancelID.middleClickMonitor, cancelInFlight: true)
	}

	private func setLidClosedOverride(_ isOn: Bool, state: inout State) -> Effect<Action> {
		guard isOn else {
			logger.info("Turning the lid-closed override off")
			return .merge(
				endActivationStartedByOverride(state: &state),
				disarmEffect(state: &state),
			)
		}
		logger.info("Turning the lid-closed override on")
		return armEffect(state: &state)
	}

	private func armEffect(state: inout State) -> Effect<Action> {
		state.isLidClosedOverrideRequestPending = true
		state.isTooHotForLidClosedOverride = false
		return .run { send in
			var overrideState = try await lidClosedOverride.arm()
			// Also the reply when `SleepDisabled` was never set, which only a disarm tells apart.
			if overrideState == .off(.sleepSettingFailed) {
				try Task.checkCancellation()
				overrideState = await (try? lidClosedOverride.disarm()) ?? overrideState
			}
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

	private func disarmEffect(state: inout State) -> Effect<Action> {
		state.isLidClosedOverrideRequestPending = true
		return .run { send in
			try await send(.lidClosedOverrideUpdated(lidClosedOverride.disarm()))
		} catch: { error, send in
			await helperRequestFailed(error, send: send)
		}
		.cancellable(id: CancelID.lidClosedOverride, cancelInFlight: true)
	}

	/// The helper retries on its own but never reports back, so ask until the setting is cleared.
	private func recheckSleepSettingEffect() -> Effect<Action> {
		.run { send in
			try await clock.sleep(for: Self.sleepSettingRecheckInterval)
			try await send(.lidClosedOverrideUpdated(lidClosedOverride.disarm()))
		} catch: { error, send in
			await helperRequestFailed(error, send: send)
		}
		.cancellable(id: CancelID.lidClosedOverride, cancelInFlight: true)
	}

	/// The failure dropped the session, which ends the override, and may mean approval was revoked.
	private func helperRequestFailed(_ error: any Error, send: Send<Action>) async {
		logger.error("Lid-closed override request failed: \(error)")
		await send(.lidClosedOverrideRequestFailed(lidClosedOverride.helperStatus()))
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
				await send(.helperRemovalBlocked)
				await nsApp.showAlert(
					"Beans can’t remove the helper yet",
					"""
					The helper couldn’t turn system sleep back on, so removing it now would leave your Mac \
					unable to sleep. It keeps retrying; try again in a moment.
					""",
				)
			} catch {
				logger.error("Failed to remove the helper: \(error)")
				await nsApp.showAlert("Beans couldn’t remove the helper", error.localizedDescription)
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
