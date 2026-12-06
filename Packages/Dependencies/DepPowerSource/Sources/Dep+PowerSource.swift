public import Dependencies
import DependenciesMacros
import IOKit.ps
public import LidClosedOverride
import Synchronization

extension DependencyValues {
	public var powerSource: PowerSourceClient {
		get { self[PowerSourceClient.self] }
		set { self[PowerSourceClient.self] = newValue }
	}
}

@DependencyClient
public struct PowerSourceClient: Sendable {
	public var batteryLevelUpdates: @Sendable () -> AsyncStream<Int> = { .finished }
	public var updates: @Sendable () -> AsyncStream<PowerSource> = { .finished }
}

extension PowerSourceClient: DependencyKey {
	public static let liveValue = Self(
		batteryLevelUpdates: { powerSourceChanges(currentBatteryLevel) },
		updates: { powerSourceChanges { PowerSource.current } },
	)

	public static let testValue = Self()
}

/// Emits `read()` now and again whenever it changes on a power source notification.
private func powerSourceChanges<Value: Equatable & Sendable>(
	_ read: @escaping @Sendable () -> Value?,
) -> AsyncStream<Value> {
	AsyncStream { continuation in
		let lastValue = Mutex<Value?>(nil)

		@Sendable
		func emitCurrentValue() {
			if let value = read() {
				lastValue.withLock { last in
					if last != value {
						last = value
						continuation.yield(value)
					}
				}
			}
		}

		emitCurrentValue()

		let context = Unmanaged.passRetained(
			CallbackContext(onUpdate: { emitCurrentValue() }),
		)

		let runLoopSource = IOPSNotificationCreateRunLoopSource(
			{ context in
				guard let context else { return }
				let ctx = Unmanaged<CallbackContext>.fromOpaque(context)
					.takeUnretainedValue()
				ctx.onUpdate()
			},
			context.toOpaque(),
		)?.takeRetainedValue()

		if let runLoopSource {
			CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
		} else {
			context.release()
		}

		let cleanup = RunLoopSourceCleanup(source: runLoopSource, context: context)
		continuation.onTermination = { _ in
			cleanup.perform()
		}
	}
}

private final class CallbackContext: Sendable {
	let onUpdate: @Sendable () -> Void

	init(onUpdate: @Sendable @escaping () -> Void) {
		self.onUpdate = onUpdate
	}
}

private struct RunLoopSourceCleanup {
	nonisolated(unsafe) let source: CFRunLoopSource?
	let context: Unmanaged<CallbackContext>

	func perform() {
		if let source {
			CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
			context.release()
		}
	}
}

@Sendable
private func currentBatteryLevel() -> Int? {
	guard
		let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
		let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [Any],
		let source = sources.first,
		let description = IOPSGetPowerSourceDescription(snapshot, source as CFTypeRef)?
			.takeUnretainedValue() as? [String: Any],
		let capacity = description[kIOPSCurrentCapacityKey] as? Int
	else {
		return nil
	}
	return capacity
}
