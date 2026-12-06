import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../data/find_caregivers_repository.dart';
import '../domain/find_caregivers_models.dart';
import 'caregiver_profile_screen.dart';
import 'caregiver_widgets.dart';

/// A booking's confirmation and management screen: who, when, what, where and how to pay, with
/// Add to Calendar, Chat, Call, Reschedule, Cancel and (after the visit) a review.
class BookingConfirmationScreen extends ConsumerWidget {
  const BookingConfirmationScreen({super.key, required this.bookingId, this.justBooked = false});
  final String bookingId;
  final bool justBooked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(careBookingProvider(bookingId));
    void done() => context.canPop() ? context.pop() : context.go('/');
    return Scaffold(
      backgroundColor: CareColors.background,
      appBar: AppBar(
        backgroundColor: CareColors.background,
        leading: IconButton(tooltip: 'Back', onPressed: done, icon: const Icon(Icons.arrow_back_ios_new)),
        actions: [TextButton(onPressed: done, child: const Text('Done', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)))],
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => CareErrorState(message: AppFailure.fromError(e).message, onRetry: () => ref.invalidate(careBookingProvider(bookingId))),
        data: (b) => RefreshIndicator(
          onRefresh: () async => ref.invalidate(careBookingProvider(bookingId)),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(CareSpacing.lg, 0, CareSpacing.lg, CareSpacing.xxl),
            children: [
              _Hero(booking: b, justBooked: justBooked),
              const SizedBox(height: CareSpacing.lg),
              _DetailsCard(booking: b),
              if (b.status == 'CONFIRMED') ...[const SizedBox(height: CareSpacing.lg), _ReminderCard(booking: b)],
              const SizedBox(height: CareSpacing.lg),
              _Actions(booking: b),
              if (b.can.review) ...[
                const SizedBox(height: CareSpacing.lg),
                SizedBox(
                  height: CareSizes.buttonHeight,
                  child: FilledButton.icon(
                    onPressed: () => _review(context, ref, b),
                    style: FilledButton.styleFrom(backgroundColor: CareColors.primaryDark, shape: const StadiumBorder()),
                    icon: const Icon(Icons.star_rounded),
                    label: const Text('Rate this visit', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
              const SizedBox(height: CareSpacing.lg),
              _ExploreCard(onExplore: () => context.push(b.elderId.isEmpty ? '/find-caregivers' : '/find-caregivers?elderId=${b.elderId}')),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _review(BuildContext context, WidgetRef ref, CareBooking b) async {
    final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _ReviewSheet(booking: b));
    if (ok == true && context.mounted) {
      ref.invalidate(careBookingProvider(b.id));
      ref.invalidate(professionalDetailProvider(b.professionalId));
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Thank you! Your review was posted.')));
    }
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.booking, required this.justBooked});
  final CareBooking booking;
  final bool justBooked;

  @override
  Widget build(BuildContext context) {
    final (title, subtitle, icon, color, bg) = switch (booking.status) {
      'CANCELLED' => ('Booking Cancelled', 'This visit will not take place.', Icons.event_busy, CareColors.danger, CareColors.dangerSoft),
      'COMPLETED' => ('Visit Completed', 'This care visit has been completed.', Icons.task_alt, CareColors.primary, CareColors.primarySoft),
      _ => (
          justBooked ? 'Booking Confirmed!' : 'Booking Confirmed',
          'Your caregiver appointment has been successfully booked.',
          Icons.check_rounded,
          CareColors.primaryDark,
          CareColors.primarySoft,
        ),
    };
    return Semantics(
      liveRegion: justBooked,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(color: bg, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 6), boxShadow: CareShadows.tile),
                  child: Icon(icon, size: 56, color: color),
                ),
                const SizedBox(height: CareSpacing.lg),
                Text(title, style: CareText.brandName.copyWith(color: CareColors.textDark, fontSize: 32)),
                const SizedBox(height: CareSpacing.xs),
                Text(subtitle, style: CareText.body),
              ],
            ),
          ),
          const SizedBox(width: CareSpacing.md),
          Container(
            width: 112,
            height: 132,
            decoration: BoxDecoration(color: CareColors.leafSoft, borderRadius: BorderRadius.circular(CareRadius.card)),
            child: const Stack(alignment: Alignment.center, children: [
              Icon(Icons.elderly_woman, size: 72, color: CareColors.primaryDark),
              Positioned(top: 12, right: 12, child: Icon(Icons.favorite, size: 26, color: CareColors.accentPeach)),
            ]),
          ),
        ],
      ),
    );
  }
}

class _DetailsCard extends ConsumerWidget {
  const _DetailsCard({required this.booking});
  final CareBooking booking;

