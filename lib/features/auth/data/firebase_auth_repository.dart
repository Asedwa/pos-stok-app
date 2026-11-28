import 'package:firebase_auth/firebase_auth.dart';
import 'package:pos_stok_app/features/auth/domain/auth_repository.dart';

/// [AuthRepository] implementation backed by [FirebaseAuth].
class FirebaseAuthRepository implements AuthRepository {
  FirebaseAuthRepository({this._auth});

  final FirebaseAuth? _auth;

  FirebaseAuth get _firebaseAuth => _auth ?? FirebaseAuth.instance;

  AuthUser _mapUser(User user) {
    return AuthUser(
      uid: user.uid,
      email: user.email ?? '',
    );
  }

  @override
  Stream<AuthUser?> authStateChanges() {
    return _firebaseAuth.authStateChanges().map(
          (user) => user == null ? null : _mapUser(user),
        );
  }

  @override
  Future<AuthUser> signIn(String email, String password) async {
    final credential = await _firebaseAuth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    final user = credential.user;
    if (user == null) {
      throw FirebaseAuthException(
        code: 'null-user',
        message: 'Kullanıcı oturumu açılamadı.',
      );
    }
    return _mapUser(user);
  }

  @override
  Future<AuthUser> register(String email, String password) async {
    final credential = await _firebaseAuth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    final user = credential.user;
    if (user == null) {
      throw FirebaseAuthException(
        code: 'null-user',
        message: 'Kullanıcı hesabı oluşturulamadı.',
      );
    }
    return _mapUser(user);
  }

  @override
  Future<void> signOut() {
    return _firebaseAuth.signOut();
  }
}
