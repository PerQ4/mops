import 'json_read.dart';

/// Сеть: режим экономии трафика.
class NetworkSettings {
  const NetworkSettings({this.lowDataMode = false});

  /// Режим низкого расхода трафика.
  ///
  /// Как `LowDataModeKey` в ArchiveTune, только без слежения за типом сети:
  /// решение всегда за пользователем (на десктопе лимитный интернет бывает и
  /// по Wi-Fi). Включённый режим понижает запрашиваемый размер обложек и
  /// крупные превью видео (`i.ytimg.com`) не запрашивает вовсе — см.
  /// `core/utils/artwork_urls.dart`.
  final bool lowDataMode;

  NetworkSettings copyWith({bool? lowDataMode}) {
    return NetworkSettings(lowDataMode: lowDataMode ?? this.lowDataMode);
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'lowDataMode': lowDataMode,
  };

  factory NetworkSettings.fromJson(Map<String, dynamic> json) {
    return NetworkSettings(
      lowDataMode: readBool(json['lowDataMode'], false),
    );
  }
}
