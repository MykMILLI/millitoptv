import 'dart:async';

import 'package:flutter/material.dart';

import '../services/remote_inbox.dart';
import '../services/support_requests.dart';
import '../theme/millitop_visual_theme.dart';

class MessageInbox extends StatefulWidget {
  final int profileId;
  const MessageInbox({super.key, required this.profileId});

  @override
  State<MessageInbox> createState() => _MessageInboxState();
}

class _MessageInboxState extends State<MessageInbox> {
  final requests = SupportRequestsService();
  List<SupportRequestSummary> supportRequests = const [];
  bool loadingRequests = false;
  String requestsError = '';

  @override
  void initState() {
    super.initState();
    unawaited(_loadRequests());
  }

  Future<void> _loadRequests() async {
    if (!mounted) {
      return;
    }
    setState(() {
      loadingRequests = true;
      requestsError = '';
    });
    try {
      final page = await requests.list();
      if (!mounted) {
        return;
      }
      setState(() => supportRequests = page.items);
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        requestsError = error.toString().replaceFirst('Bad state: ', '');
      });
    } finally {
      if (mounted) {
        setState(() => loadingRequests = false);
      }
    }
  }

  Future<void> _createRequest() async {
    var kind = 'problem';
    final title = TextEditingController();
    final body = TextEditingController();
    String localError = '';
    try {
      final created = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (context, setLocal) => AlertDialog(
            title: const Text('New support request'),
            content: SizedBox(
              width: 560,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: kind,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: const [
                      DropdownMenuItem(
                        value: 'problem',
                        child: Text('Problem'),
                      ),
                      DropdownMenuItem(
                        value: 'media',
                        child: Text('Media request'),
                      ),
                      DropdownMenuItem(
                        value: 'message',
                        child: Text('Message'),
                      ),
                    ],
                    onChanged: (value) =>
                        setLocal(() => kind = value ?? 'problem'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: title,
                    decoration: const InputDecoration(labelText: 'Title'),
                    maxLength: 160,
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: body,
                    decoration: const InputDecoration(labelText: 'Details'),
                    maxLength: 6000,
                    minLines: 4,
                    maxLines: 10,
                  ),
                  if (localError.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        localError,
                        style: const TextStyle(color: Colors.orangeAccent),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  try {
                    await requests.create(
                      kind: kind,
                      title: title.text,
                      body: body.text,
                    );
                    if (ctx.mounted) {
                      Navigator.pop(ctx, true);
                    }
                  } catch (error) {
                    if (ctx.mounted) {
                      setLocal(
                        () => localError = error
                            .toString()
                            .replaceFirst('FormatException: ', '')
                            .replaceFirst('Bad state: ', ''),
                      );
                    }
                  }
                },
                child: const Text('Submit request'),
              ),
            ],
          ),
        ),
      );
      if (created == true) {
        await _loadRequests();
      }
    } finally {
      title.dispose();
      body.dispose();
    }
  }

  String _requestStatusLabel(SupportRequestSummary item) =>
      switch (item.status) {
        'open' => 'Open',
        'in_progress' => 'In progress',
        'waiting_customer' => 'Waiting for your reply',
        'closed' => 'Closed',
        _ => item.status,
      };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Updates from your support team',
        style: TextStyle(fontSize: 34, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 12),
      ValueListenableBuilder<String>(
        valueListenable: RemoteInbox.instance.syncState,
        builder: (_, status, _) => Text(
          status,
          style: const TextStyle(fontSize: 18, color: Colors.white60),
        ),
      ),
      const SizedBox(height: 18),
      OutlinedButton.icon(
        onPressed: () {
          unawaited(RemoteInbox.instance.sync());
          unawaited(_loadRequests());
        },
        icon: const Icon(Icons.refresh),
        label: const Text('Check for messages'),
      ),
      const SizedBox(height: 12),
      FilledButton.icon(
        onPressed: _createRequest,
        icon: const Icon(Icons.add_comment_outlined),
        label: const Text('Create support request'),
      ),
      const SizedBox(height: 16),
      const Text(
        'Support requests',
        style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 8),
      if (loadingRequests) const LinearProgressIndicator(),
      if (requestsError.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(requestsError, style: const TextStyle(color: Colors.orangeAccent)),
      ],
      if (!loadingRequests && requestsError.isEmpty && supportRequests.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text(
            'No support requests yet.',
            style: TextStyle(fontSize: 18, color: Colors.white70),
          ),
        ),
      if (supportRequests.isNotEmpty)
        Column(
          children: [
            for (final item in supportRequests.take(8))
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.all(16),
                      alignment: Alignment.centerLeft,
                    ),
                    onPressed: () => Navigator.of(context)
                        .push<void>(
                          MaterialPageRoute<void>(
                            builder: (_) => _SupportRequestDetailsScreen(
                              requestId: item.id,
                              service: requests,
                            ),
                          ),
                        )
                        .then((_) => _loadRequests()),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${item.kind.toUpperCase()} · ${_requestStatusLabel(item)}',
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      const SizedBox(height: 20),
      const Text(
        'Team messages',
        style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 10),
      ValueListenableBuilder<List<RemoteNotice>>(
        valueListenable: RemoteInbox.instance.notices,
        builder: (context, messages, _) {
          if (messages.isEmpty) {
            return const Text(
              'No messages received yet.',
              style: TextStyle(fontSize: 23),
            );
          }
          return Column(
            children: [
              for (final message in messages)
                Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.all(24),
                        alignment: Alignment.centerLeft,
                      ),
                      onPressed: () => Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => MessageDetails(
                            message: message,
                            profileId: widget.profileId,
                          ),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${message.opened ? '' : 'NEW · '}${message.title}',
                            style: const TextStyle(fontSize: 25),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            message.acknowledged
                                ? (message.ackSynced
                                      ? 'Acknowledged — confirmed by server'
                                      : 'Acknowledged on this PC — awaiting server')
                                : message.requiresAck
                                ? 'Acknowledgement required'
                                : 'Informational message',
                            style: const TextStyle(
                              fontSize: 18,
                              color: Colors.white70,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ],
  );
}

class MessageDetails extends StatefulWidget {
  final RemoteNotice message;
  final int profileId;
  const MessageDetails({
    super.key,
    required this.message,
    required this.profileId,
  });

  @override
  State<MessageDetails> createState() => _MessageDetailsState();
}

class _MessageDetailsState extends State<MessageDetails> {
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        RemoteInbox.instance
            .recordAction(widget.message.id, 'opened', widget.profileId)
            .catchError((Object _) {
              if (mounted) {
                setState(() => error = 'Could not save the opened receipt.');
              }
            });
      }
    });
  }

  Future<void> acknowledge() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await RemoteInbox.instance.recordAction(
        widget.message.id,
        'acknowledged',
        widget.profileId,
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Could not save acknowledgement. Please try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Message')),
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(36),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: ValueListenableBuilder<List<RemoteNotice>>(
            valueListenable: RemoteInbox.instance.notices,
            builder: (context, messages, _) {
              final matches = messages.where((m) => m.id == widget.message.id);
              final message = matches.isEmpty ? widget.message : matches.first;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(message.title, style: const TextStyle(fontSize: 36)),
                  const SizedBox(height: 24),
                  SelectableText(
                    message.body,
                    style: const TextStyle(fontSize: 24, height: 1.6),
                  ),
                  const SizedBox(height: 30),
                  if (message.requiresAck) ...[
                    if (message.acknowledged)
                      Text(
                        message.ackSynced
                            ? 'Acknowledgement confirmed by the server.'
                            : 'Acknowledged on this PC. It will be sent when connected.',
                        style: TextStyle(
                          fontSize: 21,
                          color: context.millitopTheme.accentColor,
                        ),
                      )
                    else
                      FilledButton.icon(
                        onPressed: busy ? null : acknowledge,
                        icon: const Icon(Icons.check_circle_outline),
                        label: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            busy ? 'Saving…' : "I've read this",
                            style: const TextStyle(fontSize: 22),
                          ),
                        ),
                      ),
                  ],
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 20),
                      child: Text(
                        error!,
                        style: const TextStyle(color: Colors.orangeAccent),
                      ),
                    ),
                  const SizedBox(height: 24),
                  OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Back to updates'),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
}

