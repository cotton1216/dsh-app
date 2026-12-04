// 直连模式的实时通话页：沿用通话页的玻璃光球与按键，背后是豆包实时语音。
//
// 与引擎通话页的区别只在声音从哪来：这里不跑识别 / 朗读话轮，而是把麦克风
// 连续帧直接送给 [DirectRealtimeCall]，再把接口回来的声音边收边播。
// 因此没有「听见→识别→回答→朗读」的四段，只有接通、听、说三种状态。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../direct/direct_realtime_call.dart';
import '../../direct/direct_voice_settings.dart';
import '../../l10n/l10n.dart';
import '../../speech/call/voice_call.dart' show CallPhase;
import '../../speech/speech_audio.dart';
import '../speech/call/call_parts.dart';
import '../speech/call/call_visuals.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'direct_voice_settings_page.dart';

class DirectCallPage extends ConsumerStatefulWidget {
  const DirectCallPage({super.key});

  @override
  ConsumerState<DirectCallPage> createState() => _DirectCallPageState();
}

class _DirectCallPageState extends ConsumerState<DirectCallPage> with WidgetsBindingObserver {
  late final DirectRealtimeCall _call;
  final _scene = CallScene();
  Timer? _leave;
  bool _pressed = false;
  bool _still = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _call = DirectRealtimeCall(audio: ref.read(speechAudioProvider))..addListener(_changed);
    // 首帧之后再开：先等配置从磁盘读完，别把「还没读完」当成未配置。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_boot());
    });
  }

  Future<void> _boot() async {
    await ref.read(directRealtimeSettingsProvider.notifier).ready();
    if (!mounted) return;
    await _call.start(ref.read(directRealtimeSettingsProvider));
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    // 只有用户主动挂断才自动回去；失败/没权限时留在页面上把原因说清楚。
    if (_call.phase == CallPhase.ended && _call.ended == DirectCallEnd.hungUp) {
      _leave ??= Timer(const Duration(milliseconds: 1600), () {
        if (mounted) Navigator.of(context).maybePop();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      unawaited(_call.hangUp());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _leave?.cancel();
    _call
      ..removeListener(_changed)
      ..dispose();
    _scene.dispose();
    super.dispose();
  }

  void _tick(double seconds) {
    _scene.tick(
      seconds,
      phase: _call.phase,
      mic: _call.micLevel,
      voice: _call.voiceLevel,
      isMuted: _call.muted,
      still: _still,
    );
  }

  (String, bool) _status(L10n l10n) {
    if (_call.reconnecting) return (l10n.directCallReconnecting, true);
    if (_call.phase == CallPhase.ended) {
      return (
        switch (_call.ended) {
          DirectCallEnd.notConfigured => l10n.directVoiceFallbackTurn,
          DirectCallEnd.permission => l10n.speechCallEndPermission,
          DirectCallEnd.microphone => l10n.speechCallEndMicrophone,
          DirectCallEnd.failed => l10n.directRealtimeTestFailed,
          DirectCallEnd.hungUp || null => l10n.speechCallEnded,
        },
        false,
      );
    }
    if (_call.muted && _call.phase != CallPhase.speaking && _call.phase != CallPhase.thinking) {
      return (l10n.speechCallMuted, false);
    }
    return switch (_call.phase) {
      CallPhase.starting => (l10n.speechCallStarting, true),
      CallPhase.listening => (l10n.speechCallListening, true),
      CallPhase.hearing => (l10n.speechCallHearing, false),
      CallPhase.thinking => (l10n.speechCallThinking, true),
      CallPhase.speaking => (l10n.speechCallSpeaking, false),
      CallPhase.ended => (l10n.speechCallEnded, false),
    };
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DirectVoiceSettingsPage()));
    if (mounted && _call.ended == DirectCallEnd.notConfigured) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    _still = AppMotion.reduced(context);
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final palette = CallPalette.of(theme.colorScheme, light: !dark);
    final ink = CallInk(dark: dark, child: const SizedBox());
    final ended = _call.phase == CallPhase.ended;
    final (status, dots) = _status(l10n);
    final width = MediaQuery.sizeOf(context).width;
    final lightSize = math.min(320.0, width * 0.82);
    final caption = ended ? '' : _call.caption;
    // 人刚说的那一句（服务端识别结果）：没识别出来时整个区域不占位。
    final userCaption = ended ? '' : _call.userCaption;
    final error = _call.error;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: CallInk(
        dark: dark,
        child: Scaffold(
          backgroundColor: palette.field,
          body: CallClock(
            onTick: _tick,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CallField(scene: _scene, palette: palette),
                CallEdgeGlow(scene: _scene, palette: palette),
                SafeArea(
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
                        child: Row(
                          children: [
                            // 明确的返回：连不上时用户也能退出去，不必等挂断。
                            IconButton(
                              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                unawaited(_call.hangUp());
                                Navigator.of(context).maybePop();
                              },
                              icon: Icon(Icons.close, color: ink.fg.withValues(alpha: 0.92)),
                            ),
                            Flexible(
                              child: Text(
                                l10n.directVoiceRealtime,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(color: ink.fg.withValues(alpha: 0.92)),
                              ),
                            ),
                            const Spacer(),
                            CallTimer(since: _call.since, live: !ended && _call.since != null),
                          ],
                        ),
                      ),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, box) => Center(
                            child: Transform.scale(
                              scale: (box.maxHeight / (lightSize * 1.04)).clamp(0.56, 1.0),
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTapDown: (_) => setState(() => _pressed = true),
                                onTapUp: (_) => setState(() => _pressed = false),
                                onTapCancel: () => setState(() => _pressed = false),
                                child: AnimatedScale(
                                  scale: _pressed ? 0.93 : 1,
                                  duration: AppMotion.of(context, _pressed ? AppMotion.press : const Duration(milliseconds: 420)),
                                  curve: _pressed ? Curves.easeOut : Curves.elasticOut,
                                  child: CallLight(scene: _scene, palette: palette, size: lightSize),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      CallStatus(
                        text: status,
                        dots: dots,
                        color: ended && _call.ended != DirectCallEnd.hungUp ? ink.warn : null,
                      ),
                      const SizedBox(height: 14),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 28),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 560),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (error != null)
                                Text(
                                  error,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodyMedium?.copyWith(color: ink.warn),
                                )
                              else ...[
                                if (userCaption.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 14),
                                    child: Text(
                                      userCaption,
                                      textAlign: TextAlign.center,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium?.copyWith(
                                        color: ink.fg.withValues(alpha: 0.62),
                                        height: 1.5,
                                        fontSize: 15,
                                      ),
                                    ),
                                  ),
                                RevealText(
                                  text: caption,
                                  done: _call.phase != CallPhase.speaking,
                                  style: theme.textTheme.bodyLarge?.copyWith(
                                    color: ink.fg.withValues(alpha: 0.94),
                                    height: 1.6,
                                    fontSize: 18,
                                  ),
                                ),
                              ],
                              if (_call.ended == DirectCallEnd.notConfigured)
                                Padding(
                                  padding: const EdgeInsets.only(top: 16),
                                  child: FilledButton.icon(
                                    onPressed: _openSettings,
                                    icon: const Icon(Icons.record_voice_over_outlined, size: 18),
                                    label: Text(l10n.directVoiceSettings),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 26),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          CallKey(
                            icon: _call.muted ? AppIcons.micMuted : AppIcons.voice,
                            label: _call.muted ? l10n.speechCallUnmute : l10n.speechCallMute,
                            on: _call.muted,
                            onTap: ended ? null : () => _call.setMuted(!_call.muted),
                          ),
                          HangUpKey(
                            icon: AppIcons.hangUp,
                            label: l10n.speechCallHangUp,
                            // 已结束时这一下是「离开」，不能是灰的点不动。
                            onTap: ended
                                ? () => Navigator.of(context).maybePop()
                                : () => unawaited(_call.hangUp()),
                          ),
                          CallKey(
                            icon: _call.speaker ? AppIcons.readAloud : AppIcons.earpiece,
                            label: _call.speaker ? l10n.speechCallSpeakerOn : l10n.speechCallEarpiece,
                            on: _call.speaker,
                            onTap: ended ? null : () => unawaited(_call.setSpeaker(!_call.speaker)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 28),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
