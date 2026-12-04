import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../remote/iam/iam_login_controller.dart';
import '../shell/brand_mark.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'iam_sign_in_action.dart';

/// 启动页之后的一道门：如意账号没登录时先请用户登录，允许稍后再说。
class RuyiLoginPage extends ConsumerStatefulWidget {
  const RuyiLoginPage({super.key, required this.onDone, required this.onSkip});

  final VoidCallback onDone;
  final VoidCallback onSkip;

  @override
  ConsumerState<RuyiLoginPage> createState() => _RuyiLoginPageState();
}

class _RuyiLoginPageState extends ConsumerState<RuyiLoginPage> {
  Future<void> _signIn() async {
    final state = await startRuyiSignIn(ref);
    if (!mounted || !state.signedIn) return;
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final state = ref.watch(iamLoginProvider);
    final status = state.statusText;
    final error = state.error;
    return Scaffold(
      body: AppBackdrop(
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight - 48),
                child: IntrinsicHeight(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Spacer(flex: 2),
                      const Center(child: BrandMark(size: 84, tile: true)),
                      const SizedBox(height: 28),
                      Text(
                        l10n.ruyiLoginTitle,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        l10n.ruyiLoginBody,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary, height: 1.5),
                      ),
                      const SizedBox(height: 32),
                      FilledButton.icon(
                        onPressed: state.busy ? null : _signIn,
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                        icon: state.busy
                            ? SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.onPrimary),
                              )
                            : const Icon(AppIcons.account, size: 20),
                        label: Text(state.signedIn ? l10n.iamSignedIn : l10n.iamSignInButton),
                      ),
                      if (status != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          status,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: state.signedIn ? colors.success : colors.textTertiary,
                          ),
                        ),
                      ],
                      if (error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          error,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(color: colors.danger),
                        ),
                      ],
                      const Spacer(flex: 3),
                      TextButton(
                        onPressed: state.busy ? null : widget.onSkip,
                        style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                        child: Text(l10n.ruyiLoginSkip, style: TextStyle(color: colors.textTertiary)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
