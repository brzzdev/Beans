public import ComposableArchitecture
import DepLidClosedOverride
import LidClosedOverride
public import SwiftUI

@ViewAction(for: AppReducer.self)
public struct BeansApp: App {
	@State private var isInserted = true

	public let store = Store(initialState: AppReducer.State()) {
		AppReducer()
	}

	public var body: some Scene {
		MenuBarExtra(isInserted: $isInserted) {
			MenuContent(store: store)
		} label: {
			Image(systemName: menuBarSymbol)
				.symbolRenderingMode(.hierarchical)
		}
	}

	private var menuBarSymbol: String {
		if store.isLidClosedOverrideOn {
			return "cup.and.heat.waves.fill"
		}
		return store.isActive ? "mug.fill" : "mug"
	}

	public init() {
		send(.setup)
	}
}

private struct MenuContent: View {
	@Bindable var store: StoreOf<AppReducer>

	var body: some View {
		if store.isActive {
			switch store.activation {
			case let .timed(duration):
				Text("Keeping awake for \(duration.formatted())")

			default:
				Text("Keeping awake indefinitely")
			}
			Divider()
			Button("Deactivate") {
				store.send(.view(.deactivate))
			}
			.keyboardShortcut("d")
		} else {
			Text("Inactive")
			Divider()
			Button("Indefinitely") {
				store.send(.view(.activateIndefinitely))
			}
			.keyboardShortcut("a")
			ForEach(ActivationDuration.allCases) { activationDuration in
				Button(activationDuration.label) {
					store.send(.view(.activateForDuration(activationDuration.duration)))
				}
			}
		}
		Divider()
		if store.hasLid {
			LidClosedOverrideItems(store: store)
			Divider()
		}
		Toggle("Activate on Launch", isOn: $store.activateOnLaunch.sending(\.view.setActivateOnLaunch))
		Toggle(
			"Deactivate on Low Battery",
			isOn: $store.deactivateOnLowBattery.sending(\.view.setDeactivateOnLowBattery),
		)
		Toggle("Launch at Login", isOn: $store.launchAtLogin.sending(\.view.setLaunchAtLogin))
		Divider()
		Button("Quit") {
			store.send(.view(.quit))
		}
		.keyboardShortcut("q")
	}
}

private struct LidClosedOverrideItems: View {
	private static let title = "Stay Awake with Lid Closed"

	@Bindable var store: StoreOf<AppReducer>

	private var subtitle: String? {
		if store.isSleepStillDisabled {
			return "Sleep is still disabled. Helper is retrying…"
		}
		if store.isLidClosedOverrideUnavailable {
			return "Connect power to use"
		}
		return store.isTooHotForLidClosedOverride ? "Mac is too hot" : nil
	}

	var body: some View {
		switch store.helperStatus {
		case .enabled:
			Toggle(
				isOn: $store.isLidClosedOverrideOn.sending(\.view.setLidClosedOverride),
			) {
				Text(Self.title)
				if let subtitle {
					Text(subtitle)
				}
			}
			.disabled(store.isLidClosedOverrideUnavailable)

		case .notRegistered, .requiresApproval:
			Button {
				store.send(.view(.allowHelper))
			} label: {
				Text(Self.title)
				Text("Allow in System Settings…")
			}
		}
		if store.helperStatus != .notRegistered {
			Button("Remove Helper") {
				store.send(.view(.removeHelper))
			}
		}
	}
}
