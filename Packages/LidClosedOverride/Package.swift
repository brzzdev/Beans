// swift-tools-version: 6.3

import PackageDescription

let package = Package(
	name: "LidClosedOverride",
	platforms: [
		.macOS(.v26),
	],
	products: [
		.library(
			name: "LidClosedOverride",
			targets: ["LidClosedOverride"],
		),
		.library(
			name: "LidClosedOverrideHelper",
			targets: ["LidClosedOverrideHelper"],
		),
	],
	targets: [
		.target(
			name: "LidClosedOverride",
			path: "Sources/LidClosedOverride",
		),
		.target(
			name: "LidClosedOverrideHelper",
			dependencies: ["LidClosedOverride"],
			path: "Sources/LidClosedOverrideHelper",
		),
		.testTarget(
			name: "LidClosedOverrideTests",
			dependencies: [
				"LidClosedOverride",
				"LidClosedOverrideHelper",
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
