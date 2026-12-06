import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/domain/app_user.dart';
import '../application/call_controller.dart';
import '../application/communication_providers.dart';
import '../domain/communication_models.dart';
import 'chat_screen.dart';
import 'chat_widgets.dart';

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

enum _Filter { all, family, support }

/// Messages: every family member with an ACCEPTED link as a conversation (photo, online dot,
/// last message, time and unread count), search across people and messages, filters, the
/// Sathi assistant under Support, and recent and missed calls. On a wide screen the chat
/// opens beside the list.
class CommunicationScreen extends ConsumerStatefulWidget {
  const CommunicationScreen({super.key});

  @override
  ConsumerState<CommunicationScreen> createState() =>
      _CommunicationScreenState();
}

class _CommunicationScreenState extends ConsumerState<CommunicationScreen> {
  static const _wide = 900.0;
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  _Filter _filter = _Filter.all;
  ({String id, String name})? _selected;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearch(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _query = v.trim());
    });
  }

  void _open(String userId, String name, {required bool wide}) {
    if (wide) {
      setState(() => _selected = (id: userId, name: name));
    } else {
      context.push('/connect/chat/$userId', extra: name);
    }
  }

  Future<void> _refresh() async {
    ref.invalidate(chatContactsProvider);
    ref.invalidate(callHistoryProvider);
    await ref.read(chatContactsProvider.future);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final auth = ref.watch(authControllerProvider);
    final caregiver =
        auth is AuthAuthenticated && auth.user.role == AppRole.caregiver;

    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= _wide;
        final list = Scaffold(
          appBar: AppBar(title: Text(s.messagesTitle)),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  CareSpacing.lg,
                  CareSpacing.xs,
                  CareSpacing.lg,
                  CareSpacing.sm,
                ),
                child: TextField(
                  key: const ValueKey('messages-search'),
                  controller: _search,
                  onChanged: _onSearch,
                  textInputAction: TextInputAction.search,
                  style: const TextStyle(fontSize: 18),
                  decoration: InputDecoration(
                    hintText: s.searchMessagesHint,
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: s.close,
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _search.clear();
                              _onSearch('');
                            },
                          ),
                    filled: true,
                    fillColor: const Color(0xFFF2F5F3),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(CareRadius.pill),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              if (_query.length < 2)
                SizedBox(
                  height: 56,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: CareSpacing.lg),
                    children: [
                      for (final (f, label) in [
                        (_Filter.all, s.filterAll),
                        (_Filter.family, caregiver ? s.filterElders : s.filterCaregivers),
                        (_Filter.support, s.filterSupport),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: CareSpacing.sm),
                          child: ChoiceChip(
                            key: ValueKey('filter-${f.name}'),
                            label: Text(label, style: const TextStyle(fontSize: 16)),
                            selected: _filter == f,
                            showCheckmark: false,
                            selectedColor: CareColors.primary,
                            labelStyle: TextStyle(
                              color: _filter == f ? Colors.white : CareColors.textDark,
                              fontWeight: FontWeight.w700,
                            ),
                            onSelected: (_) => setState(() => _filter = f),
                          ),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: _query.length >= 2
                    ? _SearchResults(
                        query: _query,
                        onOpen: (id, name) => _open(id, name, wide: wide),
                      )
                    : RefreshIndicator(
                        onRefresh: _refresh,
                        child: _ConversationList(
                          filter: _filter,
                          selectedId: wide ? _selected?.id : null,
                          onOpen: (id, name) => _open(id, name, wide: wide),
                        ),
                      ),
              ),
            ],
          ),
        );
        if (!wide) return list;
        final selected = _selected;
        return Row(
          children: [
            SizedBox(width: 400, child: list),
            const VerticalDivider(width: 1),
            Expanded(
              child: selected == null
                  ? Scaffold(
                      body: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.forum_outlined, size: 72, color: CareColors.primaryTint),
                            const SizedBox(height: CareSpacing.md),
                            Text(s.familyConnectSubtitle, style: CareText.cardBody),
                          ],
                        ),
                      ),
                    )
                  : ChatScreen(
                      key: ValueKey(selected.id),
                      userId: selected.id,
                      name: selected.name,
                      embedded: true,
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _ConversationList extends ConsumerWidget {
  const _ConversationList({
    required this.filter,
    required this.selectedId,
    required this.onOpen,
  });
  final _Filter filter;
  final String? selectedId;
  final void Function(String userId, String name) onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final contacts = ref.watch(chatContactsProvider);
    final calls = ref.watch(callHistoryProvider);
    final showFamily = filter != _Filter.support;
    final showSupport = filter != _Filter.family;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: CareSpacing.xl),
      children: [
        if (showFamily)
          contacts.when(
            loading: () => const SizedBox(
              height: 3 * 88 + 2 * CareSpacing.lg,
              child: CareListSkeleton(count: 3, itemHeight: 76),
            ),
            error: (e, _) => Padding(
              padding: const EdgeInsets.all(CareSpacing.lg),
              child: CareErrorState(
                message: AppFailure.fromError(e).message,
                onRetry: () => ref.invalidate(chatContactsProvider),
              ),
            ),
            data: (list) {
              if (list.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.all(CareSpacing.lg),
                  child: CareEmptyState(
                    icon: Icons.diversity_3,
                    title: s.messagesTitle,
                    message: s.noFamilyToContact,
                  ),
                );
              }
              // Most recent conversation first; people never messaged keep their order.
              final sorted = [...list]
                ..sort((a, b) {
                  final ta = a.lastMessage?.createdAt;
                  final tb = b.lastMessage?.createdAt;
                  if (ta == null && tb == null) return 0;
                  if (ta == null) return 1;
                  if (tb == null) return -1;
                  return tb.compareTo(ta);
                });
              return Column(
                children: [
                  for (final c in sorted)
                    _ConversationTile(
                      contact: c,
                      selected: c.userId == selectedId,
                      onTap: () => onOpen(c.userId, c.name),
                    ),
                ],
              );
            },
          ),
        if (showSupport) const _SupportTile(),
        if (filter == _Filter.support)
          Padding(
            padding: const EdgeInsets.all(CareSpacing.lg),
            child: CareInfoBanner(message: s.supportNote),
          ),
        if (filter == _Filter.all) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(CareSpacing.lg, CareSpacing.xl, CareSpacing.lg, CareSpacing.sm),
            child: Text(s.recentCalls, style: CareText.sectionTitle),
          ),
          calls.when(
            loading: () => const CareInlineLoading(),
            error: (e, _) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: CareSpacing.lg),
              child: CareInlineError(message: AppFailure.fromError(e).message),
            ),
            data: (list) => list.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: CareSpacing.lg),
                    child: Text(s.noCallsYet, style: CareText.cardBody),
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: CareSpacing.lg),
                    child: Column(
                      children: [for (final c in list.take(30)) _CallRow(entry: c)],
                    ),
                  ),
          ),
        ],
      ],
    );
  }
}

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({
    required this.contact,
    required this.selected,
    required this.onTap,
  });
  final ChatContact contact;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final last = contact.lastMessage;
    final unread = contact.unread > 0;
    final icon = last == null ? null : kindIcon(last.kind);
    return Material(
      color: selected ? CareColors.primarySoft : Colors.transparent,
      child: InkWell(
        key: ValueKey('chat-${contact.userId}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: CareSpacing.lg, vertical: CareSpacing.md),
          child: Row(
            children: [
              ContactAvatar(
                userId: contact.userId,
                name: contact.name,
                photoUpdatedAt: contact.photoUpdatedAt,
                online: contact.online,
              ),
              const SizedBox(width: CareSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            contact.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: CareText.cardTitle,
                          ),
                        ),
                        if (last != null)
                          Text(
                            conversationTime(context, last.createdAt),
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: unread ? FontWeight.w700 : FontWeight.w500,
                              color: unread ? CareColors.primary : CareColors.textMuted,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        if (last?.fromMe ?? false) ...[
                          const Icon(Icons.done_all, size: 18, color: CareColors.textMuted),
                          const SizedBox(width: 4),
                        ],
                        if (icon != null) ...[
                          Icon(icon, size: 18, color: CareColors.textMuted),
                          const SizedBox(width: 4),
                        ],
                        Expanded(
                          child: Text(
                            last == null
                                ? (contact.online ? s.online : s.offline)
                                : previewText(s, last.kind, last.body),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              color: unread ? CareColors.textDark : CareColors.textMuted,
                              fontWeight: unread ? FontWeight.w600 : FontWeight.w400,
                            ),
                          ),
                        ),
                        if (unread)
                          Container(
                            margin: const EdgeInsets.only(left: CareSpacing.sm),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            constraints: const BoxConstraints(minWidth: 26),
                            decoration: BoxDecoration(
                              color: CareColors.primary,
                              borderRadius: BorderRadius.circular(CareRadius.pill),
                            ),
                            child: Text(
                              '${contact.unread}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14),
                            ),
                          ),
                      ],
                    ),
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

/// SathiAI has no human support desk; its assistant is the help that exists.
class _SupportTile extends StatelessWidget {
  const _SupportTile();

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return InkWell(
      key: const ValueKey('support-assistant'),
      onTap: () => context.push('/voice'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: CareSpacing.lg, vertical: CareSpacing.md),
        child: Row(
          children: [
            const CircleAvatar(
              radius: 28,
              backgroundColor: CareColors.primary,
              child: Icon(Icons.support_agent, color: Colors.white, size: 30),
            ),
            const SizedBox(width: CareSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.sathiAssistant, style: CareText.cardTitle),
                  const SizedBox(height: 4),
                  Text(s.sathiAssistantSubtitle, style: const TextStyle(fontSize: 16, color: CareColors.textMuted)),
                ],
              ),
            ),
            const Icon(Icons.mic, color: CareColors.primary),
          ],
        ),
      ),
    );
  }
}

