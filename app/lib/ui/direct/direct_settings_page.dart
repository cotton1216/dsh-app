// Chat 的精简设置页：只留四条 —— 账号与模型、实时语音、回复自动朗读、
// 语音细节入口，再挂个远程主机与关于。模型/语音的完整参数仍在各自的
// 二级页（DirectModelSettingsPage / DirectVoiceSettingsPage）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../direct/direct_chat.dart';
import '../../direct/direct_models.dart';
import '../../direct/direct_voice_settings.dart';
import '../../l10n/l10n.dart';
import '../../state/plugins_state.dart' show appVersionProvider;
import '../remote/remote_screen.dart';
import 'direct_model_settings_page.dart';
import 'direct_voice_settings_page.dart';

class DirectSettingsPage extends ConsumerWidget {
  const DirectSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final active = ref.watch(directActiveProviderProvider);
    final model = ref.watch(directSelectedModelProvider);
    final voice = ref.watch(directRealtimeSettingsProvider);
    final notifier = ref.read(directRealtimeSettingsProvider.notifier);

    Future<void> save(DirectRealtimeConfig next) async {
      try {
        await notifier.update(next);
      } on Object {
        if (!context.mounted) return;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(l10n.directSaveFailed)));
      }
    }

    void open(Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

    return Scaffold(
      appBar: AppBar(title: Text(l10n.directSettingsTitle)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          ListTile(
            leading: const Icon(Icons.person_outline),
            title: Text(active == null ? l10n.directNoProvider : (active.displayName.isEmpty ? active.baseUrl : active.displayName)),
            subtitle: Text(active == null ? l10n.directNoProviderHint : '${l10n.directModel}: ${model ?? active.models.first}'),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: () => open(const DirectModelSettingsPage()),
          ),
          const Divider(height: 16),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
            child: Text(l10n.directSettingsVoice, style: theme.textTheme.titleSmall),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.phone_in_talk_outlined),
            title: Text(l10n.directVoiceEnable),
            value: voice.enabled,
            onChanged: (v) => save(voice.copyWith(enabled: v)),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.volume_up_outlined),
            title: Text(l10n.directAutoRead),
            subtitle: Text(l10n.directAutoReadHint),
            value: voice.autoRead,
            onChanged: (v) => save(voice.copyWith(autoRead: v)),
          ),
          ListTile(
            leading: const Icon(Icons.tune),
            title: Text(l10n.directVoiceSettingsEntry),
            subtitle: Text(l10n.directRealtimeEntryHint),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: () => open(const DirectVoiceSettingsPage()),
          ),
          const Divider(height: 16),
          ListTile(
            leading: const Icon(Icons.computer_outlined),
            title: Text(l10n.commonRemoteHost),
            subtitle: Text(l10n.localEnvRemoteDetail, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: () => open(const RemoteScreen()),
          ),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text(l10n.directAbout),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: () => showAboutDialog(
              context: context,
              applicationName: '如意AI',
              applicationVersion: '${ref.read(appVersionProvider)}',
            ),
          ),
        ],
      ),
    );
  }
}
