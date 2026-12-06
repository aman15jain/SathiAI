import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/care_tokens.dart';
import '../application/communication_providers.dart';
import '../data/communication_repository.dart';
import '../domain/communication_models.dart';

/// A family member's photo (or initial) with a green dot while they are online.
class ContactAvatar extends ConsumerWidget {
  const ContactAvatar({
    super.key,
    required this.userId,
    required this.name,
    this.photoUpdatedAt,
    this.online,
    this.radius = 28,
  });

  final String userId;
  final String name;
  final DateTime? photoUpdatedAt;

  /// Null hides the presence dot.
  final bool? online;
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final version = photoUpdatedAt;
    final photo = version == null
        ? null
        : ref
              .watch(contactPhotoProvider((userId: userId, version: version)))
              .value;
    final initial = name.trim().isEmpty
        ? '?'
        : name.trim().characters.first.toUpperCase();
    final dot = radius * 0.5;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        CircleAvatar(
          radius: radius,
          backgroundColor: CareColors.primarySoft,
          foregroundImage: photo == null ? null : MemoryImage(photo),
          child: Text(
            initial,
            style: TextStyle(
              fontSize: radius * 0.8,
              fontWeight: FontWeight.w800,
              color: CareColors.primaryDark,
            ),
          ),
        ),
        if (online != null)
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: dot,
              height: dot,
              decoration: BoxDecoration(
                color: online! ? const Color(0xFF2EB872) : Colors.grey,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2.5),
              ),
            ),
          ),
      ],
    );
  }
}

bool sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// "10:42 AM" today, "Yesterday", the weekday within a week, else the date.
String conversationTime(BuildContext context, DateTime t) {
  final s = AppStrings.of(context);
  final now = DateTime.now();
  final locale = s.localeName;
  if (sameDay(t, now)) return DateFormat.jm(locale).format(t);
  if (sameDay(t, now.subtract(const Duration(days: 1)))) return s.yesterday;
  if (now.difference(t).inDays < 7) return DateFormat.EEEE(locale).format(t);
  return DateFormat.yMMMd(locale).format(t);
}

/// "Today", "Yesterday" or the full date, for the chips between days in a chat.
String dayLabel(BuildContext context, DateTime t) {
  final s = AppStrings.of(context);
  final now = DateTime.now();
  if (sameDay(t, now)) return s.today;
  if (sameDay(t, now.subtract(const Duration(days: 1)))) return s.yesterday;
  return DateFormat.yMMMMd(s.localeName).format(t);
}

IconData? kindIcon(MessageKind kind) => switch (kind) {
  MessageKind.image => Icons.photo_outlined,
  MessageKind.video => Icons.videocam_outlined,
  MessageKind.voice => Icons.mic_none,
  MessageKind.file => Icons.description_outlined,
  MessageKind.card => Icons.medical_information_outlined,
  MessageKind.text => null,
};

String kindLabel(AppStrings s, MessageKind kind) => switch (kind) {
  MessageKind.image => s.kindPhoto,
  MessageKind.video => s.kindVideo,
  MessageKind.voice => s.kindVoice,
  MessageKind.file => s.kindFile,
  MessageKind.card => s.kindCard,
  MessageKind.text => '',
};

/// The one-line preview of a message in the conversation list.
String previewText(AppStrings s, MessageKind kind, String body) {
  final text = body.trim();
  if (kind == MessageKind.text) return text;
  if (kind == MessageKind.card) return text.isEmpty ? s.kindCard : text;
  return text.isEmpty ? kindLabel(s, kind) : text;
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String _clock(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// What a message carries besides its text: a photo, video, voice note, file or card.
class MessageContent extends ConsumerWidget {
  const MessageContent({super.key, required this.message, required this.mine});
  final ChatMessage message;
  final bool mine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final a = message.attachment;
    if (message.pending && !message.failed && message.kind != MessageKind.text) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(kindIcon(message.kind), color: CareColors.primaryDark),
          const SizedBox(width: 8),
          Text(
            '${kindLabel(s, message.kind)} · ${s.sendingNow}',
            style: const TextStyle(fontSize: 16, color: CareColors.textDark),
          ),
        ],
      );
    }
    if (message.failed && message.kind != MessageKind.text) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(kindIcon(message.kind), color: CareColors.danger),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '${kindLabel(s, message.kind)} · ${s.messageNotSent}',
              style: const TextStyle(fontSize: 16, color: CareColors.danger),
            ),
          ),
        ],
      );
    }
    if (message.kind == MessageKind.card && message.card != null) {
      return CardMessageView(messageId: message.id, ref: message.card!);
    }
    if (a == null) return const SizedBox.shrink();
    final url = ref.read(communicationRepositoryProvider).attachmentUrl(a);
    return switch (message.kind) {
      MessageKind.image => ImageAttachmentView(url: url, attachment: a),
      MessageKind.video => VideoAttachmentView(url: url, attachment: a),
      MessageKind.voice => VoiceAttachmentView(url: url, attachment: a),
      _ => FileAttachmentView(url: url, attachment: a),
    };
  }
}

