typedef OAuthUrlLauncher = Future<bool> Function(Uri uri);

final class OAuthCallbackException implements Exception {
  const OAuthCallbackException(
    this.message, {
    this.cancelled = false,
    this.detached = false,
  });

  final String message;
  final bool cancelled;

  /// True when an Android OEM browser handed the Custom Tab off to its own
  /// separate task immediately; the user is still authorizing in that browser
  /// and the loopback listener must remain open.
  final bool detached;

  @override
  String toString() => message;
}

abstract interface class OAuthCallback {
  Uri get redirectUri;

  Future<Uri> authorize(
    Uri authorizationUrl,
    Duration timeout,
    OAuthUrlLauncher launchAuthorizationUrl,
  );

  Future<Uri> waitForCallback(Duration timeout);

  Future<void> close();
}

typedef OAuthCallbackFactory =
    Future<OAuthCallback> Function(
      Uri authorizationServer, {
      String? expectedState,
      Uri? loopbackRedirect,
    });
