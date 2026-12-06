import AppKit
public import Dependencies
import DependenciesMacros

extension DependencyValues {
	public var nsEvent: NSEventDependency {
		get { self[NSEventDependency.self] }
		set { self[NSEventDependency.self] = newValue }
	}
}

@DependencyClient
public struct NSEventDependency: Sendable {
	/// Every middle-button click on one of the app's status items.
	public var statusItemMiddleClicks: @MainActor @Sendable () -> AsyncStream<Void> = { .finished }
}

extension NSEventDependency: DependencyKey {
	public static let liveValue = Self(
		statusItemMiddleClicks: {
			AsyncStream { continuation in
				let yieldIfOnStatusItem = { @MainActor (event: NSEvent) in
					if event.buttonNumber == middleButtonNumber, isOnStatusItem(screenLocation(of: event)) {
						continuation.yield()
					}
				}
				let localMonitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseUp) { event in
					yieldIfOnStatusItem(event)
					return event
				}
				// macOS 27 sends a status item's middle clicks to another app, never to its own.
				let globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .otherMouseUp) { event in
					yieldIfOnStatusItem(event)
				}
				let removal = MonitorRemoval(monitors: [localMonitor, globalMonitor])
				continuation.onTermination = { _ in
					Task { @MainActor in removal.perform() }
				}
			}
		},
	)

	public static let testValue = Self()

	private static let middleButtonNumber = 2

	/// A global monitor's event has no window, and its location is already in screen coordinates.
	@MainActor
	private static func screenLocation(of event: NSEvent) -> NSPoint {
		event.window.map { $0.convertPoint(toScreen: event.locationInWindow) } ?? event.locationInWindow
	}

	/// A full-screen app hides the menu bar but leaves the status item's frame where it was.
	@MainActor
	private static func isOnStatusItem(_ location: NSPoint) -> Bool {
		NSApp.windows.contains { window in
			window.level == .statusBar
				&& window.occlusionState.contains(.visible)
				&& window.frame.contains(location)
		}
	}
}

private struct MonitorRemoval {
	nonisolated(unsafe) let monitors: [Any?]

	@MainActor
	func perform() {
		for case let monitor? in monitors {
			NSEvent.removeMonitor(monitor)
		}
	}
}
