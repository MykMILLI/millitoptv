import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/support_requests.dart';

void main() {
  test('lists and parses support requests', () async {
    final service = SupportRequestsService(
      post: (route, body) async {
        expect(route, '/api/device/support/list');
        expect(body, isEmpty);
        return {
          'items': [
            {
              'id': 'req-1',
              'kind': 'problem',
              'title': 'Playback issue',
              'status': 'waiting_customer',
              'revision': 3,
              'created_at': '2025-01-01T00:00:00Z',
              'updated_at': '2025-01-01T01:00:00Z',
            },
          ],
          'nextCursor': null,
        };
      },
    );

    final page = await service.list();
    expect(page.items, hasLength(1));
    expect(page.items.first.id, 'req-1');
    expect(page.items.first.status, 'waiting_customer');
  });

  test('loads details and replies', () async {
    final service = SupportRequestsService(
      post: (route, body) async {
        expect(route, '/api/device/support/detail');
        expect(body['requestId'], 'req-1');
        return {
          'request': {
            'id': 'req-1',
            'kind': 'media',
            'title': 'Add channel',
            'status': 'open',
            'revision': 1,
            'created_at': '2025-01-01T00:00:00Z',
            'updated_at': '2025-01-01T01:00:00Z',
          },
          'replies': [
            {
              'id': 'msg-1',
              'body': 'We are reviewing this.',
              'author_kind': 'admin',
              'public': true,
              'created_at': '2025-01-01T02:00:00Z',
            },
          ],
          'limited': true,
        };
      },
    );

    final detail = await service.detail('req-1');
    expect(detail.request.kind, 'media');
    expect(detail.replies.single.authorKind, 'admin');
    expect(detail.limited, isTrue);
  });

  test('validates create payload and accepted response', () async {
    final service = SupportRequestsService(
      post: (route, body) async {
        expect(route, '/api/device/support/create');
        expect(body['kind'], 'problem');
        expect(body['title'], 'Need support');
        expect(body['body'], 'Please investigate.');
        expect(body['requestId'], isNotEmpty);
        return {'accepted': true};
      },
    );

    await service.create(
      kind: 'problem',
      title: 'Need support',
      body: 'Please investigate.',
    );
  });

  test('rejects malformed list response', () async {
    final service = SupportRequestsService(
      post: (route, body) async => {'items': 'wrong'},
    );
    expect(service.list(), throwsFormatException);
  });
}
