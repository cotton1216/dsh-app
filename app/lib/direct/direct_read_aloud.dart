// 直连模式的"朗读回复"：Chat 里每条回复下面的喇叭按钮都用它。
// 和引擎模式下的 read_aloud 不同，这里不读引擎的语音设置，而是：
//  - 取直连语音设置里的音色（direct.realtime.ttsVoice）
//  - 用当前供应商的 API Key 调豆包 TTS，拿到 24kHz PCM
//  - 交给同一个原生音频通道播放（一次只读一条，再点即停）

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../speech/read_aloud.dart' show ReadAloudPhase, ReadAloudState;
import '../speech/speech_audio.dart';
import '../speech/speech_out.dart';
import 'direct_models.dart';
import 'direct_tts.dart';
import 'direct_voice_settings.dart';

/// 朗读用的音频 id：固定值，后一条会顶掉前一条。
const _readAloudId = 'direct-read-aloud';

class DirectReadAloudController extends Notifier<ReadAloudState> {
  int _run = 0;
  Timer? _finish;

  @override
  ReadAloudState build() {
    ref.onDispose(() {
      _finish?.cancel();
      unawaited(ref.read(speechAudioProvider).stop());
    });
    return const ReadAloudState();
  }

  /// 读 [markdown]（回复 [messageId]）；正在读同一条时停下。
  Future<void> toggle(String messageId, String markdown, {void Function(Object error)? onError}) async {
    final reading = state.id;
    stop();
    if (reading == messageId) return;
    final text = speakable(markdown);
    if (text.isEmpty) return;
    final run = ++_run;
    state = ReadAloudState(id: messageId, phase: ReadAloudPhase.loading);
    try {
      final settings = ref.read(directRealtimeSettingsProvider);
      final provider = ref.read(directActiveProviderProvider);
      if (provider == null || provider.apiKey.isEmpty) {
        throw StateError('no provider');
      }
      final bytes = await ref
          .read(directTtsClientProvider)
          .synthesize(
            baseUrl: settings.voiceBaseUrl,
            apiKey: provider.apiKey,
            model: settings.ttsModel.trim().isEmpty ? directTtsModelDefault : settings.ttsModel.trim(),
            voice: settings.ttsVoice.trim().isEmpty ? directTtsVoiceDefault : settings.ttsVoice.trim(),
            text: text,
          );
      if (run != _run || !ref.mounted) return;
      if (bytes.isEmpty) throw StateError('empty audio');
      final audio = ref.read(speechAudioProvider);
      if (!await audio.open(_readAloudId, rate: 24000)) throw StateError('audio unavailable');
      if (run != _run || !ref.mounted) return;
      await audio.write(_readAloudId, bytes);
      await audio.end(_readAloudId);
      if (run != _run || !ref.mounted) return;
      state = ReadAloudState(id: messageId, phase: ReadAloudPhase.playing);
      // 原生通道不回播放完成事件，按 24kHz/16bit 单声道估个时长来复位。
      _finish?.cancel();
      final ms = bytes.lengthInBytes ~/ 48 + 400;
      _finish = Timer(Duration(milliseconds: ms), () {
        if (_run == run && ref.mounted) state = const ReadAloudState();
      });
    } on Object catch (e) {
      if (run != _run || !ref.mounted) return;
      state = const ReadAloudState();
      onError?.call(e);
    }
  }

  void stop() {
    _run++;
    _finish?.cancel();
    _finish = null;
    if (state.id != null) unawaited(ref.read(speechAudioProvider).stop());
    if (state.id != null) state = const ReadAloudState();
  }
}

final directReadAloudProvider = NotifierProvider<DirectReadAloudController, ReadAloudState>(
  DirectReadAloudController.new,
);

/// 给气泡用的便捷封装：根据 id 返回当前阶段。
ReadAloudPhase directReadAloudPhaseOf(ReadAloudState s, String id) => s.phaseOf(id);
