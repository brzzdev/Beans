import Foundation
import LidClosedOverride
import Testing

struct OverridePolicyTests {
	private let start = ContinuousClock.now

	@Test(arguments: [
		(PowerSource.ac, ProcessInfo.ThermalState.fair, nil),
		(.ac, .serious, EndReason.tooHot),
		(.battery, .nominal, .onBattery),
		(.unknown, .nominal, .onBattery),
	] as [(PowerSource, ProcessInfo.ThermalState, EndReason?)])
	func `it starts only on power and below serious heat`(
		powerSource: PowerSource,
		thermalState: ProcessInfo.ThermalState,
		refusal: EndReason?,
	) {
		let readings = Readings(
			isLidClosed: false,
			powerSource: powerSource,
			thermalState: thermalState,
		)

		#expect(OverridePolicy.refusal(for: readings) == refusal)
	}

	@Test
	func `it ends when the lid reopens after one close`() {
		var policy = OverridePolicy(now: start)

		#expect(policy.endReason(for: readings(lidClosed: false), now: start) == nil)
		#expect(policy.endReason(for: readings(lidClosed: true), now: start) == nil)
		#expect(policy.endReason(for: readings(lidClosed: false), now: start) == .lidOpened)
	}

	@Test
	func `it ends when unplugged with the lid shut`() {
		var policy = OverridePolicy(now: start)
		let unplugged = Readings(isLidClosed: true, powerSource: .battery, thermalState: .nominal)

		#expect(policy.endReason(for: unplugged, now: start) == .onBattery)
	}

	@Test
	func `it ends when the app stops renewing its lease`() {
		var policy = OverridePolicy(now: start)
		let renewal = start + .seconds(50)
		policy.renewLease(now: renewal)

		#expect(policy.endReason(for: readings(lidClosed: true), now: start + .seconds(100)) == nil)
		#expect(
			policy.endReason(for: readings(lidClosed: true), now: renewal + OverridePolicy.leaseDuration)
				== .appUnresponsive,
		)
	}

	private func readings(lidClosed: Bool) -> Readings {
		Readings(isLidClosed: lidClosed, powerSource: .ac, thermalState: .nominal)
	}
}
