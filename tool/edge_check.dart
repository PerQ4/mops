// Проверка: пускает ли Google-фронтенд по SNI googlevideo с «чужого» IP.
import 'dart:io';

Future<void> main() async {
  const List<String> edges = <String>[
    '142.251.155.4',
    '74.125.131.132',
    '172.217.115.4',
    '142.251.151.4',
  ];
  const String host = 'redirector.googlevideo.com';
  for (final String edge in edges) {
    try {
      final Socket raw = await Socket.connect(
        edge,
        443,
        timeout: const Duration(seconds: 6),
      );
      final SecureSocket tls = await SecureSocket.secure(raw, host: host);
      tls.write(
        'GET / HTTP/1.1\r\nHost: $host\r\nConnection: close\r\n\r\n',
      );
      await tls.flush();
      final List<int> head = await tls
          .take(1)
          .expand((List<int> c) => c)
          .toList()
          .timeout(const Duration(seconds: 6));
      final String line = String.fromCharCodes(head);
      stdout.writeln('$edge -> ${line.split('\r\n').first}');
      tls.destroy();
    } on Object catch (e) {
      stdout.writeln('$edge -> ERR $e');
    }
  }
}
