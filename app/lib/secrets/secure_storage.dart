import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

/// True for the failures trying again can't fix: the saved credentials don't
/// decrypt, the system key they need is gone, or no credentials are left and the
/// key that remains doesn't work. Only the OH channel reports them. Everything
/// else (`secrets_unavailable`, `secrets_io`) may pass.
bool credentialsUnreadable(Object? error) =>
    error is PlatformException &&
    const {'secrets_unreadable', 'secrets_key_missing', 'secrets_key_unusable'}.contains(error.code);

/// True when the process is not entitled to use the keychain at all
/// (`errSecMissingEntitlement` / -34018). Ad-hoc signed simulator builds are
/// stripped of `keychain-access-groups`, so every SecItem call fails.
bool keychainNotEntitled(Object? error) =>
    error is PlatformException &&
    (error.code == '-34018' ||
        (error.message ?? '').contains('Missing entitlement') ||
        (error.message ?? '').contains('没有所需的授权'));

/// Debug-only plain-file fallback for simulator builds without keychain
/// entitlements. Never used in release builds and never on real devices that
/// can reach the keychain.
class _DebugSecretFile {
  static bool _warned = false;

  static Future<File> _file() async {
    final support = await getApplicationSupportDirectory();
    return File('${support.path}/dsh_debug_secrets.json');
  }

  static Future<Map<String, String>> _load() async {
    if (!_warned) {
      _warned = true;
      debugPrint('[secrets] keychain unavailable, using debug file fallback');
    }
    final file = await _file();
    if (!await file.exists()) return {};
    try {
      final decoded = jsonDecode(await file.readAsString());
      return (decoded as Map).map((key, value) => MapEntry('$key', '$value'));
    } on Object {
      return {};
    }
  }

  static Future<void> _save(Map<String, String> values) async {
    final file = await _file();
    await file.writeAsString(jsonEncode(values));
  }

  static Future<String?> read(String key) async => (await _load())[key];

  static Future<void> write(String key, String? value) async {
    final values = await _load();
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
    await _save(values);
  }

  static Future<void> delete(String key) => write(key, null);
}

/// Secret-storage operations and explicit OH credential recovery.
///
/// OH uses the app's HUKS channel. Other platforms and explicit test injections
/// keep the original flutter_secure_storage implementation and options, except
/// that on iOS an item stays on this device instead of following a backup to the
/// next one.
class AppSecureStorage {
  const AppSecureStorage([this._injected]) : _platform = null;

  const AppSecureStorage.forPlatform(String operatingSystem, [this._injected]) : _platform = operatingSystem;

  final FlutterSecureStorage? _injected;
  final String? _platform;
  static const _channel = MethodChannel('dsh/secrets');

  /// Sticky for the process: once a SecItem call reports a missing entitlement,
  /// stay on the debug file fallback instead of retrying the keychain every
  /// read and write.
  static bool _keychainBlocked = false;

  bool get _ohos => _injected == null && (_platform ?? Platform.operatingSystem) == 'ohos';
  FlutterSecureStorage get _fallback =>
      _injected ??
      const FlutterSecureStorage(iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device));

  Future<String?> read({required String key}) async {
    if (!_ohos) {
      if (_debugFallbackActive) return _DebugSecretFile.read(key);
      try {
        return await _fallback.read(key: key);
      } on Object catch (error) {
        if (!_useDebugFallback(error)) rethrow;
        return _DebugSecretFile.read(key);
      }
    }
    final value = await _channel.invokeMethod<Object?>('read', {'key': key});
    if (value == null || value is String) return value as String?;
    throw const FormatException('Invalid secret-storage response');
  }

  Future<void> write({required String key, required String? value}) async {
    if (!_ohos) {
      if (value == null) return delete(key: key);
      if (_debugFallbackActive) return _DebugSecretFile.write(key, value);
      try {
        return await _fallback.write(key: key, value: value);
      } on Object catch (error) {
        if (!_useDebugFallback(error)) rethrow;
        return _DebugSecretFile.write(key, value);
      }
    }
    if (value == null) return delete(key: key);
    await _channel.invokeMethod<void>('write', {'key': key, 'value': value});
  }

  Future<void> delete({required String key}) async {
    if (!_ohos) {
      if (_debugFallbackActive) return _DebugSecretFile.delete(key);
      try {
        return await _fallback.delete(key: key);
      } on Object catch (error) {
        if (!_useDebugFallback(error)) rethrow;
        return _DebugSecretFile.delete(key);
      }
    }
    await _channel.invokeMethod<void>('delete', {'key': key});
  }

  /// Simulator debug builds are ad-hoc signed without `keychain-access-groups`,
  /// so the keychain always fails with -34018. Keep them usable by storing the
  /// same keys in the app sandbox instead; release builds still require the
  /// keychain.
  bool _useDebugFallback(Object error) {
    if (!kDebugMode || _injected != null) return false;
    final isIos = (_platform ?? Platform.operatingSystem) == 'ios';
    if (!isIos || !keychainNotEntitled(error)) return false;
    _keychainBlocked = true;
    return true;
  }

  bool get _debugFallbackActive {
    if (!kDebugMode || _injected != null || !_keychainBlocked) return false;
    return (_platform ?? Platform.operatingSystem) == 'ios';
  }

  /// Call only after the user confirms clearing all locally saved credentials.
  /// Native recovery keeps host configuration and shares the read/write queue.
  Future<void> recover({required bool confirmed}) async {
    if (!_ohos) throw UnsupportedError('Credential recovery is only available on OHOS');
    if (!confirmed) throw ArgumentError.value(confirmed, 'confirmed', 'Explicit confirmation required');
    await _channel.invokeMethod<void>('recover', {'confirmed': true});
  }

  Future<Map<String, String>> readAll() async {
    if (!_ohos) {
      if (_debugFallbackActive) return _DebugSecretFile._load();
      try {
        return await _fallback.readAll();
      } on Object catch (error) {
        if (!_useDebugFallback(error)) rethrow;
        return _DebugSecretFile._load();
      }
    }
    final value = await _channel.invokeMethod<Object?>('readAll');
    if (value is! Map) throw const FormatException('Invalid secret-storage response');
    final result = <String, String>{};
    for (final entry in value.entries) {
      if (entry.key is! String || entry.value is! String) {
        throw const FormatException('Invalid secret-storage response');
      }
      result[entry.key as String] = entry.value as String;
    }
    return result;
  }
}
