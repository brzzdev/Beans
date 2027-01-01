public import Dependencies
import DependenciesMacros
import Foundation
import IOKit.pwr_mgt
public import LidClosedOverride
import ServiceManagement
import Synchronization
import XPC

extension DependencyValues {
	public var lidClosedOverride: LidClosedOverrideClient {
		get { self[LidClosedOverrideClient.self] }
		set { self[LidClosedOverrideClient.self] = newValue }
	}
}

public enum LidClosedOverrideError: Error {
	case settingStillHeld
}

public enum HelperStatus: Sendable {
	case enabled
	case notRegistered
	case requiresApproval
}

@DependencyClient
public struct LidClosedOverrideClient: Sendable {
	public var arm: @Sendable () async throws -> OverrideState
	public var disarm: @Sendable () async throws -> OverrideState
	public var hasLid: @Sendable () -> Bool = { false }
	public var helperStatus: @Sendable () -> HelperStatus = { .notRegistered }
	public var openHelperSettings: @Sendable () -> Void
	public var registerHelper: @Sendable () throws -> Void
	/// Throws ``LidClosedOverrideError/settingStillHeld`` rather than unregistering a helper that
	/// still holds `SleepDisabled`.
	public var removeHelper: @Sendable () async throws -> Void
	public var renewLease: @Sendable () async throws -> OverrideState
	public var thermalStateChanges: @Sendable () -> AsyncStream<Void> = { .finished }
}

extension LidClosedOverrideClient: DependencyKey {
	public static let liveValue = Self(
		arm: { try await HelperConnection.shared.send(.arm) },
		disarm: { try await HelperConnection.shared.send(.disarm) },
		hasLid: { RootDomain.boolProperty(kAppleClamshellStateKey) != nil },
		helperStatus: {
			switch daemon.status {
			case .enabled: .enabled
			case .requiresApproval: .requiresApproval
			case .notFound, .notRegistered: .notRegistered
			@unknown default: .notRegistered
			}
		},
		openHelperSettings: { SMAppService.openSystemSettingsLoginItems() },
		registerHelper: { try daemon.register() },
		removeHelper: {
			if
				daemon.status == .enabled,
				try await HelperConnection.shared.send(.disarm) == .off(.sleepSettingFailed)
			{
				throw LidClosedOverrideError.settingStillHeld
			}
			try await daemon.unregister()
		},
		renewLease: { try await HelperConnection.shared.send(.renewLease) },
		thermalStateChanges: {
			// The system posts changes only to a process that has read the state.
			_ = ProcessInfo.processInfo.thermalState
			return AsyncStream { continuation in
				let task = Task {
					let changes = NotificationCenter.default.notifications(
						named: ProcessInfo.thermalStateDidChangeNotification,
					)
					for await _ in changes {
						continuation.yield()
					}
				}
				continuation.onTermination = { _ in task.cancel() }
			}
		},
	)

	public static let testValue = Self()

	private static var daemon: SMAppService {
		SMAppService.daemon(plistName: HelperService.plistName)
	}
}

/// One session for the app's lifetime, since the override belongs to the session that armed it.
private final class HelperConnection: Sendable {
	static let shared = HelperConnection()

	private let session = Mutex<XPCSession?>(nil)

	/// A session cancelled by a helper restart fails once, so retry on a fresh one.
	func send(_ request: HelperRequest) async throws -> OverrideState {
		do {
			return try await sendOnce(request)
		} catch {
			try Task.checkCancellation()
			return try await sendOnce(request)
		}
	}

	private func sendOnce(_ request: HelperRequest) async throws -> OverrideState {
		let session = try currentSession()
		do {
			return try await withCheckedThrowingContinuation { continuation in
				do {
					try session.send(request) { (result: Result<OverrideState, any Error>) in
						continuation.resume(with: result)
					}
				} catch {
					continuation.resume(throwing: error)
				}
			}
		} catch {
			drop(session)
			throw error
		}
	}

	private func currentSession() throws -> XPCSession {
		try session.withLock { session in
			if let session {
				return session
			}
			let newSession = try XPCSession(
				machService: HelperService.machServiceName,
				options: .privileged,
				requirement: .isFromSameTeam(
					andMatchesSigningIdentifier: HelperService.helperSigningIdentifier,
				),
			)
			session = newSession
			return newSession
		}
	}

	private func drop(_ failed: XPCSession) {
		session.withLock { session in
			guard session === failed else { return }
			session = nil
		}
		failed.cancel(reason: "Request failed")
	}
}
