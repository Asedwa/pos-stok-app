/// Immutable authenticated user summary used across the application.
class AuthUser {
  const AuthUser({
    required this.uid,
    required this.email,
  });

  final String uid;
  final String email;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AuthUser && other.uid == uid && other.email == email;
  }

  @override
  int get hashCode => Object.hash(uid, email);
}

/// Abstract authentication repository contract for business user sessions.
abstract class AuthRepository {
  Stream<AuthUser?> authStateChanges();
  Future<AuthUser> signIn(String email, String password);
  Future<AuthUser> register(String email, String password);
  Future<void> signOut();
}
