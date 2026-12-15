/// Build-time configuration for the Admin Portal (`--dart-define=...`).
/// Nothing here is a secret; there are no credentials in this app.
class AdminConfig {
  AdminConfig._();

  /// Defaults to TRUE: the Admin Portal talks to the local Firebase Emulator
  /// Suite unless explicitly told otherwise.
  static const bool useEmulator = bool.fromEnvironment(
    'USE_FIREBASE_EMULATOR',
    defaultValue: true,
  );

  static const String emulatorHost = String.fromEnvironment(
    'FIREBASE_EMULATOR_HOST',
    defaultValue: '127.0.0.1',
  );

  static const int authEmulatorPort = int.fromEnvironment(
    'FIREBASE_AUTH_EMULATOR_PORT',
    defaultValue: 9099,
  );

  /// Turning the emulator off additionally requires this explicit opt-in, so a
  /// stray flag cannot point the portal at a real Firebase project.
  static const bool allowRealFirebase = bool.fromEnvironment(
    'ADMIN_ALLOW_REAL_FIREBASE',
    defaultValue: false,
  );

  /// Base URL of the Cloud Functions admin API (e.g. the Functions emulator:
  /// http://127.0.0.1:5001/demo-krishi-karobar/asia-south1). Empty = the portal
  /// uses the client-side claim check only.
  static const String apiBaseUrl = String.fromEnvironment('ADMIN_API_BASE_URL');

  static bool get startupAllowed => useEmulator || allowRealFirebase;
}
