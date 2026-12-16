import 'package:questrace_flutter/shared/widgets/app_dropdown.dart';
import '../../shared/widgets/pair_relay.dart';
import '../../app/appearance.dart';
import '../../app/theme_presets.dart';
import '../../shared/widgets/lan_computer_picker.dart';
import '../profile/profile_card.dart';
import '../../core/update/update_preferences.dart';
import '../update/update_check.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/config/effective_api_base_url.dart';
import '../../core/storage/app_settings_controller.dart';
import '../../shared/widgets/appearance_card.dart';
import '../../shared/widgets/server_status_card.dart';
import '../auth/auth_controller.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});
  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final _address = TextEditingController();
  String? _lastAddress;
  bool _saving = false;
  String? _error;
  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(effectiveApiBaseUrlProvider);
    if (_lastAddress != current) {
      _address.text = current;
      _lastAddress = current;
      _error = null;
    }
    final colors = Theme.of(context).colorScheme;
    final prefs = ref.watch(appearanceProvider);
    final preferences = Card(
      child: Column(
        children: [
          ListTile(
            leading: Icon(Icons.palette_outlined, color: colors.primary),
            title: const Text('外观'),
            subtitle: Text(
              flutterThemeCatalog[prefs.preset]!['label'] as String,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _showSettings(const AppearanceCard()),
          ),
          const Divider(height: 1, indent: 56),
          ListTile(
            leading: Icon(Icons.quiz_outlined, color: colors.primary),
            title: const Text('题库每页题数'),
            trailing: AppDropdown<int>(
              compact: true,
              value: ref.watch(appSettingsControllerProvider).bankPageSize,
              items: [
                for (final size in bankPageSizes)
                  DropdownMenuItem(value: size, child: Text('$size 题')),
              ],
              onChanged: (size) {
                if (size != null) {
                  ref
                      .read(appSettingsControllerProvider.notifier)
                      .setBankPageSize(size);
                }
              },
            ),
          ),
          const Divider(height: 1, indent: 56),
          ExpansionTile(
            leading: Icon(Icons.computer_outlined, color: colors.primary),
            shape: const Border(),
            collapsedShape: const Border(),
            title: const Text('电脑连接'),
            subtitle: Text(
              current.isEmpty ? '尚未连接' : current,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            childrenPadding: const EdgeInsets.all(20),
            children: [
              const Text('切换电脑将退出当前账户。每台电脑的草稿会分别保留。'),
              LanComputerPicker(
                onConnected: () {
                  setState(() {
                    _address.text = ref.read(effectiveApiBaseUrlProvider);
                    _error = null;
                  });
                },
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _address,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: '电脑服务地址',
                  hintText: 'http://192.168.1.10:8080',
                  errorText: _error,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? '正在验证连接…' : '验证并连接'),
              ),
            ],
          ),
          const Divider(height: 1, indent: 56),
          ListTile(
            leading: Icon(Icons.dns_outlined, color: colors.primary),
            title: const Text('服务与索引'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _showSettings(const ServerStatusCard()),
          ),
        ],
      ),
    );
    final updates = Card(
      child: Column(
        children: [
          SwitchListTile(
            secondary: Icon(Icons.autorenew, color: colors.primary),
            title: const Text('自动检查更新'),
            value: ref.watch(autoUpdateProvider),
            onChanged: ref.read(autoUpdateProvider.notifier).setEnabled,
          ),
          const Divider(height: 1, indent: 56),
          ListTile(
            leading: Icon(Icons.system_update_alt, color: colors.primary),
            title: const Text('检查更新'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => checkForUpdates(context, ref, manual: true),
          ),
        ],
      ),
    );
    final logout = Center(
      child: TextButton.icon(
        style: TextButton.styleFrom(foregroundColor: colors.error),
        icon: const Icon(Icons.logout),
        label: const Text('退出当前账户'),
        onPressed: () async {
          await ref.read(authControllerProvider.notifier).logout();
          if (context.mounted) context.go('/auth');
        },
      ),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('我的')),
      body: LayoutBuilder(
        builder: (context, box) {
          final wide =
              box.maxWidth >= MediaQuery.textScalerOf(context).scale(760);
          return ListView(
            padding: const EdgeInsets.all(16),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 20,
                  children: [
                    Expanded(
                      child: Column(
                        spacing: 16,
                        children: [const ProfileCard(), logout],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        spacing: 16,
                        children: [preferences, updates],
                      ),
                    ),
                  ],
                )
              else ...[
                const ProfileCard(),
                const SizedBox(height: 16),
                preferences,
                const SizedBox(height: 16),
                updates,
              ],
              const SizedBox(height: 20),
              if (!wide) logout,
            ],
          );
        },
      ),
    );
  }

  Future<void> _showSettings(Widget content) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    useRootNavigator: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: content,
      ),
    ),
  );

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(appSettingsControllerProvider.notifier)
          .setApiBaseUrlOverride(
            _address.text,
            confirmPair: (code) => confirmRelay(context, code),
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('已连接 ${ref.read(effectiveApiBaseUrlProvider)}'),
          ),
        );
        context.go('/auth');
      }
    } catch (_) {
      if (mounted) setState(() => _error = '连接失败，请检查完整地址、电脑程序与局域网。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}
