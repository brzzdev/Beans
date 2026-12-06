import IOKit

/// Properties of `IOPMrootDomain`, the kernel's power management root.
public enum RootDomain {
	/// `nil` when the property is missing or the root domain can't be read.
	public static func boolProperty(_ key: String) -> Bool? {
		let rootDomain = IOServiceGetMatchingService(
			kIOMainPortDefault,
			IOServiceMatching("IOPMrootDomain"),
		)
		defer { IOObjectRelease(rootDomain) }
		return IORegistryEntryCreateCFProperty(rootDomain, key as CFString, kCFAllocatorDefault, 0)?
			.takeRetainedValue() as? Bool
	}
}
