import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../remote/relay/relay_defaults.dart';
import '../../state/hosts_state.dart';
import '../common/app_sheet.dart';
import '../common/sheet_title_bar.dart';
import '../theme/theme.dart';

/// Advanced: sign in to a self-hosted DSH Remote server (ds-harness-remote
/// `apps/server`) with email + password. The hosted server keeps using the
/// browser sign-in.
/// 打开自建服务器登录面板。
///
/// [codeMode] 直接落在「授权码」页签上：远程主机页把授权码当成一条独立入口，
/// 用户点它时不该再自己切一次。
Future<void> showSelfHostedLogin(BuildContext context, {bool codeMode = false}) {
  return showAppSheet<void>(
    context,
    dismissal: SheetDismissal.button,
    isScrollControlled: true,
    builder: (_) => SelfHostedLoginSheet(codeMode: codeMode),
  );
}

class SelfHostedLoginSheet extends ConsumerStatefulWidget {
  const SelfHostedLoginSheet({super.key, this.codeMode = false});

  /// 打开时就用授权码登录。
  final bool codeMode;

  @override
  ConsumerState<SelfHostedLoginSheet> createState() => _SelfHostedLoginSheetState();
}

class _SelfHostedLoginSheetState extends ConsumerState<SelfHostedLoginSheet> {
  late final _server = TextEditingController(
    // 没有保存过自建服务器时，预填构建期的默认中继地址，用户只需填账号密码。
    text: ref.read(relayServerProvider) ?? defaultRelayServer,
  );
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  /// `false` = e-mail + password, `true` = one-time authorization code.
  late bool _useCode = widget.codeMode;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _server.dispose();
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_server.text.trim().isEmpty) {
      setState(() => _error = context.l10n.remoteRelayLoginRequired);
      return;
    }
    if (_useCode) {
      if (_code.text.trim().isEmpty) {
        setState(() => _error = context.l10n.remoteAuthCodeRequired);
        return;
      }
    } else if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = context.l10n.remoteRelayLoginRequired);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Two steps on purpose: the backend provider watches the server, so the
      // server controller must not reach for the backend itself.
      await ref.read(relayServerProvider.notifier).setServer(_server.text);
      if (_useCode) {
        await ref.read(relayAccountProvider.notifier).signInWithCode(_code.text);
      } else {
        await ref.read(relayAccountProvider.notifier).signInWithPassword(_email.text, _password.text);
      }
      if (mounted) Navigator.of(context).pop();
    } on HostLinkError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = context.l10n.remoteErrSignIn);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final custom = ref.watch(relayServerProvider);
    final insets = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: insets),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetTitleBar(l10n.remoteSelfHostedServer),
              Padding(
                padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 16),
                child: Text(
                  l10n.remoteSelfHostedSignInHelp,
                  style: theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    TextField(
                      controller: _server,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      textInputAction: TextInputAction.next,
                      style: AppType.mono(size: 14, color: theme.colorScheme.onSurface, height: 1.4),
                      decoration: InputDecoration(
                        labelText: l10n.remoteServerAddress,
                        hintText: 'https://remote.example.com',
                      ),
                    ),
                    SegmentedButton<bool>(
                      segments: [
                        ButtonSegment(value: false, label: Text(l10n.remoteAuthModePassword)),
                        ButtonSegment(value: true, label: Text(l10n.remoteAuthModeCode)),
                      ],
                      selected: {_useCode},
                      showSelectedIcon: false,
                      onSelectionChanged: _busy
                          ? null
                          : (selection) => setState(() {
                                _useCode = selection.first;
                                _error = null;
                              }),
                    ),
                    if (_useCode)
                      TextField(
                        controller: _code,
                        autocorrect: false,
                        enableSuggestions: false,
                        textCapitalization: TextCapitalization.characters,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _login(),
                        style: AppType.mono(size: 16, color: theme.colorScheme.onSurface, height: 1.4),
                        decoration: InputDecoration(
                          labelText: l10n.remoteAuthCodeLabel,
                          hintText: 'XXXX-XXXX',
                          helperText: l10n.remoteAuthCodeHint,
                          helperMaxLines: 2,
                        ),
                      )
                    else ...[
                      TextField(
                        controller: _email,
                        keyboardType: TextInputType.emailAddress,
                        autocorrect: false,
                        textInputAction: TextInputAction.next,
                        autofillHints: const [AutofillHints.email],
                        decoration: InputDecoration(labelText: l10n.remoteEmail),
                      ),
                      TextField(
                        controller: _password,
                        obscureText: true,
                        obscuringCharacter: '•',
                        autocorrect: false,
                        enableSuggestions: false,
                        autofillHints: const [AutofillHints.password],
                        onSubmitted: (_) => _login(),
                        decoration: InputDecoration(labelText: l10n.remotePassword),
                      ),
                    ],
                    if (_error case final e?) Text(e, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
                    FilledButton(
                      onPressed: _busy ? null : _login,
                      child: _busy
                          ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(l10n.commonSignIn),
                    ),
                    if (custom != null)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () async {
                                final navigator = Navigator.of(context);
                                await ref.read(relayServerProvider.notifier).useDefault();
                                navigator.pop();
                              },
                        child: Text(l10n.remoteRestoreServer(defaultRelayHost)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}