  Future<void> _changeAddress(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController(text: booking.address);
    final next = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Visit address'),
        content: TextField(controller: controller, minLines: 2, maxLines: 3, maxLength: 300, autofocus: true, decoration: const InputDecoration(hintText: 'House no., street, area, city')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    controller.dispose();
    if (next == null || next == booking.address || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (next.length < 5) {
      messenger.showSnackBar(const SnackBar(content: Text('Enter the full visit address.')));
      return;
    }
    try {
      await ref.read(findCaregiversRepositoryProvider).changeAddress(booking.id, next);
      ref.invalidate(careBookingProvider(booking.id));
      messenger.showSnackBar(const SnackBar(content: Text('Address updated. The caregiver has been told.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(AppFailure.fromError(e).message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final b = booking;
    final time = '${DateFormat('h:mm a').format(b.startAt)} – ${DateFormat('h:mm a').format(b.endAt)} (${b.endAt.difference(b.startAt).inMinutes ~/ 60} hour)';
    return Container(
      padding: const EdgeInsets.all(CareSpacing.xl - 4),
      decoration: BoxDecoration(color: CareColors.surface, borderRadius: BorderRadius.circular(CareRadius.card), boxShadow: CareShadows.tile),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ProAvatar(id: b.professionalId, name: b.professionalName, photoVersion: b.photoUpdatedAt, size: 96),
              const SizedBox(width: CareSpacing.lg),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(b.professionalName, style: CareText.cardTitle.copyWith(fontSize: 22)),
                  if (b.headline != null) Text(b.headline!, style: CareText.cardBody),
                  const SizedBox(height: 4),
                  RatingLine(rating: b.rating),
                  const SizedBox(height: CareSpacing.sm),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    if (b.verified) const SkillTag('Verified Caregiver'),
                    if (b.yearsExperience != null) SkillTag('${b.yearsExperience}+ Years Experience'),
                    if (b.city != null) SkillTag(b.city!),
                  ]),
                ]),
              ),
            ],
          ),
          const Divider(height: CareSpacing.xxl),
          if (b.elderName != null) _Row(icon: Icons.person_outline, label: 'For', value: b.elderName!),
          _Row(icon: Icons.calendar_today_outlined, label: 'Date', value: DateFormat('EEE, d MMM yyyy').format(b.startAt)),
          _Row(icon: Icons.schedule, label: 'Time', value: time),
          _Row(icon: Icons.favorite_border, label: 'Service Type', value: b.serviceTitle, detail: b.serviceDescription),
          _Row(
            icon: Icons.location_on_outlined,
            label: 'Address',
            value: b.address,
            trailing: b.can.edit ? TextButton(onPressed: () => _changeAddress(context, ref), child: const Text('Change', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))) : null,
          ),
          const Divider(height: CareSpacing.xxl),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.account_balance_wallet_outlined, color: CareColors.primary, size: 28),
              const SizedBox(width: CareSpacing.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Payment Method', style: CareText.cardBody),
                  const Text('Pay the caregiver directly (cash or UPI)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: CareColors.textDark)),
                  const SizedBox(height: 4),
                  Text(
                    b.paymentStatus == 'PAID' ? 'Paid' : (b.status == 'CANCELLED' ? 'Nothing to pay' : 'Not paid yet'),
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: b.paymentStatus == 'PAID' ? CareColors.primary : CareColors.textMuted),
                  ),
                ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                const Text('Total Amount', style: CareText.cardBody),
                Text(rupees(b.totalPaise), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: CareColors.textDark)),
              ]),
            ],
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.label, required this.value, this.detail, this.trailing});
  final IconData icon;
  final String label;
  final String value;
  final String? detail;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: CareSpacing.sm),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: CareColors.primary, size: 28),
        const SizedBox(width: CareSpacing.md),
        SizedBox(width: 110, child: Text(label, style: CareText.cardBody)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(value, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: CareColors.textDark)),
            if (detail != null) Text(detail!, style: CareText.cardBody.copyWith(fontSize: 15)),
          ]),
        ),
        ?trailing,
      ],
    ),
  );
}

class _ReminderCard extends StatelessWidget {
  const _ReminderCard({required this.booking});
  final CareBooking booking;

