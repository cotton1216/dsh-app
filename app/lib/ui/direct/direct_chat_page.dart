// 直连聊天页：复用纯展示组件（UserBubble / MarkdownBody），状态来自 direct_chat.dart。
// 输入条为自建轻量组件，不引入引擎语音 / 附件 / 审批，保持直连模式隔离。
// 对话内生成的图片直接渲染在 assistant 气泡里，点击可保存 / 分享。

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gpt_markdown/custom_widgets/svg_image.dart' show memorySvg;
import 'package:http/http.dart' as http;

import '../../direct/direct_chat.dart';
import '../../direct/direct_markdown.dart';
import '../../direct/direct_models.dart';
import '../../direct/direct_read_aloud.dart';
import '../../direct/direct_voice_settings.dart';
import '../../direct/direct_tts.dart' show DirectTtsException;
import '../../l10n/l10n.dart';
import '../chat/render/markdown_body.dart';
import '../chat/voice/voice_bridge.dart';
import '../chat/widgets/image_actions.dart' show showImageActions;
import '../chat/widgets/user_bubble.dart';
import '../../speech/read_aloud.dart' show ReadAloudPhase;
import 'direct_call_page.dart';
import 'direct_model_settings_page.dart';
import 'direct_svg_preview_dialog.dart';

class DirectChatPage extends ConsumerStatefulWidget {
  const DirectChatPage({super.key});

  @override
  ConsumerState<DirectChatPage> createState() => _DirectChatPageState();
}

