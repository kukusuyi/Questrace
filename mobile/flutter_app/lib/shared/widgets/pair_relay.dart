import 'package:flutter/material.dart';

Future<bool> confirmRelay(BuildContext context, String code) async {
  if (!context.mounted) return false;
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('核对电脑配对码'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(code, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              const Text('请与电脑「设置 → 运行模式」中的配对码核对。'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('一致，连接'),
            ),
          ],
        ),
      ) ??
      false;
}