  Future<void> _addToCalendar(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    String fmt(DateTime d) => '${DateFormat("yyyyMMdd'T'HHmmss").format(d.toUtc())}Z';
    final uri = Uri.https('calendar.google.com', '/calendar/render', {
      'action': 'TEMPLATE',
      'text': 'Care visit: ${booking.professionalName} (${booking.serviceTitle})',
      'dates': '${fmt(booking.startAt)}/${fmt(booking.endAt)}',
      'details': 'Booked in SathiAI. ${booking.serviceDescription ?? ''}'.trim(),
      'location': booking.address,
    });
    var ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok) messenger.showSnackBar(const SnackBar(content: Text("Couldn't open the calendar.")));
  }

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(CareSpacing.lg),
    decoration: BoxDecoration(color: CareColors.primarySoft, borderRadius: BorderRadius.circular(CareRadius.card)),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: CareSpacing.md,
      spacing: CareSpacing.md,
      children: [
        const Row(mainAxisSize: MainAxisSize.min, children: [
          CircleAvatar(radius: 26, backgroundColor: Colors.white, child: Icon(Icons.notifications_none, color: CareColors.primaryDark, size: 28)),
          SizedBox(width: CareSpacing.md),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('You will receive a reminder', style: CareText.tileLabel),
            Text('30 minutes before the appointment.', style: TextStyle(fontSize: 15, color: CareColors.textMuted)),
          ]),
        ]),
        OutlinedButton.icon(
          onPressed: () => _addToCalendar(context),
          style: OutlinedButton.styleFrom(shape: const StadiumBorder(), side: const BorderSide(color: CareColors.primaryDark), foregroundColor: CareColors.primaryDark, minimumSize: const Size(48, CareSizes.minTouch)),
          icon: const Icon(Icons.event_outlined),
          label: const Text('Add to Calendar', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
      ],
    ),
  );
}

class _Actions extends ConsumerWidget {
  const _Actions({required this.booking});
  final CareBooking booking;

  Future<void> _cancel(BuildContext context, WidgetRef ref) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Cancel this booking?',
      message: '${booking.professionalName} will be told the visit on ${DateFormat('EEE, d MMM, h:mm a').format(booking.startAt)} is cancelled.',
      confirmLabel: 'Cancel Booking',
      cancelLabel: 'Keep it',
      isDestructive: true,
    );
    if (!ok || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(findCaregiversRepositoryProvider).cancel(booking.id);
      ref.invalidate(careBookingProvider(booking.id));
      ref.invalidate(upcomingBookingsProvider);
      ref.invalidate(professionalSlotsProvider(booking.professionalId));
      messenger.showSnackBar(const SnackBar(content: Text('Booking cancelled.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(AppFailure.fromError(e).message)));
    }
  }

  Future<void> _reschedule(BuildContext context, WidgetRef ref) async {
    final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _RescheduleSheet(booking: booking));
    if (ok == true && context.mounted) {
      ref.invalidate(careBookingProvider(booking.id));
      ref.invalidate(upcomingBookingsProvider);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Visit rescheduled. The caregiver has been told.')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = [
      (Icons.chat_bubble_outline, 'Chat', 'Message Caregiver', CareColors.primary, CareColors.primarySoft, () => messageProfessional(context, ref, booking.phone)),
      (Icons.call_outlined, 'Call', 'Caregiver', CareColors.accentBlue, CareColors.accentBlueSoft, () => callProfessional(context, ref, booking.phone)),
      if (booking.can.reschedule) (Icons.edit_calendar_outlined, 'Reschedule', 'Appointment', CareColors.accentViolet, CareColors.accentVioletSoft, () => _reschedule(context, ref)),
      if (booking.can.cancel) (Icons.cancel_outlined, 'Cancel', 'Booking', CareColors.danger, CareColors.dangerSoft, () => _cancel(context, ref)),
    ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (icon, title, sub, color, bg, onTap) in items)
          Expanded(
            child: Semantics(
              button: true,
              label: '$title $sub',
              excludeSemantics: true,
              child: InkWell(
                borderRadius: BorderRadius.circular(CareRadius.tile),
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: CareSpacing.sm, horizontal: 2),
                  child: Column(children: [
                    Container(width: 64, height: 64, decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(CareRadius.tile)), child: Icon(icon, color: color, size: 30)),
                    const SizedBox(height: CareSpacing.sm),
                    Text(title, textAlign: TextAlign.center, style: CareText.tileLabel),
                    Text(sub, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, color: CareColors.textMuted)),
                  ]),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ExploreCard extends StatelessWidget {
  const _ExploreCard({required this.onExplore});
  final VoidCallback onExplore;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(CareSpacing.lg),
    decoration: BoxDecoration(color: CareColors.primarySoft, borderRadius: BorderRadius.circular(CareRadius.card)),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: CareSpacing.md,
      spacing: CareSpacing.md,
      children: [
        const Row(mainAxisSize: MainAxisSize.min, children: [
          CircleAvatar(radius: 28, backgroundColor: Colors.white, child: Icon(Icons.verified_user_outlined, color: CareColors.primaryDark, size: 30)),
          SizedBox(width: CareSpacing.md),
          Flexible(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Need additional support?', style: CareText.tileLabel),
              Text('Explore other caregiving services for your loved ones.', style: TextStyle(fontSize: 14.5, color: CareColors.textMuted)),
            ]),
          ),
        ]),
        FilledButton(
          onPressed: onExplore,
          style: FilledButton.styleFrom(backgroundColor: CareColors.primaryDark, shape: const StadiumBorder(), minimumSize: const Size(48, CareSizes.minTouch)),
          child: const Row(mainAxisSize: MainAxisSize.min, children: [Text('Explore Services', style: TextStyle(fontWeight: FontWeight.w700)), SizedBox(width: 6), Icon(Icons.arrow_forward, size: 20)]),
        ),
      ],
    ),
  );
}

