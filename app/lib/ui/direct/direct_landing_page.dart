// Chat 首页（启动默认页）：结构沿用 DirectHomePage —— 账号卡、开始聊天、
// 新对话按钮 —— 但抽屉换成 ChatHistoryDrawer（历史为主体，底部固定
// 远程主机与设置），并且一进来就是 Chat 模式，不再经过主机选择。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../direct/direct_chat.dart';
import '../../direct/direct_models.dart';
import '../../direct/direct_ruyi_account.dart';
import '../../direct/direct_voice_settings.dart';
import '../../l10n/l10n.dart';
import '../common/empty_view.dart';
import '../theme/app_icons.dart';
import 'chat_history_drawer.dart';
import 'direct_call_page.dart';
import 'direct_chat_page.dart';
import 'direct_model_settings_page.dart';
import 'direct_settings_page.dart';
import 'direct_voice_settings_page.dart';

/// 列表里的时间：当天只写到分钟，跨天写月/日。
String _when(DateTime t) {
  final now = DateTime.now();
  final sameDay = t.year == now.year && t.month == now.month && t.day == now.day;
  if (sameDay) return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  return '${t.month}/${t.day}';
}

class DirectLandingPage extends ConsumerWidget {
  const DirectLandingPage({super.key});

  Future<void> _startNewChat(BuildContext context, WidgetRef ref) async {
    final conv = await ref.read(directConversationsProvider.notifier).create();
    ref.read(directActiveConversationIdProvider.notifier).set(conv.id);
    ref.read(directChatProvider.notifier).clear();
    if (!context.mounted) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectChatPage()));
  }

  void _openConversation(BuildContext context, WidgetRef ref, String convId) {
    ref.read(directActiveConversationIdProvider.notifier).set(convId);
    Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectChatPage()));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // 老安装：语音目录补齐进语音配置（只补空项）。
    ref.watch(ruyiVoiceBootstrapProvider);
    final active = ref.watch(directActiveProviderProvider);
    // 只列有内容的会话（首条消息发出才写入标题），空会话不上首页。
    final conversations = [
      for (final c in ref.watch(directConversationsProvider))
        if (c.title.trim().isNotEmpty) c,
    ];
    final selectedModel = ref.watch(directSelectedModelProvider);
    final voice = ref.watch(directRealtimeSettingsProvider);

    void openCall() {
      if (voice.configured) {
        Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectCallPage()));
      } else {
        Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectVoiceSettingsPage()));
      }
    }

    void openSettings() =>
        Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectSettingsPage()));

    return Scaffold(
      drawer: ChatHistoryDrawer(
        onNewChat: () => _startNewChat(context, ref),
        onOpenConversation: (id) => _openConversation(context, ref, id),
        onOpenCall: openCall,
      ),
      appBar: AppBar(
        // 首页是启动页，不给返回箭头；抽屉按钮交给 actions 里的菜单。
        automaticallyImplyLeading: false,
        leading: const SizedBox.shrink(),
        title: Text(l10n.modeDirect),
        actions: [
          Builder(
            builder: (context) => IconButton(
              icon: const Icon(Icons.menu),
              tooltip: l10n.directConversations,
              onPressed: () => Scaffold.of(context).openDrawer(),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: l10n.directSettingsTitle,
            onPressed: openSettings,
          ),
        ],
      ),
      floatingActionButton: active == null
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _startNewChat(context, ref),
              icon: const Icon(Icons.add),
              label: Text(l10n.directNewChat),
            ),
      body: active == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  EmptyView(icon: AppIcons.cloud, title: l10n.directNoProvider, message: l10n.directNoProviderHint),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: () =>
                        Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectModelSettingsPage())),
                    icon: const Icon(Icons.add),
                    label: Text(l10n.directConfigureModel),
                  ),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.check_circle_outline),
                    title: Text(
                      active.displayName.isEmpty ? active.baseUrl : active.displayName,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    subtitle: Text('${l10n.directModel}: ${selectedModel ?? active.models.first}'),
                    trailing: TextButton(
                      onPressed: () =>
                          Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectModelSettingsPage())),
                      child: Text(l10n.directModelSettings),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Center(
                  child: FilledButton.icon(
                    onPressed: () => _startNewChat(context, ref),
                    icon: const Icon(Icons.chat_bubble_outline),
                    label: Text(l10n.directStartChat),
                  ),
                ),
                const SizedBox(height: 28),
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 4, bottom: 4),
                  child: Text(l10n.directConversations, style: Theme.of(context).textTheme.titleSmall),
                ),
                if (conversations.isEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 4, top: 4),
                    child: Text(l10n.directConversationsEmpty, style: Theme.of(context).textTheme.bodySmall),
                  )
                else
                  for (final c in conversations.take(5))
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      dense: true,
                      leading: const Icon(Icons.chat_bubble_outline, size: 20),
                      title: Text(
                        c.title.isEmpty ? l10n.directUntitled : c.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Text(_when(c.updatedAt), style: Theme.of(context).textTheme.labelSmall),
                      onTap: () => _openConversation(context, ref, c.id),
                    ),
              ],
            ),
    );
  }
}
