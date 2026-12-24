import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../core/api_client.dart';
import '../core/config.dart';
import '../models/models.dart';

/// Google sign-in through Supabase Auth. The Supabase session's access token is what the
/// API client sends; [user] is the Ecora profile (role, addresses...) loaded from the API.
class AuthProvider extends ChangeNotifier {
  static const _profileKey = 'profile_v1';
  final _auth = sb.Supabase.instance.client.auth;
  final _google = GoogleSignIn.instance;
  StreamSubscription<sb.AuthState>? _sub;
  bool _googleReady = false;

  User? user;
  bool loading = true;

  bool get loggedIn => user != null;
  bool get isSeller => user?.isSeller ?? false;
  bool get isAdmin => user?.isAdmin ?? false;

  AuthProvider() {
    api.onUnauthorized = () {
      if (user != null) logout();
    };
  }

  /// Restores a saved session on app launch and follows sign-outs from elsewhere.
  /// Without internet the last loaded profile is used, so opening the app offline does not sign the user out.
  Future<void> init() async {
    _sub = _auth.onAuthStateChange.listen((state) {
      if (state.event == sb.AuthChangeEvent.signedOut && user != null) {
        user = null;
        notifyListeners();
      }
    });
    try {
      if (_auth.currentSession != null) await _loadProfile();
    } on ApiException catch (e) {
      // No status: the server was not reached (offline, timeout). Anything else means the account was refused.
      final cached = e.status == null ? await _cachedProfile() : null;
      if (cached != null) {
        user = cached;
      } else {
        await _auth.signOut().catchError((_) {});
      }
    } catch (_) {
      await _auth.signOut().catchError((_) {});
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// Returns null if the user closed the Google account picker.
  Future<User?> signInWithGoogle() async {
    if (!_googleReady) {
      await _google.initialize(serverClientId: googleWebClientId);
      _googleReady = true;
    }

    final GoogleSignInAccount account;
    try {
      account = await _google.authenticate();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return null;
      throw ApiException('Google sign-in failed: ${e.description ?? e.code.name}');
    }

    final idToken = account.authentication.idToken;
    if (idToken == null) throw ApiException('Google did not return an ID token. Check GOOGLE_WEB_CLIENT_ID.');

    try {
      await _auth.signInWithIdToken(provider: sb.OAuthProvider.google, idToken: idToken);
      await _loadProfile();
    } on sb.AuthException catch (e) {
      await _google.signOut();
      throw ApiException(e.message);
    } catch (e) {
      await logout();
      rethrow;
    }
    notifyListeners();
    return user;
  }

  /// Turns the current buyer into a seller.
  Future<User> becomeSeller({required String storeName, String? phone}) async {
    final data = await api.rpc('become_seller', {'p_store_name': storeName, 'p_phone': phone});
    user = User.fromJson(data['user']);
    notifyListeners();
    return user!;
  }

  Future<void> refresh() async {
    if (user == null) return;
    await _loadProfile();
    notifyListeners();
  }

  void setAddresses(List<Address> addresses) {
    user = user?.copyWith(addresses: addresses);
    notifyListeners();
  }

  Future<void> logout() async {
    user = null;
    notifyListeners();
    SharedPreferences.getInstance().then((prefs) => prefs.remove(_profileKey)).catchError((_) => false);
    await _auth.signOut().catchError((_) {});
    if (_googleReady) await _google.signOut().catchError((_) {});
  }

  Future<void> _loadProfile() async {
    final data = await api.rpc('me');
    user = User.fromJson(data['user']);
    final raw = jsonEncode(data['user']);
    SharedPreferences.getInstance().then((prefs) => prefs.setString(_profileKey, raw)).catchError((_) => false);
  }

  /// The profile saved by the last successful load, if it belongs to the signed-in account.
  Future<User?> _cachedProfile() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_profileKey);
      if (raw == null) return null;
      final cached = User.fromJson(jsonDecode(raw));
      return cached.id == _auth.currentUser?.id ? cached : null;
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
