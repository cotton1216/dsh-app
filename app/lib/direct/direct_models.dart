// 直连模式的模型供应商配置：完全在 App 侧，不经过任何 dsh 引擎。
// 非敏感字段（名称 / baseUrl / 协议 / 模型列表）存 SharedPreferences；
// apiKey 只进 AppSecureStorage（iOS 模拟器 keychain 不可用时自动回退到沙箱调试文件）。

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../secrets/secure_storage.dart';

/// 首版只支持 OpenAI 兼容协议（覆盖 DeepSeek / 豆包 / 硅基 / OneAPI 等）；
/// 后续可扩 anthropic / gemini，在 [direct_chat.dart] 的分发处加分支。
enum DirectProtocol { openaiCompatible }

/// 一个用户自配的模型供应商。[apiKey] 只在内存持有，落盘时走安全存储。
/// [imageModel] 为可选的图像模型（如 gpt-image-1）：配置后可在对话中直接出图。
class DirectProvider {
  const DirectProvider({
    required this.id,
    required this.displayName,
    required this.baseUrl,
    required this.apiKey,
    required this.protocol,
    required this.models,
    this.imageModel = '',
  });

  final String id;
  final String displayName;
  final String baseUrl;
  final String apiKey;
  final DirectProtocol protocol;
  final List<String> models;
  final String imageModel;

  DirectProvider copyWith({
    String? displayName,
    String? baseUrl,
    String? apiKey,
    DirectProtocol? protocol,
    List<String>? models,
    String? imageModel,
  }) =>
      DirectProvider(
        id: id,
        displayName: displayName ?? this.displayName,
        baseUrl: baseUrl ?? this.baseUrl,
        apiKey: apiKey ?? this.apiKey,
        protocol: protocol ?? this.protocol,
        models: models ?? this.models,
        imageModel: imageModel ?? this.imageModel,
      );

  /// 不含 apiKey：可写入 SharedPreferences 的明文 JSON。
  Map<String, Object?> toJson() => {
        'id': id,
        'displayName': displayName,
        'baseUrl': baseUrl,
        'protocol': protocol.name,
        'models': models,
        'imageModel': imageModel,
      };

  factory DirectProvider.fromJson(Map<String, Object?> json, {required String apiKey}) => DirectProvider(
        id: json['id'] as String,
        displayName: json['displayName'] as String? ?? '',
        baseUrl: json['baseUrl'] as String? ?? '',
        apiKey: apiKey,
        protocol: DirectProtocol.values.asNameMap()[json['protocol'] as String?] ?? DirectProtocol.openaiCompatible,
        models: (json['models'] as List?)?.whereType<String>().toList() ?? const [],
        imageModel: json['imageModel'] as String? ?? '',
      );
}

/// 直连供应商列表 + 当前激活 id 的聚合状态。
typedef DirectProvidersState = ({List<DirectProvider> providers, String? activeId});

class DirectProvidersNotifier extends Notifier<DirectProvidersState> {
  static const _prefsKey = 'direct.providers.v1';
  static const _activeKey = 'direct.activeProviderId.v1';
  static const _keyPrefix = 'direct.apikey.';

  final AppSecureStorage _secrets = const AppSecureStorage();

  /// 初始持久化加载完成信号。所有写操作先 await 它，避免 build() 里
  /// 发射后不管的 _load() 读旧磁盘状态后覆盖刚发生的内存变更。
  final Completer<void> _ready = Completer<void>();

  @override
  DirectProvidersState build() {
    unawaited(_load());
    return (providers: const [], activeId: null);
  }

  /// 等待持久化初始加载完成（主要供测试与显式刷新使用）。
  Future<void> load() async {
    await _load();
  }

  DirectProvider? get active {
    final id = state.activeId;
    if (id == null) return null;
    for (final p in state.providers) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final activeId = prefs.getString(_activeKey);
      final list = <DirectProvider>[];
      final raw = prefs.getString(_prefsKey);
      if (raw != null) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is List) {
            for (final item in decoded) {
              if (item is! Map) continue;
              final id = item['id'];
              if (id is! String) continue;
              String apiKey = '';
              try {
                apiKey = await _secrets.read(key: '$_keyPrefix$id') ?? '';
              } on Object {
                // 安全存储不可用时以空 key 继续，配置仍可见可编辑。
              }
              list.add(DirectProvider.fromJson(Map<String, Object?>.from(item), apiKey: apiKey));
            }
          }
        } on Object {
          // 单条配置损坏时忽略该条，不影响其余供应商。
        }
      }
      state = (providers: List.unmodifiable(list), activeId: list.any((p) => p.id == activeId) ? activeId : (list.isNotEmpty ? list.first.id : null));
    } on Object {
      // 读取失败保持空状态，用户可重新配置。
    } finally {
      if (!_ready.isCompleted) _ready.complete();
    }
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(state.providers.map((p) => p.toJson()).toList()));
    if (state.activeId case final active?) {
      await prefs.setString(_activeKey, active);
    } else {
      await prefs.remove(_activeKey);
    }
  }

  /// 新增或更新供应商（按 id 匹配）；首次添加自动设为激活。
  Future<void> upsert(DirectProvider provider) async {
    await _ready.future;
    final exists = state.providers.any((p) => p.id == provider.id);
    final next = exists
        ? state.providers.map((p) => p.id == provider.id ? provider : p).toList()
        : [...state.providers, provider];
    // apiKey 单独写安全存储（即便为空字符串也写，覆盖旧值）。
    await _secrets.write(key: '$_keyPrefix${provider.id}', value: provider.apiKey);
    state = (
      providers: List.unmodifiable(next),
      activeId: state.activeId ?? (exists ? state.activeId : provider.id),
    );
    await _persist();
  }

  Future<void> remove(String id) async {
    await _ready.future;
    final next = state.providers.where((p) => p.id != id).toList();
    await _secrets.delete(key: '$_keyPrefix$id');
    state = (
      providers: List.unmodifiable(next),
      activeId: state.activeId == id ? (next.isNotEmpty ? next.first.id : null) : state.activeId,
    );
    await _persist();
  }

  Future<void> setActive(String id) async {
    await _ready.future;
    if (!state.providers.any((p) => p.id == id)) return;
    state = (providers: state.providers, activeId: id);
    await _persist();
  }
}

final directProvidersProvider = NotifierProvider<DirectProvidersNotifier, DirectProvidersState>(DirectProvidersNotifier.new);

/// 当前激活的供应商（无则 null）。
///
/// 注意：必须 watch [directProvidersProvider] 的 state（而非 .notifier），
/// 否则 _load 异步更新 state 后不会重建，active 会卡在初始 null。
final directActiveProviderProvider = Provider<DirectProvider?>((ref) {
  final state = ref.watch(directProvidersProvider);
  final id = state.activeId;
  if (id == null) return null;
  for (final p in state.providers) {
    if (p.id == id) return p;
  }
  return null;
});
