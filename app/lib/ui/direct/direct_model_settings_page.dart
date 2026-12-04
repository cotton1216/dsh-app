// 直连模式的模型供应商配置页：增删改 + 激活切换。纯 App 侧，不碰引擎。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../direct/direct_model_catalog.dart';
import '../../direct/direct_models.dart';
import '../../l10n/l10n.dart';
import '../theme/app_icons.dart';

class DirectModelSettingsPage extends ConsumerWidget {
  const DirectModelSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final state = ref.watch(directProvidersProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.directModelSettings)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openEditor(context, ref, null),
        icon: const Icon(Icons.add),
        label: Text(l10n.directAddProvider),
      ),
      body: state.providers.isEmpty
          ? Center(child: Text(l10n.directNoProvider, style: Theme.of(context).textTheme.bodyMedium))
          : ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: state.providers.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final p = state.providers[i];
                final active = p.id == state.activeId;
                return ListTile(
                  leading: Icon(active ? Icons.check_circle_outline : AppIcons.cloud),
                  title: Text(p.displayName.isEmpty ? p.baseUrl : p.displayName),
                  subtitle: Text('${p.baseUrl}  ·  ${p.models.join(', ')}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: active
                      ? Chip(label: Text(l10n.directActive))
                      : TextButton(onPressed: () => ref.read(directProvidersProvider.notifier).setActive(p.id), child: Text(l10n.directActivate)),
                  onTap: () => _openEditor(context, ref, p),
                  onLongPress: () => _confirmDelete(context, ref, p),
                );
              },
            ),
    );
  }

  void _openEditor(BuildContext context, WidgetRef ref, DirectProvider? existing) {
    final l10n = context.l10n;
    final nameCtrl = TextEditingController(text: existing?.displayName ?? '');
    final baseCtrl = TextEditingController(text: existing?.baseUrl ?? '');
    final keyCtrl = TextEditingController(text: existing?.apiKey ?? '');
    final modelsCtrl = TextEditingController(text: existing?.models.join(', ') ?? '');
    final imageModelCtrl = TextEditingController(text: existing?.imageModel ?? '');
    var fetching = false;

    void toast(String message) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? l10n.directNewProvider : l10n.directEditProvider),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: InputDecoration(labelText: l10n.directProviderName)),
                const SizedBox(height: 8),
                TextField(controller: baseCtrl, decoration: InputDecoration(labelText: l10n.directBaseUrl, hintText: 'https://api.deepseek.com/v1')),
                const SizedBox(height: 8),
                TextField(controller: keyCtrl, decoration: InputDecoration(labelText: l10n.directApiKey), obscureText: true),
                const SizedBox(height: 8),
                InputDecorator(
                  decoration: InputDecoration(labelText: l10n.directProtocol),
                  child: Text(l10n.directProtocolOpenAi, style: Theme.of(ctx).textTheme.bodyMedium),
                ),
                const SizedBox(height: 8),
                TextField(controller: modelsCtrl, decoration: InputDecoration(labelText: l10n.directModels, hintText: 'deepseek-chat, deepseek-reasoner')),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton.icon(
                    onPressed: fetching
                        ? null
                        : () async {
                            final baseUrl = baseCtrl.text.trim();
                            if (baseUrl.isEmpty) {
                              toast(l10n.directNeedProvider);
                              return;
                            }
                            setDialogState(() => fetching = true);
                            try {
                              final models = await ref
                                  .read(directModelCatalogProvider)
                                  .fetchChatModels(baseUrl: baseUrl, apiKey: keyCtrl.text.trim());
                              if (models.isEmpty) {
                                toast(l10n.directFetchEmpty);
                              } else {
                                modelsCtrl.text = models.join(', ');
                              }
                            } on Object {
                              toast(l10n.directFetchFailed);
                            } finally {
                              if (ctx.mounted) setDialogState(() => fetching = false);
                            }
                          },
                    icon: fetching
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.cloud_download_outlined, size: 18),
                    label: Text(l10n.directFetchModels),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: imageModelCtrl,
                  decoration: InputDecoration(labelText: l10n.directImageModel, hintText: 'gpt-image-1', helperText: l10n.directImageModelHint),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.directCancel)),
            FilledButton(
              onPressed: () async {
                final models = modelsCtrl.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
                final id = existing?.id ?? 'p_${DateTime.now().microsecondsSinceEpoch}';
                await ref.read(directProvidersProvider.notifier).upsert(DirectProvider(
                      id: id,
                      displayName: nameCtrl.text.trim(),
                      baseUrl: baseCtrl.text.trim(),
                      apiKey: keyCtrl.text.trim(),
                      protocol: DirectProtocol.openaiCompatible,
                      models: models,
                      imageModel: imageModelCtrl.text.trim(),
                    ));
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(l10n.directSave),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDelete(BuildContext context, WidgetRef ref, DirectProvider p) {
    final l10n = context.l10n;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.directDelete),
        content: Text(l10n.directConfirmDelete),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.directCancel)),
          FilledButton(
            onPressed: () async {
              await ref.read(directProvidersProvider.notifier).remove(p.id);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text(l10n.directDelete),
          ),
        ],
      ),
    );
  }
}
