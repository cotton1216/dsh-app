// 登录如意账号后，把网关的语音目录接进“朗读 / 她的声音”。
//
// 网关把语音模型单独放在 `/v1/models?type=voice`，且不在文本模型目录里。
// 这里只自动选第一枚 TTS 模型，并沿用账号的推理 Key；ASR 目录留给语音输入
// 后续使用（iOS 的语音输入目前走系统听写，不能强行切到云端）。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../companion/companion_voice_source.dart';
import '../../speech/speech_settings.dart';
import 'iam_auth.dart';

/// 如意网关的 Volc 语音 API 根；与 iamApiBase 同站，但不在 OpenAI 兼容路径下。
const ruyiVolcVoiceBase = '$aiServerOrigin/v1/volc/api/v3';

/// 默认音色。TTS 2.0 的通用女声；用户可在语音页改成别的音色。
const ruyiVoiceDefault = 'zh_female_tianmeixiaoyuan_uranus_bigtts';

class RuyiVoiceAutoConfig {
  const RuyiVoiceAutoConfig(this.ref);

  final Ref ref;

  Future<void> apply({required String key, required List<IamVoiceModel> models}) async {
    final tts = models.where((m) => m.kind == 'tts').firstOrNull;
    if (tts == null || key.trim().isEmpty) return;

    final settings = ref.read(speechVoiceSettingsProvider.notifier);
    final current = await settings.ready();
    // 用户已经主动选了 OpenAI、自定义、预置服务或手机自带，就不要覆盖。
    if (current.source != CompanionVoiceSource.deepseek && current.source != CompanionVoiceSource.ruyi) return;

    await settings.update(
      current.copyWith(
        source: CompanionVoiceSource.ruyi,
        openaiBase: ruyiVolcVoiceBase,
        openaiKey: key.trim(),
        openaiModel: tts.id,
        openaiVoice: current.source == CompanionVoiceSource.ruyi && current.openaiVoice.trim().isNotEmpty
            ? current.openaiVoice.trim()
            : ruyiVoiceDefault,
      ),
    );
  }
}

final ruyiVoiceAutoConfigProvider = Provider<RuyiVoiceAutoConfig>(RuyiVoiceAutoConfig.new);