class _RescheduleSheet extends ConsumerStatefulWidget {
  const _RescheduleSheet({required this.booking});
  final CareBooking booking;

  @override
  ConsumerState<_RescheduleSheet> createState() => _RescheduleSheetState();
}

class _RescheduleSheetState extends ConsumerState<_RescheduleSheet> {
  String? _date;
  int? _minute;
  bool _busy = false;
  String? _error;

  Future<void> _save() async {
    if (_date == null || _minute == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(findCaregiversRepositoryProvider).reschedule(widget.booking.id, _date!, _minute!);
      ref.invalidate(professionalSlotsProvider(widget.booking.professionalId));
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = AppFailure.fromError(e).message);
      ref.invalidate(professionalSlotsProvider(widget.booking.professionalId));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final slots = ref.watch(professionalSlotsProvider(widget.booking.professionalId));
    return Padding(
      padding: const EdgeInsets.fromLTRB(CareSpacing.xl, 0, CareSpacing.xl, CareSpacing.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Choose a new time', style: CareText.sectionTitle),
          const SizedBox(height: CareSpacing.md),
          slots.when(
            loading: () => const CareInlineLoading(),
            error: (e, _) => CareInlineError(message: AppFailure.fromError(e).message),
            data: (days) {
              final open = days.where((d) => d.slots.any((s) => s.available)).toList();
              if (open.isEmpty) return const Text('No other open times this week.', style: CareText.cardBody);
              final day = open.where((d) => d.date == _date).firstOrNull ?? open.first;
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final d in open)
                    ChoiceChip(
                      label: Text(DateFormat('EEE d MMM').format(d.day)),
                      selected: d.date == day.date,
                      onSelected: (_) => setState(() {
                        _date = d.date;
                        _minute = null;
                      }),
                    ),
                ]),
                const SizedBox(height: CareSpacing.md),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final s in day.slots.where((s) => s.available))
                    ChoiceChip(
                      label: Text(slotLabel(s.startMinute)),
                      selected: _date == day.date && _minute == s.startMinute,
                      onSelected: (_) => setState(() {
                        _date = day.date;
                        _minute = s.startMinute;
                      }),
                    ),
                ]),
              ]);
            },
          ),
          if (_error != null) ...[const SizedBox(height: CareSpacing.md), CareInlineError(message: _error!)],
          const SizedBox(height: CareSpacing.lg),
          SizedBox(
            height: CareSizes.buttonHeight,
            child: FilledButton(
              onPressed: _busy || _minute == null ? null : _save,
              style: FilledButton.styleFrom(backgroundColor: CareColors.primaryDark, shape: const StadiumBorder()),
              child: Text(_busy ? 'Saving…' : 'Reschedule', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReviewSheet extends ConsumerStatefulWidget {
  const _ReviewSheet({required this.booking});
  final CareBooking booking;

  @override
  ConsumerState<_ReviewSheet> createState() => _ReviewSheetState();
}

class _ReviewSheetState extends ConsumerState<_ReviewSheet> {
  int _rating = 0;
  final _comment = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(findCaregiversRepositoryProvider).review(widget.booking.id, _rating, _comment.text);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = AppFailure.fromError(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(CareSpacing.xl, 0, CareSpacing.xl, MediaQuery.viewInsetsOf(context).bottom + CareSpacing.xl),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('How was ${widget.booking.professionalName}?', style: CareText.sectionTitle),
        const SizedBox(height: CareSpacing.md),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var i = 1; i <= 5; i++)
            IconButton(
              tooltip: '$i star${i == 1 ? '' : 's'}',
              iconSize: 44,
              onPressed: () => setState(() => _rating = i),
              icon: Icon(i <= _rating ? Icons.star_rounded : Icons.star_outline_rounded, color: CareColors.accentAmber),
            ),
        ]),
        TextField(controller: _comment, minLines: 2, maxLines: 4, maxLength: 1000, decoration: const InputDecoration(labelText: 'Your review (optional)')),
        if (_error != null) ...[const SizedBox(height: CareSpacing.sm), CareInlineError(message: _error!)],
        const SizedBox(height: CareSpacing.md),
        SizedBox(
          height: CareSizes.buttonHeight,
          child: FilledButton(
            onPressed: _busy || _rating == 0 ? null : _submit,
            style: FilledButton.styleFrom(backgroundColor: CareColors.primaryDark, shape: const StadiumBorder()),
            child: const Text('Post Review', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ),
        ),
      ],
    ),
  );
}
