/// Whether there is a signed-in user (AuthContext.jsx AUTH_STATUS).
enum SessionStatus {
  /// Start-up has not decided yet (tokens stored without a saved profile);
  /// the launch refresh decides.
  initializing,
  signedOut,
  signedIn,
}
