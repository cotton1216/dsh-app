// 如意账号在「直连模式」里的落脚点：登录拿到的 Key 与模型目录直接写成一份
// 本地供应商，存在 App 自己的 SharedPreferences / 安全存储里。
//
// 这样在没有本机 dsh 引擎、也没连远程主机时，登录完就能选模型聊天，
// 不用等任何主机。

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../remote/iam/iam_auth.dart';
import '../l10n/l10n.dart';
import '../remote/iam/ruyi_voice_auto_config.dart';
import 'direct_models.dart';
import 'direct_voice_settings.dart';

/// 如意账号这份供应商的固定 id：登录会覆盖它，刷新也按它找。
const directRuyiProviderId = 'ruyi-account';

/// 这台手机成功登录过一次如意账号（重装或清数据后才消失）。
const _signedInKey = 'ruyi_account_signed_in';

/// 这份供应商在直连页里显示的名字（与引擎侧同一套文案）。
String get ruyiProviderName => appL10n.iamProviderName;

/// 直连供应商里认领如意账号：按固定 id 认。
DirectProvider? directRuyiProviderOf(DirectProvidersState state) {
  for (final provider in state.providers) {
    if (provider.id == directRuyiProviderId) return provider;
  }
  return null;
}

/// 登录产物写进直连供应商；[models] 是聊天模型的 id 列表。
///
/// 已有配置时保留用户改过的显示名，只更新 Key 与模型清单。
Future<DirectProvider> saveDirectRuyiProvider(
  Ref ref, {
  required String apiKey,
  required List<String> models,
  String? accountName,
}) async {
  final notifier = ref.read(directProvidersProvider.notifier);
  await notifier.load();
  final existing = directRuyiProviderOf(ref.read(directProvidersProvider));
  final provider = DirectProvider(
    id: directRuyiProviderId,
    displayName: existing?.displayName.isNotEmpty == true ? existing!.displayName : (accountName ?? ruyiProviderName),
    baseUrl: iamApiBase,
    apiKey: apiKey,
    protocol: existing?.protocol ?? DirectProtocol.openaiCompatible,
    models: models,
    imageModel: existing?.imageModel ?? '',
  );
  await notifier.upsert(provider);
  // 第一个供应商顺带成为激活项，直连页打开就能直接聊。
  if (ref.read(directProvidersProvider).activeId == null) await notifier.setActive(provider.id);
  await markRuyiSignedInBefore();
  return provider;
}

/// 只刷新模型清单，不动 Key（静默同步用）。
Future<DirectProvider?> updateDirectRuyiModels(Ref ref, List<String> models) async {
  final notifier = ref.read(directProvidersProvider.notifier);
  await notifier.load();
  final existing = directRuyiProviderOf(ref.read(directProvidersProvider));
  if (existing == null) return null;
  final next = existing.copyWith(models: models);
  await notifier.upsert(next);
  return next;
}

Future<void> markRuyiSignedInBefore() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_signedInKey, true);
  } catch (error) {
    debugPrint('[ruyi-direct] signed-in mark failed: $error');
  }
}

Future<bool> ruyiSignedInBefore() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_signedInKey) ?? false;
  } catch (_) {
    return false;
  }
}

/// 登录产物（账号 + Key + 模型）落本地，返回写好的供应商。
Future<DirectProvider> importRuyiSignIn(Ref ref, IamSignIn result) {
  return saveDirectRuyiProvider(
    ref,
    apiKey: result.key.value,
    models: [for (final model in result.models) model.id],
    accountName: result.account.label,
  );
}

/// 语音模型名（`tts` / `asr`）记在本地，并且直接填进直连语音配置：
/// 合成与识别都走如意网关的 Volc 路径，Key 就是账号的推理 Key。
Future<void> rememberRuyiVoiceModels(Ref ref, List<IamVoiceModel> models, {String key = ''}) async {
  if (models.isEmpty) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'direct.ruyi.voiceModels.v1',
      jsonEncode([
        for (final model in models) {'id': model.id, 'kind': model.kind, 'name': model.name},
      ]),
    );
  } catch (error) {
    debugPrint('[ruyi-direct] voice models not saved: $error');
  }

  final tts = models.where((m) => m.kind == 'tts').firstOrNull;
  final asr = models.where((m) => m.kind == 'asr').firstOrNull;
  if (tts == null && asr == null) return;
  try {
    final notifier = ref.read(directRealtimeSettingsProvider.notifier);
    await notifier.ready();
    final current = ref.read(directRealtimeSettingsProvider);
    // 用户自己填过的值不覆盖，只把空着的补齐。
    await notifier.update(
      current.copyWith(
        voiceBase: current.voiceBase.trim().isEmpty ? ruyiVolcVoiceBase : current.voiceBase,
        endpoint: current.endpoint.trim().isEmpty ? directRealtimeEndpointDefault : current.endpoint,
        model: current.model.trim().isEmpty ? directRealtimeModelDefault : current.model,
        ttsModel: current.ttsModel.trim().isEmpty ? (tts?.id ?? '') : current.ttsModel,
        ttsVoice: current.ttsVoice.trim().isEmpty ? ruyiVoiceDefault : current.ttsVoice,
        asrModel: current.asrModel.trim().isEmpty ? (asr?.id ?? '') : current.asrModel,
        token: current.token.trim().isEmpty && key.trim().isNotEmpty ? key.trim() : current.token,
      ),
    );
  } catch (error) {
    debugPrint('[ruyi-direct] voice config not applied: $error');
  }
}

/// 老安装补齐：如意账号早前登录过，语音目录只在本地 JSON 里，没进语音配置。
/// 用当前供应商的 Key 把空着的项补上，已经在用的值不动。
Future<void> applyStoredRuyiVoice(Ref ref) async {
  final provider = directRuyiProviderOf(ref.read(directProvidersProvider));
  if (provider == null || provider.apiKey.trim().isEmpty) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('direct.ruyi.voiceModels.v1');
    if (raw == null || raw.isEmpty) return;
    final decoded = jsonDecode(raw);
    if (decoded is! List) return;
    final models = <IamVoiceModel>[
      for (final item in decoded)
        if (item is Map && item['id'] is String && item['kind'] is String)
          IamVoiceModel(id: '${item['id']}', kind: '${item['kind']}', name: item['name'] as String?),
    ];
    await rememberRuyiVoiceModels(ref, models, key: provider.apiKey);
  } catch (error) {
    debugPrint('[ruyi-direct] stored voice not applied: $error');
  }
}

/// 进入直连页时跑一次补齐（见 [applyStoredRuyiVoice]）。
final ruyiVoiceBootstrapProvider = FutureProvider<void>((ref) => applyStoredRuyiVoice(ref));
