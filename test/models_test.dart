import 'package:flutter_test/flutter_test.dart';
import 'package:uqenio_ai/models/app_asset.dart';
import 'package:uqenio_ai/models/chat_message.dart';
import 'package:uqenio_ai/services/uqenio_api.dart';

void main() {
  group('ChatMessage', () {
    test('parses valid message and timestamp', () {
      final message = ChatMessage.fromJson({
        'id': 'm1',
        'role': 'assistant',
        'content': 'Cześć',
        'created_at': '2026-12-08T10:00:00Z',
      });
      expect(message.id, 'm1');
      expect(message.role, 'assistant');
      expect(message.content, 'Cześć');
      expect(message.isUser, isFalse);
    });

    test('handles missing optional fields', () {
      final message = ChatMessage.fromJson({'role': 'user', 'text': 'Test'});
      expect(message.content, 'Test');
      expect(message.isUser, isTrue);
    });
  });

  group('AppAsset', () {
    test('parses URL and text content', () {
      final asset = AppAsset.fromJson({
        'id': 'a1', 'kind': 'document', 'title': 'Raport',
        'url': 'https://example.com/report.pdf', 'text_content': 'Treść',
      });
      expect(asset.url, 'https://example.com/report.pdf');
      expect(asset.textContent, 'Treść');
    });
  });

  group('UqenioApi URL validation', () {
    test('normalizes trailing slash and strips query', () {
      expect(UqenioApi.normalizeBaseUrl('https://example.com/api/?x=1'), 'https://example.com/api');
    });

    test('rejects invalid schemes and credentials', () {
      expect(() => UqenioApi.normalizeBaseUrl('ftp://example.com'), throwsA(isA<ApiException>()));
      expect(() => UqenioApi.normalizeBaseUrl('https://user:pass@example.com'), throwsA(isA<ApiException>()));
    });
  });
}
