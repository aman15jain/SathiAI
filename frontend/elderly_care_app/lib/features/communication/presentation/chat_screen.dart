import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../application/communication_providers.dart';
import '../domain/communication_models.dart';
import 'communication_screen.dart';

/// A one-to-one family chat with timestamps and sent / delivered / read ticks.
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.userId, this.name});
  final String userId;
  final String? name;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  bool _sending = false;

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String get _name {
    if (widget.name != null) return widget.name!;
    final contacts =
        ref.watch(chatContactsProvider).value ?? const <ChatContact>[];
    return contacts.where((c) => c.userId == widget.userId).firstOrNull?.name ??
        AppStrings.of(context).chat;
  }

  Future<void> _send() async {
    final body = _text.text.trim();
    if (body.isEmpty || _sending) return;
    setState(() => _sending = true);
    _text.clear();
    final problem = await ref
        .read(chatControllerProvider(widget.userId).notifier)
        .send(body);
    if (!mounted) return;
    setState(() => _sending = false);
    if (problem != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final messages = ref.watch(chatControllerProvider(widget.userId));
    final me = ref.read(chatControllerProvider(widget.userId).notifier).myId;
    ref.listen(chatControllerProvider(widget.userId), (_, _) => _scrollToEnd());

    return Scaffold(
      appBar: AppBar(
        title: Text(_name),
        actions: [
          IconButton(
            tooltip: s.voiceCall,
            icon: const Icon(Icons.call),
            onPressed: () => confirmAndStartCall(
              context,
              ref,
              userId: widget.userId,
              name: _name,
              media: CallMedia.audio,
            ),
          ),
          IconButton(
            tooltip: s.videoCall,
            icon: const Icon(Icons.videocam),
            onPressed: () => confirmAndStartCall(
              context,
              ref,
              userId: widget.userId,
              name: _name,
              media: CallMedia.video,
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: messages.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => CareErrorState(
                  message: AppFailure.fromError(e).message,
                  onRetry: () =>
                      ref.invalidate(chatControllerProvider(widget.userId)),
                ),
                data: (list) {
                  if (list.isEmpty) {
                    return Center(
                      child: Text(
                        s.noMessagesYet,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    );
                  }
                  _scrollToEnd();
                  return ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(CareSpacing.md),
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final m = list[i];
                      final showDay =
                          i == 0 ||
                          !_sameDay(list[i - 1].createdAt, m.createdAt);
                      return Column(
                        children: [
                          if (showDay)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: CareSpacing.sm,
                              ),
                              child: Text(
                                MaterialLocalizations.of(context)
                                    .formatMediumDate(m.createdAt),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          _Bubble(message: m, mine: m.senderId == me),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                CareSpacing.md,
                CareSpacing.xs,
                CareSpacing.md,
                CareSpacing.md,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 1000,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      style: const TextStyle(fontSize: 18),
                      decoration: InputDecoration(
                        hintText: s.typeMessage,
                        counterText: '',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: CareSpacing.sm),
                  IconButton.filled(
                    tooltip: s.voiceSend,
                    iconSize: 28,
                    padding: const EdgeInsets.all(14),
                    icon: const Icon(Icons.send),
                    onPressed: _sending ? null : _send,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message, required this.mine});
  final ChatMessage message;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final time = TimeOfDay.fromDateTime(message.createdAt).format(context);
    final (IconData tick, String tickLabel) = switch (message.status) {
      MessageStatus.sending => (Icons.schedule, 'Sending'),
      MessageStatus.sent => (Icons.done, 'Sent'),
      MessageStatus.delivered => (Icons.done_all, 'Delivered'),
      MessageStatus.read => (Icons.done_all, 'Read'),
      MessageStatus.failed => (Icons.error_outline, 'Not sent'),
    };
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.8,
        ),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: mine ? CareColors.primarySoft : CareColors.surface,
            border: mine ? null : Border.all(color: CareColors.primaryTint),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: mine
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              Text(
                message.body,
                style: const TextStyle(
                  fontSize: 18,
                  color: CareColors.textDark,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(time, style: Theme.of(context).textTheme.bodySmall),
                  if (mine) ...[
                    const SizedBox(width: 6),
                    Icon(
                      tick,
                      size: 18,
                      semanticLabel: tickLabel,
                      color: message.status == MessageStatus.read
                          ? CareColors.accentBlue
                          : message.status == MessageStatus.failed
                          ? CareColors.danger
                          : CareColors.textMuted,
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
