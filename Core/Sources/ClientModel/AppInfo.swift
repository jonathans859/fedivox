/// Facts about the app that more than one place needs.
///
/// Every user-facing mention of the app's name goes through `displayName`, never
/// a literal, so the name lives in one Swift file (plus the bundle settings in
/// project.yml).
public enum AppInfo {
	/// The app's public name, shown in the UI.
	public static let displayName = "Fedivox"
}
