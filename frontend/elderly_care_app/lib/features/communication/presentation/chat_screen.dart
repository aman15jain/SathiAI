import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../application/communication_providers.dart';
import '../data/chat_media.dart';
import '../data/realtime_service.dart';
import '../domain/communication_models.dart';
import 'chat_widgets.dart';
import 'communication_screen.dart';

/// A one-to-one family chat: text, photos, videos, voice notes, documents and live care
/// cards, with sent / delivered / read ticks, typing and online status, and call buttons.
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({
    super.key,
    required this.userId,
    this.name,
    this.embedded = false,
  });
  final String userId;
  final String? name;

  /// Shown beside the conversation list on a wide screen (no back button).
  final bool embedded;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  bool _sending = false;
  bool _hasText = false;
  int _lastCount = 0;
  bool _keepPosition = false;

  // Voice note recording.
  bool _recording = false;
  Duration _recorded = Duration.zero;
  Timer? _recordTimer;

  @override
  void initState() {
    super.initState();
    _text.addListener(() {
      final has = _text.text.trim().isNotEmpty;
      if (has != _hasText) setState(() => _hasText = has);
    });
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  ChatController get _chat =>
      ref.read(chatControllerProvider(widget.userId).notifier);

  ChatContact? get _contact =>
      (ref.watch(chatContactsProvider).value ?? const <ChatContact>[])
          .where((c) => c.userId == widget.userId)
          .firstOrNull;

  String get _name =>
      widget.name ?? _contact?.name ?? AppStrings.of(context).chat;

  void _show(String? problem) {
    if (problem == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(problem)));
  }

  Future<void> _send() async {
    final body = _text.text.trim();
    if (body.isEmpty || _sending) return;
    setState(() => _sending = true);
    _text.clear();
    final problem = await _chat.send(body);
    if (!mounted) return;
    setState(() => _sending = false);
    _show(problem);
  }

  Future<void> _sendMedia(MessageKind kind, PickedMedia? media) async {
    if (media == null) return;
    final s = AppStrings.of(context);
    final limit = switch (kind) {
      MessageKind.image => ChatLimits.imageBytes,
      MessageKind.video => ChatLimits.videoBytes,
      MessageKind.voice => ChatLimits.voiceBytes,
      _ => ChatLimits.fileBytes,
    };
    if (media.bytes.length > limit) {
      _show(s.fileTooLarge(limit ~/ ChatLimits.mb));
      return;
    }
    // Whatever is typed goes with the photo or file as its caption.
    final caption = _text.text.trim();
    if (caption.isNotEmpty) _text.clear();
    _show(
      await _chat.sendAttachment(
        kind: kind,
        bytes: media.bytes,
        fileName: media.fileName,
        caption: caption.isEmpty ? null : caption,
      ),
    );
  }

  Future<void> _pick(Future<PickedMedia?> Function() pick, MessageKind kind) async {
    final couldNotLoad = AppStrings.of(context).couldNotLoadFile;
    try {
      await _sendMedia(kind, await pick());
    } catch (_) {
      _show(couldNotLoad);
    }
  }

  Future<void> _openAttachMenu() async {
    final s = AppStrings.of(context);
    final picker = ref.read(chatMediaPickerProvider);
    final choice = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (sheet) {
        Widget item(String key, IconData icon, String label, Color color) =>
            ListTile(
              key: ValueKey('attach-$key'),
              minTileHeight: 64,
              leading: CircleAvatar(
                backgroundColor: color.withValues(alpha: 0.12),
                child: Icon(icon, color: color),
              ),
              title: Text(label, style: const TextStyle(fontSize: 18)),
              onTap: () => Navigator.of(sheet).pop(key),
            );
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              item('photo', Icons.photo_library_outlined, s.attachPhoto, CareColors.accentViolet),
              if (picker.supportsCamera)
                item('camera', Icons.photo_camera_outlined, s.attachCamera, CareColors.accentPeach),
              item('video', Icons.videocam_outlined, s.attachVideo, CareColors.accentBlue),
              item('file', Icons.description_outlined, s.attachFile, CareColors.primaryDark),
              item('card', Icons.medical_information_outlined, s.shareCareUpdate, CareColors.primary),
              const SizedBox(height: CareSpacing.sm),
            ],
          ),
        );
      },
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'photo':
        await _pick(() => picker.pickPhoto(), MessageKind.image);
      case 'camera':
        await _pick(() => picker.pickPhoto(camera: true), MessageKind.image);
      case 'video':
        await _pick(() => picker.pickVideo(), MessageKind.video);
      case 'file':
        await _pick(() => picker.pickFile(), MessageKind.file);
      case 'card':
        await _openCardPicker();
    }
  }

  Future<void> _openCardPicker() async {
    final picked = await showModalBottomSheet<({CardType type, String? refId})>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _CardPickerSheet(userId: widget.userId),
    );
    if (picked == null || !mounted) return;
    _show(await _chat.sendCard(picked.type, refId: picked.refId));
  }

  Future<void> _startRecording() async {
    final s = AppStrings.of(context);
    try {
      final ok = await ref.read(voiceNoteRecorderProvider).start();
      if (!mounted) return;
      if (!ok) return _show(s.micDeniedForVoice);
      setState(() {
        _recording = true;
        _recorded = Duration.zero;
      });
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _recorded += const Duration(seconds: 1));
        if (_recorded >= ChatLimits.maxVoice) _finishRecording();
      });
    } catch (_) {
      _show(s.micDeniedForVoice);
    }
  }

  Future<void> _finishRecording({bool send = true}) async {
    _recordTimer?.cancel();
    final recorder = ref.read(voiceNoteRecorderProvider);
    setState(() => _recording = false);
    if (!send) {
      await recorder.cancel();
      return;
    }
    final voice = await recorder.stop().catchError((Object _) => null);
    if (voice == null || !mounted) return;
    if (voice.bytes.length > ChatLimits.voiceBytes) {
      return _show(AppStrings.of(context).fileTooLarge(ChatLimits.voiceBytes ~/ ChatLimits.mb));
    }
    _show(
      await _chat.sendAttachment(
        kind: MessageKind.voice,
        bytes: voice.bytes,
        fileName: voice.fileName,
        durationMs: voice.duration.inMilliseconds,
      ),
    );
  }

  /// Keeps the newest message in view, except when older ones were just added above.
  void _afterChange(List<ChatMessage> list) {
    final grew = list.length != _lastCount;
    _lastCount = list.length;
    if (!grew) return;
    if (_keepPosition) {
      _keepPosition = false;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<void> _loadOlder() async {
    _keepPosition = true;
    final before = _scroll.hasClients ? _scroll.position.maxScrollExtent : 0.0;
    final offset = _scroll.hasClients ? _scroll.offset : 0.0;
    await _chat.loadOlder();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.jumpTo(offset + (_scroll.position.maxScrollExtent - before));
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final messages = ref.watch(chatControllerProvider(widget.userId));
    final controller = ref.read(chatControllerProvider(widget.userId).notifier);
    final me = controller.myId;
    final contact = _contact;
    final typing = ref.watch(peerTypingProvider(widget.userId));
    final status = typing
        ? s.typingNow
        : contact == null
        ? null
        : contact.online
        ? s.online
        : s.offline;

    return Scaffold(
      backgroundColor: const Color(0xFFF4F8F5),
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        titleSpacing: widget.embedded ? CareSpacing.lg : 0,
        title: Row(
          children: [
            ContactAvatar(
              userId: widget.userId,
              name: _name,
              photoUpdatedAt: contact?.photoUpdatedAt,
              online: contact?.online,
              radius: 22,
            ),
            const SizedBox(width: CareSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (status != null)
                    Text(
                      status,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: typing || (contact?.online ?? false)
                            ? CareColors.primary
                            : CareColors.textMuted,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            key: ValueKey('call-${widget.userId}'),
            tooltip: s.voiceCall,
            iconSize: 28,
            color: CareColors.primaryDark,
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
            key: ValueKey('video-${widget.userId}'),
            tooltip: s.videoCall,
            iconSize: 28,
            color: CareColors.primaryDark,
            icon: const Icon(Icons.videocam),
            onPressed: () => confirmAndStartCall(
              context,
              ref,
              userId: widget.userId,
              name: _name,
              media: CallMedia.video,
            ),
          ),
          const SizedBox(width: CareSpacing.xs),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            const _ConnectionBanner(),
            Expanded(
              child: messages.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => CareErrorState(
                  message: AppFailure.fromError(e).message,
                  onRetry: () =>
                      ref.invalidate(chatControllerProvider(widget.userId)),
                ),
                data: (list) {
                  _afterChange(list);
                  if (list.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(CareSpacing.xl),
                        child: Text(
                          s.noMessagesYet,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    );
                  }
                  final older = controller.hasMoreOlder ? 1 : 0;
                  return ListView.builder(
                    key: const ValueKey('chat-messages'),
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(
                      CareSpacing.md,
                      CareSpacing.sm,
                      CareSpacing.md,
                      CareSpacing.md,
                    ),
                    itemCount: list.length + older + (typing ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (older == 1 && index == 0) {
                        return Center(
                          child: controller.loadingOlder
                              ? const Padding(
                                  padding: EdgeInsets.all(CareSpacing.sm),
                                  child: CircularProgressIndicator(),
                                )
                              : TextButton.icon(
                                  onPressed: _loadOlder,
                                  icon: const Icon(Icons.history),
                                  label: Text(s.loadOlderMessages),
                                ),
                        );
                      }
                      final i = index - older;
                      if (i == list.length) return const _TypingBubble();
                      final m = list[i];
                      final showDay =
                          i == 0 || !sameDay(list[i - 1].createdAt, m.createdAt);
                      return Column(
                        children: [
                          if (showDay) _DayChip(label: dayLabel(context, m.createdAt)),
                          _Bubble(message: m, mine: m.senderId == me),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
            _recording
                ? _RecordingBar(
                    elapsed: _recorded,
                    onCancel: () => _finishRecording(send: false),
                    onSend: _finishRecording,
                  )
                : _Composer(
                    controller: _text,
                    hasText: _hasText,
                    sending: _sending,
                    onChanged: (_) => _chat.typing(),
                    onSend: _send,
                    onAttach: _openAttachMenu,
                    onRecord: _startRecording,
                  ),
          ],
        ),
      ),
    );
  }
}

/// Says so when the live connection is down (messages still send over plain HTTP).
class _ConnectionBanner extends ConsumerWidget {
  const _ConnectionBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rt = ref.watch(realtimeServiceProvider);
    return ValueListenableBuilder<RealtimeStatus>(
      valueListenable: rt.status,
      builder: (context, status, _) => status == RealtimeStatus.connected
          ? const SizedBox.shrink()
          : Container(
              width: double.infinity,
              color: CareColors.accentWarmSoft,
              padding: const EdgeInsets.symmetric(
                horizontal: CareSpacing.lg,
                vertical: CareSpacing.sm,
              ),
              child: Row(
                children: [
                  const Icon(Icons.wifi_off, color: CareColors.warning, size: 20),
                  const SizedBox(width: CareSpacing.sm),
                  Expanded(
                    child: Text(
                      AppStrings.of(context).liveUpdatesPaused,
                      style: const TextStyle(color: CareColors.warning, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _DayChip extends StatelessWidget {
  const _DayChip({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: CareSpacing.sm),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(CareRadius.pill),
        boxShadow: CareShadows.tile,
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: CareColors.textMuted,
        ),
      ),
    ),
  );
}

class _TypingBubble extends StatelessWidget {
  const _TypingBubble();

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(
        AppStrings.of(context).typingNow,
        style: const TextStyle(fontSize: 16, color: CareColors.textMuted, fontStyle: FontStyle.italic),
      ),
    ),
  );
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.hasText,
    required this.sending,
    required this.onChanged,
    required this.onSend,
    required this.onAttach,
    required this.onRecord,
  });
  final TextEditingController controller;
  final bool hasText;
  final bool sending;
  final ValueChanged<String> onChanged;
  final VoidCallback onSend;
  final VoidCallback onAttach;
  final VoidCallback onRecord;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(
        CareSpacing.sm,
        CareSpacing.sm,
        CareSpacing.md,
        CareSpacing.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          IconButton(
            key: const ValueKey('chat-attach'),
            tooltip: s.attach,
            iconSize: 30,
            color: CareColors.primaryDark,
            icon: const Icon(Icons.add_circle_outline),
            onPressed: onAttach,
          ),
          Expanded(
            child: TextField(
              controller: controller,
              minLines: 1,
              maxLines: 4,
              maxLength: 1000,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              onChanged: onChanged,
              style: const TextStyle(fontSize: 18),
              decoration: InputDecoration(
                hintText: s.typeMessage,
                counterText: '',
                filled: true,
                fillColor: const Color(0xFFF2F5F3),
                contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(28),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(width: CareSpacing.sm),
          hasText
              ? IconButton.filled(
                  tooltip: s.voiceSend,
                  iconSize: 28,
                  padding: const EdgeInsets.all(14),
                  icon: const Icon(Icons.send),
                  onPressed: sending ? null : onSend,
                )
              : IconButton.filled(
                  key: const ValueKey('chat-record'),
                  tooltip: s.recordVoiceMessage,
                  iconSize: 28,
                  padding: const EdgeInsets.all(14),
                  icon: const Icon(Icons.mic),
                  onPressed: onRecord,
                ),
        ],
      ),
    );
  }
}

class _RecordingBar extends StatelessWidget {
  const _RecordingBar({
    required this.elapsed,
    required this.onCancel,
    required this.onSend,
  });
  final Duration elapsed;
  final VoidCallback onCancel;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final clock =
        '${elapsed.inMinutes}:${(elapsed.inSeconds % 60).toString().padLeft(2, '0')}';
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(CareSpacing.md, CareSpacing.sm, CareSpacing.md, CareSpacing.md),
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('chat-record-cancel'),
            tooltip: s.cancelRecording,
            iconSize: 30,
            color: CareColors.danger,
            icon: const Icon(Icons.delete_outline),
            onPressed: onCancel,
          ),
          const Icon(Icons.fiber_manual_record, color: CareColors.danger, size: 18),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '${s.recordingNow}  $clock',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
          ),
          IconButton.filled(
            key: const ValueKey('chat-record-send'),
            tooltip: s.sendVoiceMessage,
            iconSize: 28,
            padding: const EdgeInsets.all(14),
            icon: const Icon(Icons.send),
            onPressed: onSend,
          ),
        ],
      ),
    );
  }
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
    final hasContent = message.kind != MessageKind.text;
    // A card's own text is only its list preview; the card itself says it all.
    final showBody = message.body.isNotEmpty && message.kind != MessageKind.card;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: (MediaQuery.sizeOf(context).width * 0.8).clamp(0, 520),
        ),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: EdgeInsets.symmetric(
            horizontal: hasContent ? 8 : 14,
            vertical: hasContent ? 8 : 10,
          ),
          decoration: BoxDecoration(
            color: mine ? const Color(0xFFD7EFE2) : CareColors.surface,
            border: mine ? null : Border.all(color: CareColors.primaryTint),
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(mine ? 18 : 4),
              bottomRight: Radius.circular(mine ? 4 : 18),
            ),
          ),
          child: Column(
            crossAxisAlignment: mine
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              if (hasContent) MessageContent(message: message, mine: mine),
              if (showBody)
                Padding(
                  padding: EdgeInsets.fromLTRB(hasContent ? 6 : 0, hasContent ? 6 : 0, hasContent ? 6 : 0, 0),
                  child: Text(
                    message.body,
                    style: const TextStyle(
                      fontSize: 18,
                      color: CareColors.textDark,
                    ),
                  ),
                ),
              const SizedBox(height: 4),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: hasContent ? 6 : 0),
                child: Row(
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
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lists what can be shared right now: today's doses, open safety concerns and today's health.
class _CardPickerSheet extends ConsumerWidget {
  const _CardPickerSheet({required this.userId});
  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final options = ref.watch(cardOptionsProvider(userId));
    void pick(CardType type, [String? refId]) =>
        Navigator.of(context).pop((type: type, refId: refId));
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
        child: options.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(CareSpacing.xl),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => Padding(
            padding: const EdgeInsets.all(CareSpacing.lg),
            child: CareErrorState(
              message: AppFailure.fromError(e).message,
              onRetry: () => ref.invalidate(cardOptionsProvider(userId)),
            ),
          ),
          data: (o) => ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(CareSpacing.lg, 0, CareSpacing.lg, CareSpacing.lg),
            children: [
              Text(s.shareCareUpdate, style: CareText.sectionTitle),
              const SizedBox(height: CareSpacing.sm),
              if (o.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: CareSpacing.md),
                  child: Text(s.nothingToShare, style: CareText.cardBody),
                ),
              for (final d in o.doses)
                ListTile(
                  key: ValueKey('card-dose-${d.id}'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.medication_outlined, color: CareColors.primary, size: 30),
                  title: Text('${d.medicineName}${d.dosage.isEmpty ? '' : ' · ${d.dosage}'}'),
                  subtitle: Text('${s.cardMedicationReminder} · ${TimeOfDay.fromDateTime(d.scheduledFor).format(context)}'),
                  onTap: () => pick(CardType.medicationReminder, d.id),
                ),
              for (final c in o.concerns)
                ListTile(
                  key: ValueKey('card-concern-${c.id}'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.health_and_safety_outlined, color: CareColors.warning, size: 30),
                  title: Text(c.title),
                  subtitle: Text('${s.cardSafetyAlert} · ${s.severityLabel(c.severity)}'),
                  onTap: () => pick(CardType.safetyAlert, c.id),
                ),
              if (o.healthAvailable)
                ListTile(
                  key: const ValueKey('card-health'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.monitor_heart_outlined, color: CareColors.accentBlue, size: 30),
                  title: Text(s.cardHealthUpdate),
                  onTap: () => pick(CardType.healthUpdate),
                )
              else if (o.healthUnavailable == CardUnavailable.notShared)
                Padding(
                  padding: const EdgeInsets.only(top: CareSpacing.sm),
                  child: CareInfoBanner(message: s.healthSharingOffHint),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
