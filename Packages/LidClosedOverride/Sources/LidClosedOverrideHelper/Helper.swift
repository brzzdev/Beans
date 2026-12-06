import Dispatch
import Foundation
import LidClosedOverride
import OSLog
import Synchronization
import XPC

private let logger = Logger(subsystem: "com.brzzdev.Beans", category: "Helper")

/// The root launch daemon that holds `SleepDisabled` for a **lid-closed override**.
public enum Helper {
	private static let tickInterval = DispatchTimeInterval.seconds(5)

	public static func run() -> Never {
		let queue = DispatchQueue(label: HelperService.machServiceName)
		let core = CoreBox(HelperCore(environment: .live))
		core.update { $0.start() }

		let listener: XPCListener
		do {
			listener = try XPCListener(
				service: HelperService.machServiceName,
				targetQueue: queue,
				requirement: .isFromSameTeam(
					andMatchesSigningIdentifier: HelperService.appSigningIdentifier,
				),
			) { request in
				let session = UUID()
				return request.accept(
					incomingMessageHandler: { (message: HelperRequest) -> (any Encodable)? in
						core.update { $0.handle(message, from: session) }
					},
					cancellationHandler: { _ in
						core.update { $0.sessionEnded(session) }
					},
				)
			}
		} catch {
			logger.fault("Failed to listen on \(HelperService.machServiceName): \(error)")
			core.update { $0.shutdown() }
			exit(EXIT_FAILURE)
		}

		let timer = DispatchSource.makeTimerSource(queue: queue)
		timer.schedule(deadline: .now() + tickInterval, repeating: tickInterval)
		timer.setEventHandler { core.update { $0.tick() } }
		timer.resume()

		signal(SIGTERM, SIG_IGN)
		let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: queue)
		termination.setEventHandler {
			core.update { $0.shutdown() }
			exit(EXIT_SUCCESS)
		}
		termination.resume()

		withExtendedLifetime((listener, termination, timer)) {
			dispatchMain()
		}
	}
}

private final class CoreBox: Sendable {
	private let core: Mutex<HelperCore>

	init(_ core: HelperCore) {
		self.core = Mutex(core)
	}

	func update<Result: Sendable>(_ body: (inout HelperCore) -> Result) -> Result {
		core.withLock { body(&$0) }
	}
}