class _SupportRequestDetailsScreen extends StatefulWidget {
  final String requestId;
  final SupportRequestsService service;
  const _SupportRequestDetailsScreen({
    required this.requestId,
    required this.service,
  });

  @override
  State<_SupportRequestDetailsScreen> createState() =>
      _SupportRequestDetailsScreenState();
}

class _SupportRequestDetailsScreenState
    extends State<_SupportRequestDetailsScreen> {
  SupportRequestDetails? details;
  bool loading = true;
  bool sending = false;
  String error = '';
  final reply = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    reply.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = '';
    });
    try {
      final value = await widget.service.detail(widget.requestId);
      if (!mounted) {
        return;
      }
      setState(() => details = value);
    } catch (loadError) {
      if (!mounted) {
        return;
      }
      setState(() {
        error = loadError.toString().replaceFirst('Bad state: ', '');
      });
    } finally {
      if (mounted) {
        setState(() => loading = false);
      }
    }
  }

  Future<void> _sendReply() async {
    if (sending || reply.text.trim().isEmpty) {
      return;
    }
    setState(() {
      sending = true;
      error = '';
    });
    try {
      await widget.service.reply(requestId: widget.requestId, body: reply.text);
      reply.clear();
      await _load();
    } catch (sendError) {
      if (!mounted) {
        return;
      }
      setState(() {
        error = sendError.toString().replaceFirst('Bad state: ', '');
      });
    } finally {
      if (mounted) {
        setState(() => sending = false);
      }
    }
  }

  String _when(DateTime value) {
    final local = value.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final request = details?.request;
    return Scaffold(
      appBar: AppBar(title: const Text('Support request')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (request != null) ...[
                    Text(
                      request.title,
                      style: const TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${request.kind.toUpperCase()} · ${request.status.replaceAll('_', ' ')} · Updated ${_when(request.updatedAt)}',
                      style: const TextStyle(color: Colors.white70),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (error.isNotEmpty)
                    Text(
                      error,
                      style: const TextStyle(color: Colors.orangeAccent),
                    ),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final item in details?.replies ?? const [])
                          Card(
                            child: ListTile(
                              title: Text(item.body),
                              subtitle: Text(
                                '${item.authorKind == 'household' ? 'You' : 'Support'} · ${_when(item.createdAt)}',
                              ),
                            ),
                          ),
                        if ((details?.limited ?? false))
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text(
                              'Only the latest messages are shown here.',
                              style: TextStyle(color: Colors.white70),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: reply,
                    minLines: 2,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      labelText: 'Reply to support',
                      hintText: 'Type your reply',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      FilledButton.icon(
                        onPressed: sending ? null : _sendReply,
                        icon: const Icon(Icons.send_outlined),
                        label: Text(sending ? 'Sending…' : 'Send reply'),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: sending ? null : _load,
                        child: const Text('Refresh'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}
