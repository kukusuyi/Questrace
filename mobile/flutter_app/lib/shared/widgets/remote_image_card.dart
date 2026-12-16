import 'dart:typed_data';
import 'package:dio/dio.dart';
import '../../core/network/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/effective_api_base_url.dart';
import '../utils/remote_url.dart';
import '../../core/storage/auth_session_repository.dart';

final _relayImage = FutureProvider.autoDispose.family<Uint8List, String>((
  ref,
  url,
) async {
  ref.watch(authSessionRepositoryProvider);
  final result = await ref
      .watch(apiClientProvider)
      .get<List<int>>(url, options: Options(responseType: ResponseType.bytes));
  return Uint8List.fromList(result.data!);
});

class _PinnedImage extends ConsumerWidget {
  const _PinnedImage(this.url, this.fit, {this.height});
  final String url;
  final BoxFit fit;
  final double? height;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref
        .watch(_relayImage(url))
        .when(
          loading: () => SizedBox(
            height: height,
            child: const Center(child: CircularProgressIndicator()),
          ),
          error: (_, _) => TextButton.icon(
            onPressed: () => ref.invalidate(_relayImage(url)),
            icon: const Icon(Icons.refresh),
            label: const Text('重试加载原图'),
          ),
          data: (bytes) => Image.memory(
            bytes,
            fit: fit,
            height: height,
            width: double.infinity,
          ),
        );
  }
}

class RemoteImageCard extends ConsumerWidget {
  const RemoteImageCard({super.key, required this.imageUrl, this.height = 220});

  final String imageUrl;
  final double height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final apiBaseUrl = ref.watch(effectiveApiBaseUrlProvider);
    final resolvedUrl = resolveRemoteUrl(imageUrl, apiBaseUrl);

    final token = ref.watch(authSessionRepositoryProvider).readToken();
    final headers =
        Uri.tryParse(resolvedUrl)?.origin == Uri.tryParse(apiBaseUrl)?.origin &&
            token != null
        ? {'Authorization': 'Bearer $token'}
        : <String, String>{};
    if (resolvedUrl.isEmpty) {
      return const SizedBox.shrink();
    }

    return Card(
      child: InkWell(
        onTap: () => _openPreview(context, resolvedUrl, headers),
        borderRadius: BorderRadius.circular(24),
        child: Stack(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Hero(
                tag: resolvedUrl,
                child: ref.watch(serverStorageKeyProvider).startsWith('relay:')
                    ? _PinnedImage(resolvedUrl, BoxFit.cover, height: height)
                    : Image.network(
                        resolvedUrl,
                        headers: headers,
                        height: height,
                        width: double.infinity,
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stackTrace) {
                          return Container(
                            height: height,
                            width: double.infinity,
                            color: Theme.of(
                              context,
                            ).colorScheme.surfaceContainerHighest,
                            padding: const EdgeInsets.all(20),
                            alignment: Alignment.center,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.broken_image_outlined,
                                  size: 32,
                                ),
                                const SizedBox(height: 12),
                                const Text('图片预览加载失败'),
                                const SizedBox(height: 8),
                                Text(
                                  resolvedUrl,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ),
            Positioned(
              right: 12,
              bottom: 12,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.zoom_in_outlined,
                        color: Theme.of(context).colorScheme.surface,
                        size: 16,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '点击预览',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.surface,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openPreview(
    BuildContext context,
    String imageUrl,
    Map<String, String> headers,
  ) {
    return Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        barrierDismissible: true,
        barrierColor: Colors.black.withValues(alpha: 0.88),
        pageBuilder: (context, animation, secondaryAnimation) {
          return _ImagePreviewPage(imageUrl: imageUrl, headers: headers);
        },
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(opacity: animation, child: child);
        },
      ),
    );
  }
}

class _ImagePreviewPage extends ConsumerWidget {
  const _ImagePreviewPage({required this.imageUrl, required this.headers});

  final String imageUrl;
  final Map<String, String> headers;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                child: Container(color: Colors.transparent),
              ),
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Hero(
                  tag: imageUrl,
                  child: InteractiveViewer(
                    minScale: 0.8,
                    maxScale: 4,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child:
                          ref
                              .watch(serverStorageKeyProvider)
                              .startsWith('relay:')
                          ? _PinnedImage(imageUrl, BoxFit.contain)
                          : Image.network(
                              imageUrl,
                              headers: headers,
                              fit: BoxFit.contain,
                            ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 12,
              right: 12,
              child: IconButton.filledTonal(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