class ImageAttachmentView extends StatelessWidget {
  const ImageAttachmentView({
    super.key,
    required this.url,
    required this.attachment,
  });
  final String url;
  final MessageAttachment attachment;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return Semantics(
      label: s.kindPhoto,
      button: true,
      child: GestureDetector(
        onTap: () => Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => _FullImage(url: url, title: attachment.fileName),
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260, minWidth: 160),
            child: Image.network(
              url,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              loadingBuilder: (context, child, progress) => progress == null
                  ? child
                  : const SizedBox(
                      width: 200,
                      height: 160,
                      child: Center(child: CircularProgressIndicator()),
                    ),
              errorBuilder: (context, _, _) => _MediaError(label: s.couldNotLoadFile),
            ),
          ),
        ),
      ),
    );
  }
}

class _FullImage extends StatelessWidget {
  const _FullImage({required this.url, required this.title});
  final String url;
  final String title;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      title: Text(title, overflow: TextOverflow.ellipsis),
    ),
    body: InteractiveViewer(
      maxScale: 5,
      child: Center(child: Image.network(url, fit: BoxFit.contain)),
    ),
  );
}

class _MediaError extends StatelessWidget {
  const _MediaError({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    width: 220,
    padding: const EdgeInsets.all(CareSpacing.md),
    color: CareColors.neutralSoft,
    child: Row(
      children: [
        const Icon(Icons.broken_image_outlined, color: CareColors.textMuted),
        const SizedBox(width: 8),
        Expanded(child: Text(label)),
      ],
    ),
  );
}

Future<void> _openExternally(BuildContext context, String url) async {
  final ok = await launchUrl(
    Uri.parse(url),
    mode: LaunchMode.externalApplication,
  ).catchError((_) => false);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppStrings.of(context).couldNotLoadFile)),
    );
  }
}

