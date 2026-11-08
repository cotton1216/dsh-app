import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/hosts_state.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// 「让电脑加入当前账号」：手机已登录后生成一次性 `XXXX-XXXX` 配对码，桌面端
/// 在插件的「登录账号 → 设备授权码」里输入，即被注册成同一账号下的 Host。
///
/// 方向说明：插件里「扫码连接手机」是**电脑出码给手机扫**，与本页相反；本页
/// 是手机出码、电脑输入。发码用设备 accessToken（服务端允许已授权设备拉入
/// 新设备），因此不需要把 IAM OIDC 的一次性账号会话 token 留在内存或磁盘。
class PairingCodePage extends ConsumerStatefulWidget {
  const PairingCodePage({super.key});

  @override
  ConsumerState<PairingCodePage> createState() => _PairingCodePageState();
}

class _PairingCodePageState extends ConsumerState<PairingCodePage> {
  Timer? _ticker;
  RelayPairingCode? _code;
  DateTime _now = DateTime.now();
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
    unawaited(_generate());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _generate() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final code = await ref.read(relayAccountProvider.notifier).createPairingCode();
      if (!mounted) return;
      setState(() {
        _code = code;
        _now = DateTime.now();
        _loading = false;
      });
    } on HostLinkError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = appL10n.pairingCodeFailed;
        _loading = false;
      });
    }
  }

  int get _secondsLeft {
    final code = _code;
    if (code == null) return 0;
    return code.expiresAt.difference(_now).inSeconds;
  }

  bool get _expired => _code != null && _secondsLeft <= 0;

  /// `mm:ss` — the Server's codes live for 10 minutes.
  String get _countdown {
    final seconds = _secondsLeft < 0 ? 0 : _secondsLeft;
    return '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.l10n.commonCopied)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final code = _code;
    final error = _error;
    final expired = _expired;

    Widget body;
    if (_loading) {
      body = const Padding(
        padding: EdgeInsets.all(20),
        child: Center(child: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    } else if (error != null) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(error, style: theme.textTheme.bodyMedium?.copyWith(color: colors.danger)),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => unawaited(_generate()),
            icon: const Icon(AppIcons.refresh, size: 18),
            label: Text(l10n.commonRetry),
          ),
        ],
      );
    } else if (code == null) {
      body = const SizedBox.shrink();
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.pairingCodeLabel, style: AppType.monoLabel(color: colors.textTertiary)),
          const SizedBox(height: 10),
          SelectableText(
            code.code,
            key: const ValueKey('pairing-code-value'),
            style: AppType.mono(size: 32, color: expired ? colors.textTertiary : colors.codeWellFg, height: 1.2),
          ),
          const SizedBox(height: 12),
          Text(
            expired ? l10n.pairingCodeExpired : l10n.pairingCodeExpiresIn(_countdown),
            style: theme.textTheme.bodySmall?.copyWith(color: expired ? colors.danger : colors.textTertiary),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            key: const ValueKey('pairing-copy-code'),
            onPressed: expired ? null : () => unawaited(_copy(code.code)),
            icon: const Icon(AppIcons.copy, size: 18),
            label: Text(l10n.commonCopy),
          ),
        ],
      );
    }

    return AppPage.list(
      title: l10n.pairingCodeTitle,
      subtitle: Text(l10n.pairingCodeIntro),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            decoration: ShapeDecoration(
              color: colors.codeWellBg,
              shape: Squircle.border(AppShape.md, side: BorderSide(color: colors.codeWellBorder, width: 0.5)),
            ),
            child: body,
          ),
        ),
        if (code != null) ...[
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.pairingCodeServer, style: theme.textTheme.labelMedium),
                const SizedBox(height: 4),
                GestureDetector(
                  onLongPress: () => unawaited(_copy(code.serverUrl)),
                  child: SelectableText(
                    code.serverUrl,
                    style: AppType.mono(size: 13, color: colors.textTertiary, height: 1.5),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  l10n.pairingCodeServerHint,
                  style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.5),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: OutlinedButton.icon(
            key: const ValueKey('pairing-regenerate'),
            onPressed: _loading ? null : () => unawaited(_generate()),
            icon: const Icon(AppIcons.refresh, size: 18),
            label: Text(l10n.pairingCodeRegenerate),
          ),
        ),
      ],
    );
  }
}
