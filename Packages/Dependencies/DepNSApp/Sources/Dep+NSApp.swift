import AppKit
public import Dependencies
import DependenciesMacros

extension DependencyValues {
	public var nsApp: NSAppDependency {
		get { self[NSAppDependency.self] }
		set { self[NSAppDependency.self] = newValue }
	}
}

@DependencyClient
public struct NSAppDependency: Sendable {
	public var showAlert:
		@MainActor @Sendable (_ message: String, _ informativeText: String) async -> Void
	public var terminate: @MainActor @Sendable () async -> Void
}

extension NSAppDependency: DependencyKey {
	public static let liveValue = Self(
		showAlert: { message, informativeText in
			let alert = NSAlert()
			alert.messageText = message
			alert.informativeText = informativeText
			NSApp.activate()
			alert.runModal()
		},
		terminate: { NSApp.terminate(nil) },
	)

	public static let testValue = Self()
}
