import 'package:flutter_test/flutter_test.dart';
import 'package:mops/core/auth/inapp_login.dart';

void main() {
  group('sessionCookieSignature', () {
    test('берёт только сессионные cookie', () {
      const String cookies =
          'VISITOR_INFO1_LIVE=abc; SAPISID=xyz; SIDCC=zzz; sp_dc=qqq; NID=1';
      expect(sessionCookieSignature(cookies), 'SAPISID=xyz; sp_dc=qqq');
    });

    test('посторонние cookie на подпись не влияют', () {
      expect(
        sessionCookieSignature('SAPISID=xyz; VISITOR_INFO1_LIVE=one'),
        sessionCookieSignature('SAPISID=xyz; VISITOR_INFO1_LIVE=two'),
      );
    });

    test('смена аккаунта меняет подпись', () {
      expect(
        sessionCookieSignature('SAPISID=old'),
        isNot(sessionCookieSignature('SAPISID=new')),
      );
    });

    test('без сессии подпись пустая', () {
      expect(sessionCookieSignature('VISITOR_INFO1_LIVE=abc'), isEmpty);
      expect(sessionCookieSignature(''), isEmpty);
    });
  });

  group('cookieScopeUrls', () {
    test('добавляет родительские домены входа и cookie', () {
      final List<String> urls = cookieScopeUrls(
        'https://accounts.google.com/ServiceLogin?service=youtube',
        'https://music.youtube.com',
      );
      expect(urls, contains('https://google.com'));
      expect(urls, contains('https://youtube.com'));
      expect(urls, contains('https://music.youtube.com'));
    });

    test('двусоставный домен не разваливается', () {
      final List<String> urls = cookieScopeUrls(
        'https://accounts.spotify.com/login',
        'https://open.spotify.com',
      );
      expect(urls, contains('https://spotify.com'));
      expect(urls, isNot(contains('https://com')));
    });
  });
}
