// Сравнение ответов DoH для конкретного googlevideo-хоста.
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  const String host = 'rr5---sn-oxuctoxu-n8vl.googlevideo.com';
  const List<String> endpoints = <String>[
    'https://1.1.1.1/dns-query?name=',
    'https://8.8.8.8/resolve?name=',
    'https://dns.google/resolve?name=',
    'https://9.9.9.9:5053/dns-query?name=',
  ];
  for (final String endpoint in endpoints) {
    try {
      final String body = await HttpOverrides.runWithHttpOverrides(
        () async {
          final HttpClient client = HttpClient()
            ..connectionTimeout = const Duration(seconds: 5);
          try {
            final HttpClientRequest request = await client.getUrl(
              Uri.parse('$endpoint$host&type=A'),
            );
            request.headers.set('Accept', 'application/dns-json');
            final HttpClientResponse response = await request.close();
            return response.transform(utf8.decoder).join();
          } finally {
            client.close(force: true);
          }
        },
        _Direct(),
      );
      final Object? decoded = jsonDecode(body);
      final Object? answer = decoded is Map ? decoded['Answer'] : null;
      final List<String> ips = <String>[];
      if (answer is List) {
        for (final Object? entry in answer) {
          if (entry is Map && entry['data'] is String) {
            ips.add(entry['data'] as String);
          }
        }
      }
      stdout.writeln('${endpoint.split('/')[2]} -> ${ips.join(", ")}');
    } on Object catch (e) {
      stdout.writeln('${endpoint.split('/')[2]} -> ERR $e');
    }
  }
  // Системный DNS
  try {
    final List<InternetAddress> sys = await InternetAddress.lookup(host);
    stdout.writeln('system -> ${sys.map((a) => a.address).join(", ")}');
  } on Object catch (e) {
    stdout.writeln('system -> ERR $e');
  }
}

class _Direct extends HttpOverrides {}
