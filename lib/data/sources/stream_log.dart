import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../local/lyrics_cache.dart' show appDataDirectory;

/// Журнал получения потока.
///
/// `debugPrint` в release-сборке некуда писать: консоли у оконного
/// приложения нет, и по «трек не загружается» причину не увидеть. Поэтому
/// строки `[Поток]` дублируются в небольшой файл в каталоге данных
/// приложения — его можно открыть и посмотреть, что отвечали клиенты.
///
/// Файл ограничен: при превышении размера он переписывается заново, чтобы не
/// расти бесконечно. Запись идёт в фоне и никогда не роняет получение потока.
class StreamLog {
  StreamLog._();

  /// Имя файла в каталоге данных приложения.
  static const String fileName = 'stream.log';

  /// Предел размера, после которого журнал начинается заново.
  static const int maxBytes = 64 * 1024;

  static bool _writing = false;
  static final List<String> _pending = <String>[];

  /// Пишет строку в консоль (если она есть) и в файл журнала.
  static void log(String message) {
    debugPrint(message);
    _pending.add(
      '${DateTime.now().toIso8601String().substring(11, 23)} $message',
    );
    // Оставляем только последние строки: журнал нужен «на сейчас», а не
    // история за неделю.
    if (_pending.length > 200) {
      _pending.removeRange(0, _pending.length - 200);
    }
    if (_writing) return;
    unawaited(_flush());
  }

  static Future<void> _flush() async {
    _writing = true;
    try {
      final Directory dir = await appDataDirectory();
      final File file = File('${dir.path}${Platform.pathSeparator}$fileName');
      final List<String> lines = List<String>.of(_pending);
      _pending.clear();
      if (file.existsSync() && file.lengthSync() > maxBytes) {
        file.writeAsStringSync('');
      }
      await file.writeAsString('${lines.join('\n')}\n', mode: FileMode.append);
    } on Object {
      // Журнал — не повод ломать воспроизведение.
    } finally {
      _writing = false;
      if (_pending.isNotEmpty) unawaited(_flush());
    }
  }
}
