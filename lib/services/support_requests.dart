import 'package:uuid/uuid.dart';

import 'device_connection.dart';

typedef SupportRequestPost =
    Future<Map<String, dynamic>> Function(
      String route,
      Map<String, dynamic> body,
    );

class SupportRequestSummary {
  final String id;
  final String kind;
  final String title;
  final String status;
  final int revision;
  final DateTime createdAt;
  final DateTime updatedAt;

  const SupportRequestSummary({
    required this.id,
    required this.kind,
    required this.title,
    required this.status,
    required this.revision,
    required this.createdAt,
    required this.updatedAt,
  });

  factory SupportRequestSummary.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final kind = json['kind']?.toString().trim() ?? '';
    final title = json['title']?.toString().trim() ?? '';
    final status = json['status']?.toString().trim() ?? '';
    final revision = int.tryParse(json['revision']?.toString() ?? '');
    final createdAt = DateTime.tryParse(json['created_at']?.toString() ?? '');
    final updatedAt = DateTime.tryParse(json['updated_at']?.toString() ?? '');
    if (id.isEmpty ||
        title.isEmpty ||
        !const {'media', 'problem', 'message'}.contains(kind) ||
        !const {'open', 'in_progress', 'waiting_customer', 'closed'}.contains(
          status,
        ) ||
        revision == null ||
        revision < 1 ||
        createdAt == null ||
        updatedAt == null) {
      throw const FormatException('Invalid support request summary.');
    }
    return SupportRequestSummary(
      id: id,
      kind: kind,
      title: title,
      status: status,
      revision: revision,
      createdAt: createdAt.toUtc(),
      updatedAt: updatedAt.toUtc(),
    );
  }
}

class SupportRequestReply {
  final String id;
  final String body;
  final String authorKind;
  final bool isPublic;
  final DateTime createdAt;
  const SupportRequestReply({
    required this.id,
    required this.body,
    required this.authorKind,
    required this.isPublic,
    required this.createdAt,
  });

  factory SupportRequestReply.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final body = json['body']?.toString().trim() ?? '';
    final authorKind = json['author_kind']?.toString().trim() ?? '';
    final isPublic = json['public'] == true;
    final createdAt = DateTime.tryParse(json['created_at']?.toString() ?? '');
    if (id.isEmpty ||
        body.isEmpty ||
        !const {'household', 'admin'}.contains(authorKind) ||
        createdAt == null) {
      throw const FormatException('Invalid support reply.');
    }
    return SupportRequestReply(
      id: id,
      body: body,
      authorKind: authorKind,
      isPublic: isPublic,
      createdAt: createdAt.toUtc(),
    );
  }
}

class SupportRequestDetails {
  final SupportRequestSummary request;
  final List<SupportRequestReply> replies;
  final bool limited;
  const SupportRequestDetails({
    required this.request,
    required this.replies,
    required this.limited,
  });
}

class SupportRequestPage {
  final List<SupportRequestSummary> items;
  final String? nextCursor;
  const SupportRequestPage({required this.items, required this.nextCursor});
}

class SupportRequestsService {
  SupportRequestsService({DeviceConnection? connection, SupportRequestPost? post})
    : connection = connection ?? DeviceConnection.instance,
      _postOverride = post;
  final DeviceConnection connection;
  final SupportRequestPost? _postOverride;

  Future<Map<String, dynamic>> _post(
    String route,
    Map<String, dynamic> body,
  ) async {
    final delegated = _postOverride;
    if (delegated != null) {
      return delegated(route, body);
    }
    await connection.start();
    final key = connection.connectionKey;
    if (key.isEmpty || !connection.isConnected) {
      throw StateError('Device connection is unavailable.');
    }
    final result = await connection.postDevice(
      route,
      body,
      expectedConnection: key,
    );
    if (connection.connectionKey != key) {
      throw StateError('Device connection changed.');
    }
    return result;
  }

  Future<void> create({
    required String kind,
    required String title,
    required String body,
  }) async {
    final normalizedKind = kind.trim().toLowerCase();
    if (!const {'media', 'problem', 'message'}.contains(normalizedKind)) {
      throw const FormatException('Choose a valid request category.');
    }
    final normalizedTitle = title.trim();
    final normalizedBody = body.trim();
    if (normalizedTitle.isEmpty || normalizedBody.isEmpty) {
      throw const FormatException('Title and message are required.');
    }
    final payload = {
      'requestId': const Uuid().v4(),
      'kind': normalizedKind,
      'title': normalizedTitle,
      'body': normalizedBody,
    };
    final response = await _post('/api/device/support/create', payload);
    if (response['accepted'] != true) {
      throw const FormatException('Request submission was not accepted.');
    }
  }

  Future<SupportRequestPage> list({String? cursor}) async {
    final response = await _post('/api/device/support/list', {
      if (cursor != null && cursor.trim().isNotEmpty) 'cursor': cursor.trim(),
    });
    final itemsRaw = response['items'];
    if (itemsRaw is! List) {
      throw const FormatException('Invalid support request list.');
    }
    final items = <SupportRequestSummary>[
      for (final item in itemsRaw)
        if (item is Map)
          SupportRequestSummary.fromJson(Map<String, dynamic>.from(item)),
    ];
    return SupportRequestPage(
      items: items,
      nextCursor: response['nextCursor']?.toString(),
    );
  }

  Future<SupportRequestDetails> detail(String requestId) async {
    final id = requestId.trim();
    if (id.isEmpty) {
      throw const FormatException('Request ID is required.');
    }
    final response = await _post('/api/device/support/detail', {
      'requestId': id,
    });
    final requestRaw = response['request'];
    final repliesRaw = response['replies'];
    if (requestRaw is! Map || repliesRaw is! List) {
      throw const FormatException('Invalid support request details.');
    }
    final request = SupportRequestSummary.fromJson(
      Map<String, dynamic>.from(requestRaw),
    );
    final replies = <SupportRequestReply>[
      for (final reply in repliesRaw)
        if (reply is Map)
          SupportRequestReply.fromJson(Map<String, dynamic>.from(reply)),
    ];
    return SupportRequestDetails(
      request: request,
      replies: replies,
      limited: response['limited'] == true,
    );
  }

  Future<void> reply({
    required String requestId,
    required String body,
  }) async {
    final id = requestId.trim();
    final text = body.trim();
    if (id.isEmpty || text.isEmpty) {
      throw const FormatException('Reply text is required.');
    }
    final response = await _post('/api/device/support/reply', {
      'requestId': id,
      'messageId': const Uuid().v4(),
      'body': text,
    });
    if (response['accepted'] != true) {
      throw const FormatException('Reply was not accepted.');
    }
  }
}
