import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../l10n/l10n.dart';
import '../../state/hosts_state.dart';
import '../common/app_sheet.dart';
import '../common/sheet_title_bar.dart';
import '../theme/theme.dart';
import 'host_key_dialog.dart';

/// 扫码配对：扫描桌面端「扫码连接手机」生成的二维码，直接把本机接入同一账号。
///
/// 二维码载荷：`dsh-remote://bind?v=1&s=<serverUrl>&c=<code>&h=<hostDeviceId>&n=<hostName>`
/// 用自定义 scheme 而不是普通网址，避免被浏览器/相机当成链接打开。
///
/// 返回 true 表示已经绑定并连上那台电脑，调用方据此退回远程会话。
Future<bool?> showScanConnect(BuildContext context) {
  return showAppSheet<bool>(
    context,
    dismissal: SheetDismissal.button,
    // 取景框占面板上半部分，面板本身也开高一点，避免相机被挤成小窗口。
    heightFactor: 0.78,
    builder: (_) => const ScanConnectSheet(),
  );
}

class ScanConnectSheet extends ConsumerStatefulWidget {
  const ScanConnectSheet({super.key, this.scannerBuilder});

  /// 测试用接缝：注入一个假取景框，让版式可在没有摄像头的环境（模拟器、单测）
  /// 里被断言。生产路径始终为 null，走真实 [MobileScanner]。
  final WidgetBuilder? scannerBuilder;

  @override
  ConsumerState<ScanConnectSheet> createState() => _ScanConnectSheetState();
}

/// 已解析的配对载荷。
typedef _Pairing = ({String server, String code, String? hostId, String? hostName});

class _ScanConnectSheetState extends ConsumerState<ScanConnectSheet> {
  final _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    formats: const [BarcodeFormat.qrCode],
  );
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 只接受自家 scheme；解析失败返回 null，由调用方提示重试。
  static _Pairing? _parse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'dsh-remote' || uri.host != 'bind' || uri.queryParameters['v'] != '1') return null;
    final server = uri.queryParameters['s'];
    final code = uri.queryParameters['c'];
    if (server == null || code == null || !RegExp(r'^[A-Z0-9]{4}-[A-Z0-9]{4}$').hasMatch(code.toUpperCase())) return null;
    final origin = Uri.tryParse(server);
    if (origin == null || origin.scheme != 'https' || origin.host.isEmpty || origin.userInfo.isNotEmpty ||
        origin.hasQuery || origin.hasFragment || (origin.path.isNotEmpty && origin.path != '/')) {
      return null;
    }
    return (
      server: server,
      code: code.toUpperCase(),
      hostId: uri.queryParameters['h'],
      hostName: uri.queryParameters['n'],
    );
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_busy) return;
    final raw = capture.barcodes.firstOrNull?.rawValue;
    if (raw == null) return;
    final pairing = _parse(raw);
    if (pairing == null) {
      // 扫到别的二维码：提示但不打断取景，继续扫。
      if (mounted) setState(() => _error = context.l10n.remoteScanInvalid);
      return;
    }
    await _redeem(pairing);
  }

  Future<void> _redeem(_Pairing pairing) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _controller.stop();
      if (!mounted) return;
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.remoteScanConnect),
          content: Text('${context.l10n.remoteServerAddress}\n${pairing.server}\n\n${pairing.hostName ?? pairing.hostId ?? ""}'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(context.l10n.commonCancel)),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(context.l10n.commonConfirm)),
          ],
        ),
      );
      if (approved != true || !mounted) return;
      // 与手输授权码同一条链路：先切服务器，再兑换。
      await ref.read(relayServerProvider.notifier).setServer(pairing.server);
      await ref.read(relayAccountProvider.notifier).signInWithCode(pairing.code);
      if (!mounted) return;
      // 绑定只是拿到账号。二维码里带了 hostDeviceId，就顺手切到那台电脑，
      // 否则返回后仍停在本机，用户得再手动进远程选一次。
      var connected = false;
      final hostId = pairing.hostId;
      if (hostId != null) {
        connected = await activateHost(context, ref, HostRef.relay(hostId, name: pairing.hostName));
      }
      if (mounted) Navigator.of(context).pop(connected);
    } on HostLinkError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = context.l10n.remoteErrSignIn);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _controller.start();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetTitleBar(l10n.remoteScanConnect),
          // 取景框放上半部分：手机举起来对着屏幕时，视线落点就在这一块，
          // 放底部会被手掌和键盘区挡住。
          Padding(
            padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SizedBox(
                height: 360,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    widget.scannerBuilder?.call(context) ??
                        MobileScanner(controller: _controller, onDetect: _onDetect),
                    if (_busy)
                      ColoredBox(
                        color: Colors.black54,
                        child: const Center(child: CircularProgressIndicator()),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
            child: Text(
              l10n.remoteScanHint,
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary),
            ),
          ),
          if (_error case final e?)
            Padding(
              padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 12, SheetTitleBar.inset, 0),
              child: Text(e, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
            ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}
