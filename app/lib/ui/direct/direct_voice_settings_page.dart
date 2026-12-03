// 直连实时语音配置页：编辑接入点 / 凭据 / 模型，持久化走 [directRealtimeSettingsProvider]
// （凭据进安全存储）。未配置时通话自动回落，见 [DirectRealtimeConversation]。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../direct/direct_voice_settings.dart';
import '../../l10n/l10n.dart';

class DirectVoiceSettingsPage extends ConsumerStatefulWidget {
  const DirectVoiceSettingsPage({super.key});

  @override
  ConsumerState<DirectVoiceSettingsPage> createState() => _DirectVoiceSettingsPageState();
}

class _DirectVoiceSettingsPageState extends ConsumerState<DirectVoiceSettingsPage> {
  final _endpointCtrl = TextEditingController();
  final _appIdCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();
  bool _enabled = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final s = ref.read(directRealtimeSettingsProvider);
    _endpointCtrl.text = s.endpoint;
    _appIdCtrl.text = s.appId;
    _tokenCtrl.text = s.token;
    _modelCtrl.text = s.model;
    _enabled = s.enabled;
  }

  @override
  void dispose() {
    _endpointCtrl.dispose();
    _appIdCtrl.dispose();
    _tokenCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref.read(directRealtimeSettingsProvider.notifier).update(DirectRealtimeConfig(
            enabled: _enabled,
            endpoint: _endpointCtrl.text.trim(),
            appId: _appIdCtrl.text.trim(),
            token: _tokenCtrl.text.trim(),
            model: _modelCtrl.text.trim(),
          ));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.directVoiceSaved)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final settings = ref.watch(directRealtimeSettingsProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.directVoiceRealtime)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: (settings.configured ? Colors.green : Colors.orange).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              settings.configured ? l10n.directVoiceConfigured : l10n.directVoiceNotConfigured,
              style: TextStyle(color: settings.configured ? Colors.green.shade700 : Colors.orange.shade800),
            ),
          ),
          const SizedBox(height: 8),
          Text(l10n.directVoiceFallback, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 16),
          SwitchListTile(
            title: Text(l10n.directVoiceEnable),
            value: _enabled,
            onChanged: (v) => setState(() => _enabled = v),
            contentPadding: EdgeInsets.zero,
          ),
          TextField(
            controller: _endpointCtrl,
            decoration: InputDecoration(labelText: l10n.directVoiceEndpoint, hintText: 'wss://…', border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: TextField(controller: _appIdCtrl, decoration: InputDecoration(labelText: l10n.directVoiceAppId, border: const OutlineInputBorder()))),
              const SizedBox(width: 8),
              Expanded(child: TextField(controller: _modelCtrl, decoration: InputDecoration(labelText: l10n.directVoiceModel, border: const OutlineInputBorder()))),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _tokenCtrl,
            obscureText: true,
            decoration: InputDecoration(labelText: l10n.directVoiceToken, border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save),
            label: Text(l10n.directVoiceSave),
          ),
        ],
      ),
    );
  }
}
