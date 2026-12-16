import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';

String fingerprint(X509Certificate certificate) =>
    sha256.convert(certificate.der).toString();

String pairCode(String pin) => List.generate(
  4,
  (i) => pin.substring(i * 4, i * 4 + 4).toUpperCase(),
).join(' ');

// No platform roots or alternate host can override the confirmed certificate.
IOHttpClientAdapter relayAdapter(Uri endpoint, String pin) =>
    IOHttpClientAdapter(
      createHttpClient: () {
        final client =
            HttpClient(context: SecurityContext(withTrustedRoots: false))
              ..idleTimeout = const Duration(seconds: 5)
              ..badCertificateCallback = (cert, host, port) =>
                  host == endpoint.host &&
                  port == endpoint.port &&
                  fingerprint(cert) == pin;
        return client;
      },
    );

Future<String> probePin(Uri url) async {
  final socket = await SecureSocket.connect(
    url.host,
    url.port,
    context: SecurityContext(withTrustedRoots: false),
    onBadCertificate: (_) => true,
    timeout: const Duration(seconds: 8),
  );
  try {
    final cert = socket.peerCertificate;
    if (cert == null) throw const FormatException('无法验证电脑证书');
    return fingerprint(cert);
  } finally {
    socket.destroy();
  }
}

Future<void> verifyRelay(
  Uri url,
  String pin,
  String device,
  String dataset,
) async {
  final probe = Dio(
    BaseOptions(
      followRedirects: false,
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 8),
    ),
  )..httpClientAdapter = relayAdapter(url, pin);
  try {
    final response = await probe.get('$url/api/v1/system/status');
    final data = response.data['data'];
    if (data['mode'] != 'relay' ||
        data['dataset_id'] != dataset ||
        data['discovery']['device_id'] != device) {
      throw const FormatException('中转设备身份不一致');
    }
    if (data['revoked'] == true || data['relay_ready'] != true) {
      throw const FormatException('中转服务尚未就绪，请查看电脑同步状态');
    }
  } finally {
    probe.close(force: true);
  }
}
