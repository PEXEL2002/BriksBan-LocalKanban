import 'package:briksban/data/config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parseEnv: komentarze, puste linie, cudzysłowy, = w wartości', () {
    final env = parseEnv('# komentarz\n\nAPI_BASE_URL=http://a:8000/\n'
        'API_BASE_URL_ANDROID = "http://10.0.2.2:8000"\nX=a=b\nbez_rownasia\n');
    expect(env, {
      'API_BASE_URL': 'http://a:8000/',
      'API_BASE_URL_ANDROID': 'http://10.0.2.2:8000',
      'X': 'a=b',
    });
    expect(trimUrl(env['API_BASE_URL']!), 'http://a:8000');
  });
}
