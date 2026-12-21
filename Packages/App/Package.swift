// swift-tools-version: 6.3

import PackageDescription

let package = Package(
	name: "App",
	platforms: [
		.macOS(.v26),
	],
	products: [
		.library(
			name: "App",
			targets: ["App"],
		),
	],
	dependencies: [
		.package(
			url: "https://github.com/pointfreeco/swift-composable-architecture",
			from: "1.27.1",
			traits: [
				.defaults,
				"ComposableArchitecture2Deprecations",
			],
		),
		.package(
			url: "https://github.com/pointfreeco/swift-dependencies",
			from: "1.17.2",
		),
		.package(path: "../Dependencies/DepLidClosedOverride"),
		.package(path: "../Dependencies/DepNSApp"),
		.package(path: "../Dependencies/DepNSEvent"),
		.package(path: "../Dependencies/DepPowerAssertion"),
		.package(path: "../Dependencies/DepPowerSource"),
		.package(path: "../Dependencies/DepSMAppService"),
		.package(path: "../LidClosedOverride"),
	],
	targets: [
		.target(
			name: "App",
			dependencies: [
				.product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
				"DepLidClosedOverride",
				"DepNSApp",
				"DepNSEvent",
				"DepPowerAssertion",
				"DepPowerSource",
				"DepSMAppService",
				.product(name: "LidClosedOverride", package: "LidClosedOverride"),
			],
			path: "Sources",
		),
		.testTarget(
			name: "AppTests",
			dependencies: [
				"App",
				.product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
				.product(name: "DependenciesTestSupport", package: "swift-dependencies"),
				"DepLidClosedOverride",
				"DepNSApp",
				"DepNSEvent",
				"DepPowerAssertion",
				"DepPowerSource",
				"DepSMAppService",
				.product(name: "LidClosedOverride", package: "LidClosedOverride"),
			],
			path: "Tests",
		),
	],
)

for target in package.targets {
	target.swiftSettings = target.swiftSettings ?? []
	target.swiftSettings?.append(contentsOf: [
		.enableUpcomingFeature("ExistentialAny"),
		.enableUpcomingFeature("ImmutableWeakCaptures"),
		.enableUpcomingFeature("InferIsolatedConformances"),
		.enableUpcomingFeature("InternalImportsByDefault"),
		.enableUpcomingFeature("MemberImportVisibility"),
		.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
	])
	#if compiler(>=6.4)
	target.swiftSettings?.append(contentsOf: [
		.treatAllWarnings(as: .error),
	])
	#endif
}
