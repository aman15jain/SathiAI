import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../application/call_controller.dart';
import '../application/communication_providers.dart';
import '../domain/communication_models.dart';

/// Asks before calling (an elder can tap a big button by accident), then starts the call.
/// The call screen opens on its own once it is ringing (see CommunicationBootstrap).
Future<void> confirmAndStartCall(
  BuildContext context,
  WidgetRef ref, {
  required String userId,
  required String name,
  required CallMedia media,
}) async {
  final s = AppStrings.of(context);
  final video = media == CallMedia.video;
  final ok = await showConfirmDialog(
    context,
    title: s.callConfirm(name, video: video),
    message: video ? s.videoCall : s.voiceCall,
    confirmLabel: s.voiceCall,
  );
  if (!ok) return;
  final problem = await ref
      .read(callControllerProvider.notifier)
      .startCall(userId: userId, name: name, media: media);
  if (problem != null && context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(problem)));
  }
}

/// Family Calls & Chat: everyone with an ACCEPTED family link, with call / video / chat
/// buttons, unread counts and the recent and missed calls.
class CommunicationScreen extends ConsumerWidget {
  const CommunicationScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final contacts = ref.watch(chatContactsProvider);
    final calls = ref.watch(callHistoryProvider);

    return Scaffold(
      appBar: AppBar(title: Text(s.familyConnect)),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(chatContactsProvider);
          ref.invalidate(callHistoryProvider);
          await ref.read(chatContactsProvider.future);
        },
        child: ListView(
          padding: const EdgeInsets.all(CareSpacing.lg),
          children: [
            contacts.when(
              loading: () => const CareInlineLoading(),
              error: (e, _) => CareErrorState(
                message: AppFailure.fromError(e).message,
                onRetry: () => ref.invalidate(chatContactsProvider),
              ),
              data: (list) => list.isEmpty
                  ? CareEmptyState(
                      icon: Icons.diversity_3,
                      title: s.familyConnect,
                      message: s.noFamilyToContact,
                    )
                  : Column(
                      children: [
                        for (final c in list) _ContactCard(contact: c),
                      ],
                    ),
            ),
            const SizedBox(height: CareSpacing.lg),
            Text(s.recentCalls, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: CareSpacing.sm),
            calls.when(
              loading: () => const CareInlineLoading(),
              error: (e, _) =>
                  CareInlineError(message: AppFailure.fromError(e).message),
              data: (list) => list.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(CareSpacing.md),
                      child: Text(s.noCallsYet),
                    )
                  : Column(
                      children: [
                        for (final c in list.take(30)) _CallRow(entry: c),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ContactCard extends ConsumerWidget {
  const _ContactCard({required this.contact});
  final ChatContact contact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final last = contact.lastMessage;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(CareSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Stack(
                  children: [
                    CircleAvatar(
                      radius: 26,
                      backgroundColor: CareColors.primarySoft,
                      child: Text(
                        contact.name.characters.first.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: CareColors.primaryDark,
                        ),
                      ),
                    ),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: contact.online
                              ? CareColors.primary
                              : Colors.grey,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: CareSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        contact.name,
                        style: Theme.of(context).textTheme.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        last == null
                            ? (contact.online ? s.online : s.offline)
                            : '${last.fromMe ? '✓ ' : ''}${last.body}',
                        style: Theme.of(context).textTheme.bodyMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (contact.unread > 0)
                  Badge(
                    label: Text('${contact.unread}'),
                    largeSize: 24,
                    textStyle: const TextStyle(fontSize: 14),
                  ),
              ],
            ),
            const SizedBox(height: CareSpacing.md),
            ContactActionRow(userId: contact.userId, name: contact.name),
          ],
        ),
      ),
    );
  }
}

/// Call / Video / Chat buttons for one family member (also used on the Family screen).
class ContactActionRow extends ConsumerWidget {
  const ContactActionRow({super.key, required this.userId, required this.name});
  final String userId;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    Widget button(
      IconData icon,
      String label,
      VoidCallback onPressed, {
      String? key,
    }) => Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: OutlinedButton.icon(
          key: key == null ? null : ValueKey(key),
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
          onPressed: onPressed,
          icon: Icon(icon),
          label: Text(label, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
    return Row(
      children: [
        button(
          Icons.call,
          s.voiceCall,
          () => confirmAndStartCall(
            context,
            ref,
            userId: userId,
            name: name,
            media: CallMedia.audio,
          ),
          key: 'call-$userId',
        ),
        button(
          Icons.videocam,
          s.videoCall,
          () => confirmAndStartCall(
            context,
            ref,
            userId: userId,
            name: name,
            media: CallMedia.video,
          ),
          key: 'video-$userId',
        ),
        button(
          Icons.chat,
          s.chat,
          () => context.push('/connect/chat/$userId', extra: name),
          key: 'chat-$userId',
        ),
      ],
    );
  }
}

class _CallRow extends StatelessWidget {
  const _CallRow({required this.entry});
  final CallHistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final c = entry.call;
    final icon = entry.missed
        ? Icons.call_missed
        : entry.incoming
        ? Icons.call_received
        : Icons.call_made;
    final color = entry.missed ? CareColors.danger : CareColors.primary;
    final when = MaterialLocalizations.of(context).formatShortDate(c.createdAt);
    final time = TimeOfDay.fromDateTime(c.createdAt).format(context);
    final detail = entry.missed
        ? s.missedCall
        : c.durationSeconds != null
        ? formatCallDuration(c.durationSeconds!)
        : c.status.toLowerCase();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: color, size: 30),
      title: Text(
        entry.otherName,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: entry.missed ? CareColors.danger : null,
        ),
      ),
      subtitle: Text(
        '${c.media == CallMedia.video ? s.videoCall : s.voiceCall} · $detail · $when $time',
      ),
    );
  }
}
