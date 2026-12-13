import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/services.dart' show rootBundle;

import 'sync_service.dart';

/// Zwraca adres API bez końcowych ukośników.
///
/// Kolejność źródeł: `--dart-define=API_BASE_URL=…`, potem asset `.env`
/// (na Androidzie najpierw `API_BASE_URL_ANDROID`), na końcu
/// [SyncService.defaultServerUrl].
Future<String> loadApiBaseUrl() async {
  const defined = String.fromEnvironment('API_BASE_URL');
  if (defined.isNotEmpty) return trimUrl(defined);
  String raw;
  try {
    raw = await rootBundle.loadString('.env');
  } catch (_) {
    raw = ''; // brak pliku w paczce: zostaje adres domyślny
  }
  final env = parseEnv(raw);
  final url = (Platform.isAndroid ? env['API_BASE_URL_ANDROID'] : null) ?? env['API_BASE_URL'];
  return trimUrl(url ?? SyncService.defaultServerUrl);
}

/// Obcina białe znaki i końcowe `/` z adresu [u].
String trimUrl(String u) => u.trim().replaceAll(RegExp(r'/+$'), '');

/// Cudzysłów (`"` lub `'`) na początku lub końcu wartości.
final _quotes = RegExp(r'''^["']|["']$''');

/// Parsuje zawartość pliku `.env` ([source]) do mapy klucz -> wartość.
///
/// Pomija puste linie, komentarze `#` i linie bez `=`; zdejmuje cudzysłowy z wartości.
Map<String, String> parseEnv(String source) => {
      for (final line in LineSplitter.split(source))
        if (!line.trimLeft().startsWith('#') && line.contains('='))
          line.substring(0, line.indexOf('=')).trim():
              line.substring(line.indexOf('=') + 1).trim().replaceAll(_quotes, ''),
    };
