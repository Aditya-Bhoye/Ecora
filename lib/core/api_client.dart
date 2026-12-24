import 'dart:math';

import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ApiException implements Exception {
  final String message;
  final int? status;
  ApiException(this.message, [this.status]);
  @override
  String toString() => message;
}

/// The app's backend is Supabase itself: shop logic lives in Postgres functions (supabase/migrations/002_shop_api.sql)
/// and payments in Edge Functions (supabase/functions). Responses keep the JSON shape the models expect.
class ApiClient {
  ApiClient._();
  static final ApiClient instance = ApiClient._();

  SupabaseClient get _db => Supabase.instance.client;

  /// Called when the session is no longer valid (e.g. account deactivated).
  void Function()? onUnauthorized;

  /// Calls a Postgres function: `api.rpc('cart_add', {'p_product_id': id, 'p_qty': 1})`.
  /// Null parameters are dropped so the function's defaults apply.
  Future<dynamic> rpc(String fn, [Map<String, dynamic>? params]) async {
    final clean = <String, dynamic>{};
    params?.forEach((k, v) {
      if (v != null && !(v is String && v.isEmpty)) clean[k] = v;
    });
    try {
      return await _db.rpc(fn, params: clean);
    } on PostgrestException catch (e) {
      throw _friendly(e.message, e.code);
    } on AuthException catch (e) {
      onUnauthorized?.call();
      throw ApiException(e.message, 401);
    } catch (e) {
      throw ApiException(_offline(e));
    }
  }

  /// Calls a Supabase Edge Function with the signed-in user's token.
  Future<dynamic> fn(String name, [Map<String, dynamic>? body]) async {
    try {
      final res = await _db.functions.invoke(name, body: body ?? {});
      return res.data;
    } on FunctionException catch (e) {
      final details = e.details;
      final msg = details is Map && details['message'] != null ? details['message'].toString() : 'Something went wrong (${e.status})';
      throw ApiException(msg, e.status);
    } catch (e) {
      throw ApiException(_offline(e));
    }
  }

  /// Uploads product photos to Storage under the seller's own folder; returns their public URLs.
  Future<List<String>> uploadImages(List<XFile> files) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) throw ApiException('Please sign in', 401);
    final bucket = _db.storage.from('product-images');
    final rnd = Random.secure();
    final urls = <String>[];
    for (final f in files) {
      final ext = f.name.contains('.') ? f.name.split('.').last.toLowerCase() : 'jpg';
      final path = '$uid/${DateTime.now().millisecondsSinceEpoch}-${rnd.nextInt(1 << 32).toRadixString(16)}.$ext';
      try {
        await bucket.uploadBinary(path, await f.readAsBytes(), fileOptions: FileOptions(contentType: f.mimeType ?? 'image/${ext == 'jpg' ? 'jpeg' : ext}'));
      } on StorageException catch (e) {
        throw ApiException(e.statusCode == '403' ? 'Only sellers can upload product photos' : 'Upload failed: ${e.message}');
      }
      urls.add(bucket.getPublicUrl(path));
    }
    return urls;
  }

  ApiException _friendly(String message, String? code) {
    if (message.contains('permission denied for function') || message == 'Please sign in') {
      return ApiException('Please sign in to continue', 401);
    }
    if (message.contains('deactivated')) onUnauthorized?.call();
    // Postgres errors raised by our functions are already user-facing sentences
    return ApiException(message, code == '42501' ? 403 : 400);
  }

  String _offline(Object e) {
    final s = e.toString();
    if (s.contains('SocketException') || s.contains('ClientException') || s.contains('Failed host lookup')) {
      return 'No internet connection. Check your network and try again.';
    }
    return s.replaceFirst('Exception: ', '');
  }
}

final api = ApiClient.instance;
