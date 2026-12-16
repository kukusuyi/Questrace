import 'package:questrace_flutter/shared/widgets/app_dropdown.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../shared/widgets/subject_picker.dart';
import '../auth/auth_controller.dart';

final userProfileProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  ref.watch(authControllerProvider.select((state) => state.session));
  final response = await ref
      .watch(apiClientProvider)
      .get<Map<String, dynamic>>('/api/v1/users/me');
  return response.data ?? {};
});

class ProfileCard extends ConsumerStatefulWidget {
  const ProfileCard({super.key});
  @override
  ConsumerState<ProfileCard> createState() => _ProfileCardState();
}

class _ProfileCardState extends ConsumerState<ProfileCard> {
  String? stage;
  bool busy = false;
  String? error;
  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(userProfileProvider);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      color: colors.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: profile.when(
          loading: () => const LinearProgressIndicator(),
          error: (e, s) => TextButton(
            onPressed: () => ref.invalidate(userProfileProvider),
            child: const Text('个人信息加载失败，点击重试'),
          ),
          data: (data) {
            final saved = data['education_stage'] as String? ?? 'university';
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 26,
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                      child: const Icon(Icons.person_outline_rounded, size: 30),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            data['username'] as String? ?? '个人信息',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: colors.onPrimaryContainer,
                            ),
                          ),
                          if ((data['email'] ?? '') != '')
                            Text(
                              data['email'] as String,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colors.onPrimaryContainer,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                AppDropdown<String>(
                  key: ValueKey(stage ?? saved),
                  value: stage ?? saved,
                  decoration: const InputDecoration(labelText: '当前学习阶段'),
                  items: const [
                    DropdownMenuItem(value: 'university', child: Text('大学')),
                    DropdownMenuItem(value: 'highschool', child: Text('高中')),
                  ],
                  onChanged: busy
                      ? null
                      : (value) => setState(() => stage = value),
                ),

                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (stage != null && stage != saved) ...[
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: busy
                        ? null
                        : () async {
                            setState(() {
                              busy = true;
                              error = null;
                            });
                            try {
                              await ref
                                  .read(apiClientProvider)
                                  .put(
                                    '/api/v1/users/me',
                                    data: {'education_stage': stage},
                                  );
                              if (!mounted) return;
                              ref.invalidate(userProfileProvider);
                              ref.invalidate(subjectCatalogProvider);
                              if (mounted) {
                                setState(() => stage = null);
                                ScaffoldMessenger.of(this.context).showSnackBar(
                                  const SnackBar(content: Text('学习阶段已保存')),
                                );
                              }
                            } catch (e) {
                              if (mounted) {
                                setState(() => error = describeError(e));
                              }
                            } finally {
                              if (mounted) setState(() => busy = false);
                            }
                          },
                    child: Text(busy ? '正在保存…' : '保存学习阶段'),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
