import 'package:questrace_flutter/shared/widgets/app_dropdown.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_exception.dart';
import '../../features/question_review/ai_repository.dart';

class AIModelSelectorCard extends ConsumerStatefulWidget {
  const AIModelSelectorCard({
    super.key,
    required this.providerName,
    required this.onConfirm,
    this.confirmLabel = '生成分析建议',
  });

  final String providerName;
  final String confirmLabel;
  final void Function(String provider, String model) onConfirm;

  @override
  ConsumerState<AIModelSelectorCard> createState() =>
      _AIModelSelectorCardState();
}

class _AIModelSelectorCardState extends ConsumerState<AIModelSelectorCard> {
  List<String> _providers = [];
  List<String> _models = [];
  String? _provider;
  String? _model;
  String? _error;
  bool _loading = true;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _loadProviders();
  }

  Future<void> _loadProviders() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await ref.read(aiRepositoryProvider).listProviders();
      if (!mounted) return;
      final names = response.list
          .map((p) => p.providerName.trim())
          .where((name) => name.isNotEmpty)
          .toSet()
          .toList();
      setState(() {
        _providers = names;
        _loading = false;
      });
      if (names.contains(widget.providerName)) {
        await _loadModels(widget.providerName);
      } else if (names.length == 1) {
        await _loadModels(names.single);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = describeError(e);
        });
      }
    }
  }

  Future<void> _loadModels(String provider) async {
    final request = ++_request;
    setState(() {
      _provider = provider;
      _models = [];
      _model = null;
      _error = null;
      _loading = true;
    });
    try {
      final response = await ref
          .read(aiRepositoryProvider)
          .listProviderModels(provider);
      if (!mounted || request != _request) return;
      if (response.providerName != provider) {
        throw const FormatException('模型列表与服务商不匹配');
      }
      _models = response.list
          .map((m) => m.modelName.trim())
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      if (_models.isEmpty) _error = '该服务商暂无可选模型';
    } catch (e) {
      if (mounted && request == _request) _error = describeError(e);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _chooseModel() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ModelList(models: _models, selected: _model),
    );
    if (mounted && choice != null && _models.contains(choice)) {
      setState(() => _model = choice);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = _provider;
    final model = _model;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('AI 辅助分析', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 20),
        if (_providers.isNotEmpty) ...[
          AppDropdown<String>(
            key: ValueKey(provider),
            value: provider,
            decoration: const InputDecoration(labelText: '服务商'),
            items: [
              for (final name in _providers)
                DropdownMenuItem(
                  value: name,
                  child: Text(name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (name) {
              if (name != null && name != provider) _loadModels(name);
            },
          ),
          const SizedBox(height: 12),
        ],
        if (_loading)
          const LinearProgressIndicator()
        else if (_error != null) ...[
          Semantics(liveRegion: true, child: Text(_error!)),
          TextButton(
            onPressed: provider == null
                ? _loadProviders
                : () => _loadModels(provider),
            child: const Text('重试'),
          ),
        ] else if (_providers.isEmpty) ...[
          const Text('尚未配置模型服务商'),
          TextButton(onPressed: _loadProviders, child: const Text('重试')),
        ] else if (provider != null)
          OutlinedButton.icon(
            onPressed: _chooseModel,
            icon: const Icon(Icons.search),
            label: Text(model ?? '选择模型', overflow: TextOverflow.ellipsis),
          ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: provider == null || model == null
              ? null
              : () => widget.onConfirm(provider, model),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

class _ModelList extends StatefulWidget {
  const _ModelList({required this.models, required this.selected});
  final List<String> models;
  final String? selected;

  @override
  State<_ModelList> createState() => _ModelListState();
}

class _ModelListState extends State<_ModelList> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final results = widget.models
        .where((m) => m.toLowerCase().contains(_query))
        .toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: 0.8,
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: TextField(
                  decoration: const InputDecoration(
                    labelText: '搜索模型',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (value) =>
                      setState(() => _query = value.trim().toLowerCase()),
                ),
              ),
              Expanded(
                child: results.isEmpty
                    ? const Center(child: Text('没有匹配的模型'))
                    : ListView.builder(
                        key: ValueKey(_query),
                        itemCount: results.length,
                        itemBuilder: (context, index) {
                          final id = results[index];
                          return ListTile(
                            title: Text(id),
                            trailing: id == widget.selected
                                ? const Icon(Icons.check)
                                : null,
                            onTap: () => Navigator.pop(context, id),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
