/// Names that tie the app, the helper daemon, and its launchd plist together.
public enum HelperService {
	public static let appSigningIdentifier = "com.brzzdev.Beans"
	public static let helperSigningIdentifier = "com.brzzdev.Beans.Helper"
	/// The `MachServices` key in the launchd plist.
	public static let machServiceName = "com.brzzdev.Beans.Helper"
	/// The file name under `Contents/Library/LaunchDaemons` in the app bundle.
	public static let plistName = "com.brzzdev.Beans.Helper.plist"
}