class _DirectChatPageState extends ConsumerState<DirectChatPage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();

  /// 输入框语音：系统识别器的实时结果直接写进输入框。
  final _voice = MethodChannelVoiceBridge();
  StreamSubscription<VoiceEvent>? _voiceSub;
  bool _listening = false;

  /// 开始听之前输入框里已有的文字；识别结果接在它后面。
  String _voicePrefix = '';

  /// 已经自动读过的回复（同一条不重复读）。
  String _autoReadKey = '';

  @override
  void dispose() {
    unawaited(_voiceSub?.cancel());
    unawaited(_voice.cancel());
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _send() async {
    final text = _input.text;
    if (text.trim().isEmpty) return;
    if (_listening) {
      unawaited(_voice.cancel());
      _stopListening();
    }
    _input.clear();
    // 新问题进来就停掉上一条的朗读，别和回复抢声音。
    ref.read(directReadAloudProvider.notifier).stop();
    // 发送后收起键盘，避免键盘一直悬在会话上方收不回来。
    _focus.unfocus();
    await ref.read(directChatProvider.notifier).send(text);
  }

  /// 自动朗读：一条回复从「生成中」变成「写完」的那一刻读一次。
  void _onChatChanged(List<DirectMessage>? prev, List<DirectMessage> next) {
    _scrollToBottom();
    if (next.isEmpty) return;
    final last = next.last;
    if (last.role != DirectRole.assistant || last.pending || last.error != null) return;
    final text = last.text.trim();
    if (text.isEmpty) return;
    final key = 'a${text.hashCode}';
    if (key == _autoReadKey) return;
    // 只在"刚刚写完"时读，重进页面不重读历史。
    final justFinished = prev != null && prev.length == next.length && prev.last.pending;
    if (!justFinished) return;
    _autoReadKey = key;
    if (!ref.read(directRealtimeSettingsProvider).autoRead) return;
    unawaited(ref.read(directReadAloudProvider.notifier).toggle(key, text));
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// 点麦克风开始听，再点一次结束；识别结果直接写进输入框。
  Future<void> _toggleVoiceInput() async {
    final l10n = context.l10n;
    if (_listening) {
      await _voice.stop();
      return;
    }
    try {
      final caps = await _voice.capabilities();
      if (!caps.recognizer) {
        _toast(l10n.chatVoiceUnavailable);
        return;
      }
      final permission = await _voice.requestPermission();
      if (permission != VoicePermission.granted) {
        _toast(permission == VoicePermission.blocked ? l10n.chatVoicePermissionOff : l10n.chatVoicePermissionNeeded);
        return;
      }
      _voicePrefix = _input.text;
      await _voiceSub?.cancel();
      _voiceSub = _voice.events.listen(_onVoiceEvent);
      setState(() => _listening = true);
      await _voice.startRecognizer();
    } on Object {
      _toast(l10n.chatVoiceRecognitionFailed);
      _stopListening();
    }
  }

  void _onVoiceEvent(VoiceEvent event) {
    switch (event) {
      case VoicePartial(:final text):
        _showRecognized(text);
      case VoiceFinal(:final text):
        _showRecognized(text);
        _stopListening();
      case VoiceError(:final code):
        _toast(_voiceErrorText(code));
        _stopListening();
      case VoiceEnd():
        _stopListening();
      case VoiceLevel() || VoiceLimit():
        break;
    }
  }

  void _showRecognized(String text) {
    _input.text = '$_voicePrefix$text';
    _input.selection = TextSelection.collapsed(offset: _input.text.length);
  }

  void _stopListening() {
    unawaited(_voiceSub?.cancel());
    _voiceSub = null;
    if (mounted && _listening) setState(() => _listening = false);
  }

  String _voiceErrorText(int code) {
    final l10n = context.l10n;
    if (code == VoiceError.permission) return l10n.chatVoicePermissionNeeded;
    if (VoiceError.noSpeech.contains(code)) return l10n.chatVoiceNotHeard;
    if (VoiceError.network.contains(code)) return l10n.chatVoiceNetworkFailed;
    if (code == VoiceError.busy) return l10n.chatVoiceBusy;
    if (code == VoiceError.audio || code == VoiceError.recorderFailed) return l10n.chatVoiceMicrophoneFailed;
    if (VoiceError.language.contains(code)) return l10n.chatVoiceLanguageUnsupported;
    return l10n.chatVoiceRecognitionFailed;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final messages = ref.watch(directChatProvider);
    final sending = ref.watch(directChatProvider.notifier).sending;
    final active = ref.watch(directActiveProviderProvider);
    final providers = ref.watch(directProvidersProvider).providers;
    final selectedModel = ref.watch(directSelectedModelProvider);
    final models = active == null
        ? const <String>[]
        : [
            ...active.models,
            if (active.imageModel.isNotEmpty && !active.models.contains(active.imageModel)) active.imageModel,
          ];
    ref.listen(directChatProvider, _onChatChanged);

    return Scaffold(
      appBar: AppBar(
        title: providers.length > 1
            ? PopupMenuButton<String>(
                tooltip: l10n.directSwitchProvider,
                initialValue: active?.id,
                onSelected: (id) {
                  ref.read(directProvidersProvider.notifier).setActive(id);
                  // 模型属于供应商，切换后回到新供应商的首个模型。
                  ref.read(directSelectedModelProvider.notifier).set(null);
                },
                itemBuilder: (_) => [
                  for (final p in providers)
                    PopupMenuItem(
                      value: p.id,
                      child: Row(
                        children: [
                          SizedBox(width: 20, child: p.id == active?.id ? const Icon(Icons.check, size: 18) : null),
                          Expanded(
                            child: Text(
                              p.displayName.isEmpty ? p.baseUrl : p.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(active?.displayName ?? l10n.modeDirect, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    const Icon(Icons.arrow_drop_down),
                  ],
                ),
              )
            : Text(active?.displayName ?? l10n.modeDirect),
        actions: [
          if (active != null && models.length > 1)
            PopupMenuButton<String>(
              tooltip: l10n.directModel,
              initialValue: selectedModel ?? models.first,
              onSelected: (m) => ref.read(directSelectedModelProvider.notifier).set(m),
              itemBuilder: (_) => [for (final m in models) PopupMenuItem(value: m, child: Text(m))],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Center(
                  child: Text(selectedModel ?? models.first, style: Theme.of(context).textTheme.titleSmall),
                ),
              ),
            ),
          IconButton(
            icon: const Icon(Icons.phone_outlined),
            tooltip: l10n.directVoiceStartCall,
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectCallPage())),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: l10n.directClearChat,
            onPressed: () => ref.read(directChatProvider.notifier).clear(),
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: l10n.directModelSettings,
            onPressed: () =>
                Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectModelSettingsPage())),
          ),
        ],
      ),
      body: Column(
        children: [
          if (active == null)
            MaterialBanner(
              content: Text(l10n.directNoModelError),
              actions: [
                TextButton(
                  onPressed: () =>
                      Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectModelSettingsPage())),
                  child: Text(l10n.directConfigureModel),
                ),
              ],
            ),
          Expanded(
            child: messages.isEmpty
                ? Center(child: Text(l10n.directEmpty, style: Theme.of(context).textTheme.bodyMedium))
                : ListView.builder(
                    controller: _scroll,
                    // 下滑会话即收起键盘。
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.all(12),
                    itemCount: messages.length,
                    itemBuilder: (context, i) {
                      final m = messages[i];
                      if (m.role == DirectRole.user) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: UserBubble(text: m.text),
                        );
                      }
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: m.error != null
                            ? Text(
                                '${l10n.directRequestError}: ${m.error}',
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(color: Theme.of(context).colorScheme.error),
                              )
                            : _AssistantMessage(
                                message: m,
                                messageKey: 'a${m.text.hashCode}',
                                generatingLabel: l10n.directReplying,
                              ),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(
                    onPressed: _toggleVoiceInput,
                    tooltip: _listening ? l10n.directStop : l10n.chatVoiceInput,
                    color: _listening ? Theme.of(context).colorScheme.error : null,
                    icon: Icon(_listening ? Icons.stop_circle_outlined : Icons.mic_none),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _input,
                      focusNode: _focus,
                      // 点会话空白处收起键盘（移动端默认不生效，需显式开启）。
                      onTapOutside: (_) => _focus.unfocus(),
                      minLines: 1,
                      maxLines: 6,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(hintText: l10n.directChatHint),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // 有内容才高亮可点，空输入时用禁用色（仍保留位置，避免输入条跳动）。
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _input,
                    builder: (context, value, _) {
                      final scheme = Theme.of(context).colorScheme;
                      final canSend = sending || value.text.trim().isNotEmpty;
                      return IconButton.filled(
                        onPressed: sending
                            ? () => ref.read(directChatProvider.notifier).cancel()
                            : (canSend ? _send : null),
                        icon: Icon(sending ? Icons.stop : Icons.arrow_upward_rounded),
                        tooltip: sending ? l10n.directStop : l10n.directSend,
                        style: IconButton.styleFrom(
                          backgroundColor: scheme.primary,
                          foregroundColor: scheme.onPrimary,
                          disabledBackgroundColor: scheme.surfaceContainerHighest,
                          disabledForegroundColor: scheme.onSurfaceVariant.withValues(alpha: 0.55),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// assistant 气泡：文本（可流式）+ 对话内生成的图片；出图期间展示生成中提示。
class _AssistantMessage extends StatelessWidget {
  const _AssistantMessage({required this.message, required this.messageKey, required this.generatingLabel});

  final DirectMessage message;

  /// 朗读用它区分是哪一条回复。
  final String messageKey;
  final String generatingLabel;

  @override
  Widget build(BuildContext context) {
    final hasText = message.text.trim().isNotEmpty;
    final generating = message.pending && message.images.isEmpty;
    final svg = extractSvgSource(message.text);
    final animatedSvg = !message.pending && svg != null && svgHasAnimation(svg);
    // 动图的静态首帧单独画成可点卡片（body 里那份图会重复，先摘掉）。
    final rendered = renderSvgAsImage(message.text);
    final bodyText = animatedSvg
        ? rendered.replaceAll(RegExp(r'!\[svg\]\(data:image/svg\+xml;base64,[^)]*\)'), '').trim()
        : rendered;
    if (!hasText && !generating && message.images.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasText && bodyText.isNotEmpty)
          MarkdownBody(text: bodyText, streaming: message.pending, replyTypography: true),
        if (animatedSvg) _AnimatedSvgCard(svg: svg),
        if (generating)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 8),
                Text(generatingLabel, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        for (final source in message.images)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 420),
              child: _DirectChatImage(source: source),
            ),
          ),
        if (animatedSvg)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () => showDirectSvgPreview(context, svg),
              icon: const Icon(Icons.open_in_full, size: 16),
              label: Text(context.l10n.directAnimatedPreview),
            ),
          ),
        // 回复生成完才能读：正在生成时文本还在变，读了会断。
        if (!message.pending && bodyText.trim().isNotEmpty)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _ReadAloudButton(messageKey: messageKey, text: bodyText),
          ),
      ],
    );
  }
}

/// 气泡下的「朗读 / 停止朗读」：直连自己的 TTS，同一时刻只读一条。
class _ReadAloudButton extends ConsumerWidget {
  const _ReadAloudButton({required this.messageKey, required this.text});

  final String messageKey;
  final String text;

  /// 失败原因（TTS 服务端的原文截断），用户能直接看出是 401 还是音色不对。
  static String _reason(Object e) {
    final text = e is DirectTtsException ? e.detail : e.toString();
    final flat = text.trim().replaceAll('\n', ' ');
    return flat.length > 80 ? '${flat.substring(0, 80)}…' : flat;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final phase = ref.watch(directReadAloudProvider).phaseOf(messageKey);
    final busy = phase != ReadAloudPhase.idle;
    return TextButton.icon(
      onPressed: () => ref
          .read(directReadAloudProvider.notifier)
          .toggle(
            messageKey,
            text,
            onError: (e) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(content: Text('${context.l10n.directReadAloudFailed}：${_reason(e)}')),
            ),
          ),
      icon: phase == ReadAloudPhase.loading
          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
          : Icon(busy ? Icons.stop_circle_outlined : Icons.volume_up_outlined, size: 16),
      label: Text(busy ? context.l10n.directReadAloudStop : context.l10n.directReadAloud),
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
    );
  }
}

