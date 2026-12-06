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
					if event.buttonNumber == middleButtonNumber, isOnStatusItem(NSEvent.mouseLocation) {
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

	@MainActor
	private static func isOnStatusItem(_ location: NSPoint) -> Bool {
		NSApp.windows.contains { window in
			window.level == .statusBar && window.isVisible && window.frame.contains(location)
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