class FileAttachmentView extends StatelessWidget {
  const FileAttachmentView({
    super.key,
    required this.url,
    required this.attachment,
  });
  final String url;
  final MessageAttachment attachment;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final pdf = attachment.mimeType == 'application/pdf';
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _openExternally(context, url),
        child: Padding(
          padding: const EdgeInsets.all(CareSpacing.md),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                pdf ? Icons.picture_as_pdf_outlined : Icons.description_outlined,
                size: 36,
                color: pdf ? CareColors.danger : CareColors.accentBlue,
              ),
              const SizedBox(width: CareSpacing.sm),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      attachment.fileName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: CareColors.textDark,
                      ),
                    ),
                    Text(
                      formatBytes(attachment.sizeBytes),
                      style: const TextStyle(color: CareColors.textMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: CareSpacing.sm),
              Text(
                s.openAttachment,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: CareColors.primaryDark,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A voice note with a large play/pause button. The player is only created when played.
class VoiceAttachmentView extends StatefulWidget {
  const VoiceAttachmentView({
    super.key,
    required this.url,
    required this.attachment,
  });
  final String url;
  final MessageAttachment attachment;

  @override
  State<VoiceAttachmentView> createState() => _VoiceAttachmentViewState();
}

class _VoiceAttachmentViewState extends State<VoiceAttachmentView> {
  AudioPlayer? _player;
  final List<StreamSubscription<Object?>> _subs = [];
  bool _playing = false;
  bool _failed = false;
  Duration _position = Duration.zero;
  Duration? _duration;

  @override
  void initState() {
    super.initState();
    final ms = widget.attachment.durationMs;
    if (ms != null) _duration = Duration(milliseconds: ms);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player?.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    try {
      final player = _player ??= _create();
      if (_playing) {
        await player.pause();
      } else if (_position > Duration.zero) {
        await player.resume();
      } else {
        await player.play(UrlSource(widget.url, mimeType: widget.attachment.mimeType));
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  AudioPlayer _create() {
    final p = AudioPlayer();
    _subs
      ..add(p.onPlayerStateChanged.listen((st) {
        if (!mounted) return;
        setState(() {
          _playing = st == PlayerState.playing;
          if (st == PlayerState.completed) _position = Duration.zero;
        });
      }))
      ..add(p.onPositionChanged.listen((d) {
        if (mounted) setState(() => _position = d);
      }))
      ..add(p.onDurationChanged.listen((d) {
        if (mounted && d > Duration.zero) setState(() => _duration = d);
      }));
    return p;
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final total = _duration;
    final progress = total == null || total.inMilliseconds == 0
        ? 0.0
        : (_position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    return SizedBox(
      width: 240,
      child: Row(
        children: [
          IconButton.filled(
            tooltip: _playing ? s.pause : s.play,
            iconSize: 30,
            style: IconButton.styleFrom(
              backgroundColor: CareColors.primary,
              minimumSize: const Size(52, 52),
            ),
            onPressed: _failed ? null : _toggle,
            icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
          ),
          const SizedBox(width: CareSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(
                  value: progress,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(3),
                  backgroundColor: CareColors.primaryTint,
                  color: CareColors.primaryDark,
                ),
                const SizedBox(height: 6),
                Text(
                  _failed
                      ? s.couldNotLoadFile
                      : '${s.kindVoice} · ${_clock(_playing || _position > Duration.zero ? _position : (total ?? Duration.zero))}',
                  style: TextStyle(
                    fontSize: 14,
                    color: _failed ? CareColors.danger : CareColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A video thumbnail tile; the player opens full screen when tapped.
class VideoAttachmentView extends StatelessWidget {
  const VideoAttachmentView({
    super.key,
    required this.url,
    required this.attachment,
  });
  final String url;
  final MessageAttachment attachment;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final ms = attachment.durationMs;
    return Semantics(
      button: true,
      label: '${s.kindVideo}, ${s.play}',
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => VideoPlayerPage(url: url, title: attachment.fileName),
          ),
        ),
        child: Container(
          width: 220,
          height: 140,
          decoration: BoxDecoration(
            color: CareColors.textDark,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Stack(
            children: [
              const Center(
                child: Icon(Icons.play_circle_fill, size: 64, color: Colors.white),
              ),
              Positioned(
                left: 10,
                bottom: 8,
                child: Text(
                  [
                    s.kindVideo,
                    if (ms != null) _clock(Duration(milliseconds: ms)),
                    formatBytes(attachment.sizeBytes),
                  ].join(' · '),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class VideoPlayerPage extends StatefulWidget {
  const VideoPlayerPage({super.key, required this.url, required this.title});
  final String url;
  final String title;

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  late final VideoPlayerController _controller =
      VideoPlayerController.networkUrl(Uri.parse(widget.url));
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_changed);
    _controller
        .initialize()
        .then((_) {
          if (mounted) _controller.play();
        })
        .catchError((Object _) {
          if (mounted) setState(() => _failed = true);
        });
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_changed);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final v = _controller.value;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title, overflow: TextOverflow.ellipsis),
      ),
      body: Center(
        child: _failed
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(s.couldNotLoadFile, style: const TextStyle(color: Colors.white, fontSize: 18)),
                  const SizedBox(height: CareSpacing.md),
                  FilledButton.icon(
                    onPressed: () => _openExternally(context, widget.url),
                    icon: const Icon(Icons.open_in_new),
                    label: Text(s.openAttachment),
                  ),
                ],
              )
            : !v.isInitialized
            ? const CircularProgressIndicator()
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: AspectRatio(
                      aspectRatio: v.aspectRatio,
                      child: VideoPlayer(_controller),
                    ),
                  ),
                  VideoProgressIndicator(_controller, allowScrubbing: true),
                  IconButton(
                    tooltip: v.isPlaying ? s.pause : s.play,
                    iconSize: 56,
                    color: Colors.white,
                    onPressed: () => v.isPlaying ? _controller.pause() : _controller.play(),
                    icon: Icon(v.isPlaying ? Icons.pause_circle : Icons.play_circle),
                  ),
                ],
              ),
      ),
    );
  }
}

/// A smart card: its content is fetched live from the record it points at.
class CardMessageView extends ConsumerWidget {
  const CardMessageView({super.key, required this.messageId, required this.ref});
  final String messageId;
  final MessageCardRef ref;

  @override
  Widget build(BuildContext context, WidgetRef widgetRef) {
    final s = AppStrings.of(context);
    final card = widgetRef.watch(messageCardProvider(messageId));
    final (IconData icon, Color color, String title) = switch (ref.type) {
      CardType.medicationReminder => (Icons.medication_outlined, CareColors.primary, s.cardMedicationReminder),
      CardType.safetyAlert => (Icons.health_and_safety_outlined, CareColors.warning, s.cardSafetyAlert),
      CardType.healthUpdate => (Icons.monitor_heart_outlined, CareColors.accentBlue, s.cardHealthUpdate),
    };
    return Container(
      width: 260,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      padding: const EdgeInsets.all(CareSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(fontWeight: FontWeight.w800, color: color, fontSize: 15),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          card.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => Text(AppFailure.fromError(e).message),
            data: (c) => _CardBody(card: c),
          ),
        ],
      ),
    );
  }
}

class _CardBody extends StatelessWidget {
  const _CardBody({required this.card});
  final ResolvedCard card;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    const big = TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: CareColors.textDark);
    const small = TextStyle(fontSize: 15, color: CareColors.textMuted);
    if (card.unavailable != null) {
      return Text(
        switch (card.unavailable!) {
          CardUnavailable.notShared => s.cardNotShared,
          CardUnavailable.noData => s.cardNoData,
          CardUnavailable.notFound => s.cardNotFound,
        },
        style: small,
      );
    }
    final dose = card.dose;
    if (dose != null) {
      final time = TimeOfDay.fromDateTime(dose.scheduledFor).format(context);
      final (String label, Color color) = switch (dose.status) {
        'TAKEN' => (s.statusTaken, CareColors.primary),
        'SKIPPED' => (s.statusSkipped, CareColors.textMuted),
        'MISSED' => (s.statusMissed, CareColors.danger),
        _ => (s.statusDue, CareColors.accentWarm),
      };
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${dose.medicineName}${dose.dosage.isEmpty ? '' : ' · ${dose.dosage}'}', style: big),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('${dayLabel(context, dose.scheduledFor)} · $time', style: small),
              _Chip(label: label, color: color),
            ],
          ),
        ],
      );
    }
    final concern = card.concern;
    if (concern != null) {
      final color = concern.severity == 'URGENT'
          ? CareColors.danger
          : concern.severity == 'WARNING'
          ? CareColors.warning
          : CareColors.info;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Chip(label: s.severityLabel(concern.severity), color: color),
          const SizedBox(height: 6),
          Text(concern.title, style: big),
          if (concern.detail.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(concern.detail, style: small, maxLines: 4, overflow: TextOverflow.ellipsis),
          ],
        ],
      );
    }
    final h = card.health;
    if (h != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (h.demoLabel != null) ...[
            _Chip(label: h.demoLabel!, color: CareColors.accentViolet),
            const SizedBox(height: 6),
          ],
          if (h.steps != null) _HealthLine(icon: Icons.directions_walk, text: s.stepsCount(h.steps!)),
          if (h.heartRateAvg != null) _HealthLine(icon: Icons.favorite_outline, text: s.heartRateBpm(h.heartRateAvg!)),
          if (h.sleepMinutes != null) _HealthLine(icon: Icons.bedtime_outlined, text: s.sleepDuration(h.sleepMinutes!)),
        ],
      );
    }
    return Text(s.cardNoData, style: small);
  }
}

class _HealthLine extends StatelessWidget {
  const _HealthLine({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Icon(icon, size: 20, color: CareColors.accentBlue),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            text,
            style: const TextStyle(fontSize: 16, color: CareColors.textDark),
          ),
        ),
      ],
    ),
  );
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(CareRadius.pill),
    ),
    child: Text(
      label,
      style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 13),
    ),
  );
}
