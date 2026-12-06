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
	/// Every middle-button click the app receives, through a local monitor.
	public var middleClicks: @MainActor @Sendable () -> AsyncStream<Void> = { .finished }
}

extension NSEventDependency: DependencyKey {
	public static let liveValue = Self(
		middleClicks: {
			AsyncStream { continuation in
				let monitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseUp) { event in
					if event.buttonNumber == middleButtonNumber {
						continuation.yield()
					}
					return event
				}
				let removal = MonitorRemoval(monitor: monitor)
				continuation.onTermination = { _ in
					Task { @MainActor in removal.perform() }
				}
			}
		},
	)

	public static let testValue = Self()

	private static let middleButtonNumber = 2
}

private struct MonitorRemoval {
	nonisolated(unsafe) let monitor: Any?

	@MainActor
	func perform() {
		if let monitor {
			NSEvent.removeMonitor(monitor)
		}
	}
}