/// 对话内图片：data URL 解码为内存图，http(s) 走网络图；点击可保存 / 分享。
class _DirectChatImage extends StatefulWidget {
  const _DirectChatImage({required this.source});

  final String source;

  @override
  State<_DirectChatImage> createState() => _DirectChatImageState();
}

class _DirectChatImageState extends State<_DirectChatImage> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = _decode(widget.source);
  }

  @override
  void didUpdateWidget(_DirectChatImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) _bytes = _decode(widget.source);
  }

  static Uint8List? _decode(String source) {
    if (!source.startsWith('data:image/')) return null;
    final comma = source.indexOf(',');
    if (comma < 0) return null;
    try {
      return base64Decode(source.substring(comma + 1));
    } on Object {
      return null;
    }
  }

  String get _name => 'direct_${DateTime.now().millisecondsSinceEpoch}';

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes != null) {
      return GestureDetector(
        onTap: () => showImageActions(context, image: MemoryImage(bytes), load: () async => bytes, name: _name),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.memory(bytes, fit: BoxFit.contain, width: double.infinity),
        ),
      );
    }
    if (widget.source.startsWith('http')) {
      return GestureDetector(
        onTap: () => showImageActions(
          context,
          image: NetworkImage(widget.source),
          load: () async => (await http.get(Uri.parse(widget.source))).bodyBytes,
          name: _name,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.network(
            widget.source,
            fit: BoxFit.contain,
            width: double.infinity,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

/// 动图在气泡里的样子：静态首帧 + 播放角标，点一下进全屏由浏览器内核播 SMIL。
class _AnimatedSvgCard extends StatelessWidget {
  const _AnimatedSvgCard({required this.svg});

  final String svg;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: GestureDetector(
        onTap: () => showDirectSvgPreview(context, svg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 360),
          child: Stack(
            alignment: Alignment.bottomRight,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: memorySvg(
                  Uint8List.fromList(utf8.encode(svg)),
                  fit: BoxFit.contain,
                  error: (_) => const SizedBox.shrink(),
                ),
              ),
              Container(
                margin: const EdgeInsets.all(6),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.play_arrow, size: 14, color: Colors.white),
                    const SizedBox(width: 2),
                    Text(context.l10n.directAnimatedPlay, style: const TextStyle(color: Colors.white, fontSize: 11)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