class _SearchResults extends ConsumerWidget {
  const _SearchResults({required this.query, required this.onOpen});
  final String query;
  final void Function(String userId, String name) onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final results = ref.watch(messageSearchProvider(query));
    return results.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Padding(
        padding: const EdgeInsets.all(CareSpacing.lg),
        child: CareErrorState(
          message: AppFailure.fromError(e).message,
          onRetry: () => ref.invalidate(messageSearchProvider(query)),
        ),
      ),
      data: (r) => r.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(CareSpacing.lg),
              child: CareEmptyState(icon: Icons.search_off, title: s.noSearchResults, message: query),
            )
          : ListView(
              children: [
                if (r.contacts.isNotEmpty) ...[
                  _Header(s.people),
                  for (final c in r.contacts)
                    _ConversationTile(contact: c, selected: false, onTap: () => onOpen(c.userId, c.name)),
                ],
                if (r.messages.isNotEmpty) ...[
                  _Header(s.messagesTitle),
                  for (final hit in r.messages)
                    ListTile(
                      key: ValueKey('hit-${hit.message.id}'),
                      minTileHeight: 64,
                      leading: Icon(kindIcon(hit.message.kind) ?? Icons.chat_bubble_outline, color: CareColors.primary),
                      title: Text(hit.peerName, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text(
                        hit.message.attachment != null && hit.message.body.isEmpty
                            ? hit.message.attachment!.fileName
                            : previewText(s, hit.message.kind, hit.message.body),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Text(conversationTime(context, hit.message.createdAt)),
                      onTap: () => onOpen(hit.peerId, hit.peerName),
                    ),
                ],
              ],
            ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(CareSpacing.lg, CareSpacing.lg, CareSpacing.lg, CareSpacing.xs),
    child: Text(text, style: CareText.sectionTitle.copyWith(fontSize: 17)),
  );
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
