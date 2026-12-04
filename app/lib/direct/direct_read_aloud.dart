// 直连模式的"朗读回复"：Chat 里每条回复下面的喇叭按钮都用它。
// 和引擎模式下的 read_aloud 不同，这里不读引擎的语音设置，而是：
//  - 取直连语音设置里的音色（direct.realtime.ttsVoice）
//  - 用当前供应商的 API Key 调豆包 TTS，拿到 24kHz PCM
//  - 交给同一个原生音频通道播放（一次只读一条，再点即停）
// 网络 TTS 不通时自动降级到手机自带语音（离线也能出声），保证"点了有声音"。

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  /// 豆包 TTS 刚失败过：接下来几条直接走系统语音，
  /// 不然每条都要先等一次网络超时，用户体感就是"点了好久才出声"。
  static DateTime? _ttsDownUntil;

  static bool get _ttsCoolingDown => _ttsDownUntil?.isAfter(DateTime.now()) ?? false;

  @override
  ReadAloudState build() {
    ref.onDispose(() {
      _finish?.cancel();
      unawaited(ref.read(speechAudioProvider).stop());
      unawaited(ref.read(speechAudioProvider).stopSystem());
    });
    return const ReadAloudState();
  }

  /// 读 [markdown]（回复 [messageId]）；正在读同一条时停下。
  Future<void> toggle(
    String messageId,
    String markdown, {
    void Function(Object error)? onError,
  }) async {
    final reading = state.id;
    stop();
    if (reading == messageId) return;
    final text = speakable(markdown);
    if (text.isEmpty) return;
    final run = ++_run;
    state = ReadAloudState(id: messageId, phase: ReadAloudPhase.loading);
    Object? failure;
    try {
      if (_ttsCoolingDown) throw StateError('tts cooling down');
      final settings = ref.read(directRealtimeSettingsProvider);
      final provider = ref.read(directActiveProviderProvider);
      if (provider == null || provider.apiKey.isEmpty) throw StateError('no provider');
      // 有火山 AppId + AccessKey 就直连官方 TTS（实测可用）；否则退回如意网关。
      final useVolc = settings.appId.trim().isNotEmpty && settings.token.trim().isNotEmpty;
      final model = settings.ttsModel.trim().isEmpty ? directTtsModelDefault : settings.ttsModel.trim();
      final voice = settings.ttsVoice.trim().isEmpty ? directTtsVoiceDefault : settings.ttsVoice.trim();
      final client = ref.read(directTtsClientProvider);
      Future<Uint8List> synth(String speaker) => client.synthesize(
        baseUrl: useVolc ? directTtsVolcBase : settings.voiceBaseUrl,
        apiKey: useVolc ? settings.token.trim() : provider.apiKey,
        appId: useVolc ? settings.appId.trim() : '',
        model: model,
        voice: speaker,
        text: text,
      );
      var bytes = await synth(voice);
      // 音色不在这个 AppId 的授权列表时服务端会回 `code:0, data:null`，
      // 看着成功其实没声音：换默认音色再合成一次。
      if (bytes.isEmpty && voice != directTtsVoiceDefault) {
        debugPrint('[read-aloud] voice $voice returned no audio, retry default');
        bytes = await synth(directTtsVoiceDefault);
      }
      if (run != _run || !ref.mounted) return;
      if (bytes.isEmpty) throw StateError('empty audio');
      final audio = ref.read(speechAudioProvider);
      if (!await audio.open(_readAloudId, rate: 24000)) throw StateError('audio unavailable');
      if (run != _run || !ref.mounted) return;
      final queued = await audio.write(_readAloudId, bytes);
      if (queued < 0) throw StateError('write rejected');
      await audio.end(_readAloudId);
      if (run != _run || !ref.mounted) return;
      _playing(run, bytes.lengthInBytes ~/ 48 + 400);
      await _record('ok pcm=${bytes.lengthInBytes} model=${settings.ttsModel} base=${settings.voiceBaseUrl}');
      return;
    } on Object catch (e) {
      failure = e;
      _ttsDownUntil = DateTime.now().add(const Duration(minutes: 3));
      debugPrint('[read-aloud] tts failed: $e');
    }
    if (run != _run || !ref.mounted) return;
    // 网络 TTS 不通（没网、Key 失效、资源没开）：用手机自带语音念，先保证有声。
    final audio = ref.read(speechAudioProvider);
    final fallback = await audio.speakSystem(text);
    if (run != _run || !ref.mounted) return;
    await _record('fallback system=$fallback error=$failure');
    if (!fallback) {
      state = const ReadAloudState();
      onError?.call(failure);
      return;
    }
    // 中文约 4 字/秒，加上起播与停顿时延。
    _playing(run, text.runes.length * 250 + 1200);
  }

  void _playing(int run, int ms) {
    state = ReadAloudState(id: state.id, phase: ReadAloudPhase.playing);
    _finish?.cancel();
    _finish = Timer(Duration(milliseconds: ms), () {
      if (_run == run && ref.mounted) state = const ReadAloudState();
    });
  }

  void stop() {
    _run++;
    _finish?.cancel();
    _finish = null;
    if (state.id != null) {
      unawaited(ref.read(speechAudioProvider).stop());
      unawaited(ref.read(speechAudioProvider).stopSystem());
    }
    if (state.id != null) state = const ReadAloudState();
  }

  /// 最近一次朗读的结果落在 prefs（direct.readAloud.last），排查"没声音"用。
  Future<void> _record(String message) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('direct.readAloud.last', message);
    } on Object {
      // 诊断不影响朗读。
    }
  }
}

final directReadAloudProvider = NotifierProvider<DirectReadAloudController, ReadAloudState>(
  DirectReadAloudController.new,
);

/// 给气泡用的便捷封装：根据 id 返回当前阶段。
ReadAloudPhase directReadAloudPhaseOf(ReadAloudState s, String id) => s.phaseOf(id);
