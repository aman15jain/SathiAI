import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/services/phone_service.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../data/find_caregivers_repository.dart';
import '../domain/find_caregivers_models.dart';
import 'caregiver_widgets.dart';

/// Opens a chat with the professional: WhatsApp for an international number, otherwise SMS.
Future<void> messageProfessional(BuildContext context, WidgetRef ref, String? phone) async {
  final messenger = ScaffoldMessenger.of(context);
  if (phone == null || phone.trim().isEmpty) {
    messenger.showSnackBar(const SnackBar(content: Text('This caregiver has not added a phone number.')));
    return;
  }
  final service = ref.read(phoneServiceProvider);
  final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
  var ok = false;
  try {
    ok = phone.trim().startsWith('+') && digits.length >= 8 ? await service.openWhatsApp(digits) : await service.sms(phone);
  } catch (_) {}
  if (!ok) messenger.showSnackBar(const SnackBar(content: Text("Couldn't open messaging on this device.")));
}

Future<void> callProfessional(BuildContext context, WidgetRef ref, String? phone) async {
  final messenger = ScaffoldMessenger.of(context);
  var ok = false;
  if (phone != null && phone.trim().isNotEmpty) {
    try {
      ok = await ref.read(phoneServiceProvider).call(phone);
    } catch (_) {}
  }
  if (!ok) messenger.showSnackBar(SnackBar(content: Text(phone == null ? 'This caregiver has not added a phone number.' : "Couldn't open the phone dialer.")));
}

const _serviceStyles = [
  (icon: Icons.favorite_border, color: CareColors.primary, bg: CareColors.primarySoft),
  (icon: Icons.medication_outlined, color: CareColors.accentWarm, bg: CareColors.accentWarmSoft),
  (icon: Icons.directions_walk, color: CareColors.accentBlue, bg: CareColors.accentBlueSoft),
  (icon: Icons.groups_outlined, color: CareColors.accentViolet, bg: CareColors.accentVioletSoft),
];

/// Caregiver Profile: photo, verification, rating, experience, rate, About / Reviews / Services /
/// Availability, then Message and Book Now. Booking picks a real open slot from the backend.
class CaregiverProfileScreen extends ConsumerStatefulWidget {
  const CaregiverProfileScreen({super.key, required this.professionalId, this.elderId});
  final String professionalId;
  final String? elderId;

  @override
  ConsumerState<CaregiverProfileScreen> createState() => _CaregiverProfileScreenState();
}

class _CaregiverProfileScreenState extends ConsumerState<CaregiverProfileScreen> {
  final _keys = {for (final k in ['about', 'reviews', 'services', 'availability']) k: GlobalKey()};
  String _tab = 'about';
  String? _serviceId;
  String? _date;
  int? _minute;

  void _jump(String tab) {
    setState(() => _tab = tab);
    final ctx = _keys[tab]!.currentContext;
    if (ctx != null) Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 350), alignment: 0.05);
  }

  Future<void> _book(Professional p) async {
    if (!p.bookable) return;
    if (_date == null || _minute == null) {
      _jump('availability');
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choose a date and time first.')));
      return;
    }
    final service = p.services.where((s) => s.id == _serviceId).firstOrNull ?? (p.services.length == 1 ? p.services.first : null);
    if (p.services.length > 1 && service == null) {
      _jump('services');
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choose the service you need.')));
      return;
    }
    final booking = await showModalBottomSheet<CareBooking>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _BookingSheet(professional: p, service: service, date: _date!, startMinute: _minute!, elderId: widget.elderId),
    );
    if (booking != null && mounted) {
      ref.invalidate(professionalSlotsProvider(p.id));
      ref.invalidate(upcomingBookingsProvider);
      context.pushReplacement('/care-bookings/${booking.id}?confirmed=1');
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(professionalDetailProvider(widget.professionalId));
    return Scaffold(
      backgroundColor: CareColors.background,
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => SafeArea(
          child: Column(children: [
            Align(alignment: Alignment.centerLeft, child: BackButton(onPressed: () => context.pop())),
            Expanded(child: CareErrorState(message: AppFailure.fromError(e).message, onRetry: () => ref.invalidate(professionalDetailProvider(widget.professionalId)))),
          ]),
        ),
        data: (p) => _body(p),
      ),
      bottomNavigationBar: async.value == null
          ? null
          : SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(CareSpacing.lg, CareSpacing.md, CareSpacing.lg, CareSpacing.md),
                decoration: const BoxDecoration(color: CareColors.surface, boxShadow: CareShadows.tile),
                child: Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: SizedBox(
                        height: CareSizes.buttonHeight,
                        child: FilledButton.tonalIcon(
                          onPressed: () => messageProfessional(context, ref, async.value!.phone),
                          style: FilledButton.styleFrom(backgroundColor: CareColors.primarySoft, foregroundColor: CareColors.primaryDark, shape: const StadiumBorder()),
                          icon: const Icon(Icons.chat_bubble_outline),
                          label: const Text('Message', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ),
                    const SizedBox(width: CareSpacing.md),
                    Expanded(
                      flex: 3,
                      child: SizedBox(
                        height: CareSizes.buttonHeight,
                        child: FilledButton(
                          onPressed: async.value!.bookable ? () => _book(async.value!) : null,
                          style: FilledButton.styleFrom(backgroundColor: CareColors.primaryDark, shape: const StadiumBorder()),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(async.value!.bookable ? 'Book Now' : 'Not taking bookings', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                              if (async.value!.bookable) ...[const SizedBox(width: 8), const Icon(Icons.arrow_forward)],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _body(Professional p) {
    final width = MediaQuery.sizeOf(context).width;
    final heroHeight = (width * 0.95).clamp(300.0, 420.0);
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(professionalDetailProvider(p.id));
        ref.invalidate(professionalSlotsProvider(p.id));
      },
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          SizedBox(
            height: heroHeight + 40,
            child: Stack(
              children: [
                Positioned.fill(bottom: 40, child: _HeroPhoto(p: p)),
                Positioned(
                  top: MediaQuery.paddingOf(context).top + CareSpacing.sm,
                  left: CareSpacing.lg,
                  right: CareSpacing.lg,
                  child: Row(
                    children: [
                      DecoratedBox(
                        decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle, boxShadow: CareShadows.tile),
                        child: IconButton(tooltip: 'Back', onPressed: () => context.pop(), icon: const Icon(Icons.arrow_back, color: CareColors.textDark)),
                      ),
                      const Spacer(),
                      FavoriteButton(professional: p, filled: true),
                    ],
                  ),
                ),
                if (p.verified)
                  Positioned(
                    left: CareSpacing.lg,
                    bottom: 56,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(color: CareColors.primary, borderRadius: BorderRadius.circular(CareRadius.pill)),
                      child: const Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.check, color: Colors.white, size: 20),
                        SizedBox(width: 6),
                        Text('Verified', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                      ]),
                    ),
                  ),
                Positioned(right: CareSpacing.lg, bottom: 56, child: _StatsCard(p: p)),
              ],
            ),
          ),
          Transform.translate(
            offset: const Offset(0, -32),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: CareSpacing.md),
              padding: const EdgeInsets.all(CareSpacing.xl - 4),
              decoration: BoxDecoration(color: CareColors.surface, borderRadius: BorderRadius.circular(CareRadius.card), boxShadow: CareShadows.tile),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(p.fullName, style: CareText.brandName.copyWith(color: CareColors.textDark, fontSize: 28)),
                          const SizedBox(height: 2),
                          Text(p.headline ?? serviceName(p.primaryService), style: CareText.featureLabel.copyWith(fontSize: 18)),
                        ]),
                      ),
                      if (p.hourlyRatePaise != null) Text('${rupees(p.hourlyRatePaise!)}/hr', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: CareColors.textDark)),
                    ],
                  ),
                  if (p.skills.isNotEmpty || p.serviceTypes.isNotEmpty) ...[
                    const SizedBox(height: CareSpacing.md),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final t in p.skills.isNotEmpty ? p.skills : p.serviceTypes.map(serviceName)) SkillTag(t, icon: Icons.check_circle_outline),
                    ]),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: CareSpacing.md),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final (key, label) in [('about', 'About'), ('reviews', 'Reviews (${p.rating.count})'), ('services', 'Services'), ('availability', 'Availability')])
                  Padding(
                    padding: const EdgeInsets.only(right: CareSpacing.sm),
                    child: ChoiceChip(
                      label: Text(label),
                      selected: _tab == key,
                      showCheckmark: false,
                      labelStyle: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: _tab == key ? Colors.white : CareColors.textDark),
                      selectedColor: CareColors.primaryDark,
                      backgroundColor: CareColors.neutralSoft,
                      side: BorderSide.none,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      onSelected: (_) => _jump(key),
                    ),
                  ),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(CareSpacing.lg + 4, CareSpacing.lg, CareSpacing.lg + 4, CareSpacing.xxl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Section(key: _keys['about'], title: 'About Me', child: Text(p.about?.trim().isNotEmpty == true ? p.about! : 'This caregiver has not written an introduction yet.', style: CareText.body)),
                _Section(key: _keys['services'], title: 'Services I Offer', child: _services(p)),
                _Section(key: _keys['reviews'], title: 'Reviews (${p.rating.count})', actionLabel: p.rating.count > 1 ? 'See All' : null, onAction: () => _allReviews(p), child: _reviews(p)),
                _Section(key: _keys['availability'], title: 'Availability', child: _availability(p)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _services(Professional p) {
    if (p.services.isEmpty) {
      return Wrap(spacing: 8, runSpacing: 8, children: [for (final t in p.serviceTypes) SkillTag(serviceName(t))]);
    }
    final selectable = p.services.length > 1;
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth >= 560 ? (c.maxWidth - 3 * CareSpacing.md) / 4 : (c.maxWidth - CareSpacing.md) / 2;
      return Wrap(
        spacing: CareSpacing.md,
        runSpacing: CareSpacing.md,
        children: [
          for (final (i, s) in p.services.indexed)
            SizedBox(
              width: w,
              child: Builder(builder: (context) {
                final style = _serviceStyles[i % _serviceStyles.length];
                final selected = _serviceId == s.id;
                return Semantics(
                  button: selectable,
                  selected: selected,
                  child: Material(
                    color: style.bg,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(CareRadius.tile),
                      side: BorderSide(color: selected ? CareColors.primaryDark : Colors.transparent, width: 2.5),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(CareRadius.tile),
                      onTap: selectable ? () => setState(() => _serviceId = s.id) : null,
                      child: Padding(
                        padding: const EdgeInsets.all(CareSpacing.lg),
                        child: Column(children: [
                          Icon(selected ? Icons.check_circle : style.icon, color: selected ? CareColors.primaryDark : style.color, size: 36),
                          const SizedBox(height: CareSpacing.sm),
                          Text(s.title, textAlign: TextAlign.center, style: CareText.tileLabel.copyWith(fontSize: 17)),
                          if (s.description != null) ...[
                            const SizedBox(height: 4),
                            Text(s.description!, textAlign: TextAlign.center, style: CareText.cardBody.copyWith(fontSize: 14.5)),
                          ],
                        ]),
                      ),
                    ),
                  ),
                );
              }),
            ),
        ],
      );
    });
  }

  Widget _reviews(Professional p) {
    if (p.reviews.isEmpty) return const Text('No reviews yet. Families can review a visit after it is completed.', style: CareText.cardBody);
    return Column(children: [for (final r in p.reviews.take(2)) _ReviewTile(review: r)]);
  }

  void _allReviews(Professional p) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        builder: (context, controller) => Consumer(
          builder: (context, ref, _) => ref.watch(professionalReviewsProvider(p.id)).when(
            loading: () => const CareInlineLoading(),
            error: (e, _) => CareErrorState(message: AppFailure.fromError(e).message),
            data: (list) => ListView(
              controller: controller,
              padding: const EdgeInsets.all(CareSpacing.lg),
              children: [Text('Reviews (${list.length})', style: CareText.sectionTitle), const SizedBox(height: CareSpacing.md), for (final r in list) _ReviewTile(review: r)],
            ),
          ),
        ),
      ),
    );
  }

  Widget _availability(Professional p) {
    if (!p.bookable) return const Text('This caregiver has not opened any time slots yet.', style: CareText.cardBody);
    return ref.watch(professionalSlotsProvider(p.id)).when(
      loading: () => const CareInlineLoading(),
      error: (e, _) => CareInlineError(message: AppFailure.fromError(e).message),
      data: (days) {
        final selected = days.where((d) => d.date == _date).firstOrNull ?? days.where((d) => d.slots.any((s) => s.available)).firstOrNull ?? days.firstOrNull;
        if (selected == null) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final d in days)
                  Padding(
                    padding: const EdgeInsets.only(right: CareSpacing.sm),
                    child: _DayChip(
                      day: d.day,
                      selected: d.date == selected.date,
                      hasSlots: d.slots.any((s) => s.available),
                      onTap: () => setState(() {
                        _date = d.date;
                        _minute = null;
                      }),
                    ),
                  ),
              ]),
            ),
            const SizedBox(height: CareSpacing.md),
            if (!selected.slots.any((s) => s.available))
              const Text('No open times on this day. Please pick another day.', style: CareText.cardBody)
            else
              Wrap(
                spacing: CareSpacing.sm,
                runSpacing: CareSpacing.sm,
                children: [
                  for (final s in selected.slots)
                    ChoiceChip(
                      label: Text(slotLabel(s.startMinute)),
                      selected: _date == selected.date && _minute == s.startMinute,
                      showCheckmark: false,
                      labelStyle: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: !s.available ? CareColors.textMuted : (_date == selected.date && _minute == s.startMinute ? Colors.white : CareColors.textDark),
                        decoration: s.available ? null : TextDecoration.lineThrough,
                      ),
                      selectedColor: CareColors.primaryDark,
                      backgroundColor: CareColors.surface,
                      side: const BorderSide(color: CareColors.cardBorder),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      tooltip: s.available ? null : 'Already booked',
                      onSelected: s.available
                          ? (_) => setState(() {
                              _date = selected.date;
                              _minute = s.startMinute;
                            })
                          : null,
                    ),
                ],
              ),
            const SizedBox(height: CareSpacing.sm),
            const Text('Each visit is 1 hour.', style: TextStyle(fontSize: 14, color: CareColors.textMuted)),
          ],
        );
      },
    );
  }
}

class _HeroPhoto extends ConsumerWidget {
  const _HeroPhoto({required this.p});
  final Professional p;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photo = ref.watch(professionalPhotoProvider((id: p.id, version: p.photoUpdatedAt))).value;
    if (photo != null) return Image.memory(photo, fit: BoxFit.cover, alignment: Alignment.topCenter, gaplessPlayback: true);
    return Container(
      color: CareColors.primarySoft,
      alignment: Alignment.center,
      child: Text(
        p.fullName.trim().split(RegExp(r'\s+')).take(2).map((w) => w.isEmpty ? '' : w[0].toUpperCase()).join(),
        style: const TextStyle(fontSize: 96, fontWeight: FontWeight.w800, color: CareColors.primaryTint),
      ),
    );
  }
}

class _StatsCard extends StatelessWidget {
  const _StatsCard({required this.p});
  final Professional p;

  @override
  Widget build(BuildContext context) {
    const value = TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: CareColors.textDark);
    const label = TextStyle(fontSize: 13.5, color: CareColors.textMuted);
    return Container(
      constraints: const BoxConstraints(maxWidth: 250),
      padding: const EdgeInsets.all(CareSpacing.md),
      decoration: BoxDecoration(color: CareColors.surface.withValues(alpha: 0.94), borderRadius: BorderRadius.circular(CareRadius.tile), boxShadow: CareShadows.tile),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.star_rounded, color: CareColors.accentAmber, size: 30),
            const SizedBox(width: 4),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.rating.average?.toStringAsFixed(1) ?? 'New', style: value),
              Text('(${p.rating.count} reviews)', style: label),
            ]),
            if (p.yearsExperience != null) ...[
              const SizedBox(width: CareSpacing.md),
              const Icon(Icons.groups_outlined, color: CareColors.primary, size: 28),
              const SizedBox(width: 4),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${p.yearsExperience}+', style: value),
                const Text('Years Exp.', style: label),
              ]),
            ],
          ]),
          if (p.city != null) ...[
            const Divider(height: CareSpacing.lg),
            Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.location_on_outlined, color: CareColors.primary),
              const SizedBox(width: 6),
              Text(p.city!, style: value.copyWith(fontSize: 17)),
            ]),
          ],
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({super.key, required this.title, required this.child, this.actionLabel, this.onAction});
  final String title;
  final Widget child;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: CareSpacing.xl),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Expanded(child: Semantics(header: true, child: Text(title, style: CareText.sectionTitle))),
          if (actionLabel != null)
            TextButton(onPressed: onAction, child: Row(mainAxisSize: MainAxisSize.min, children: [Text(actionLabel!), const SizedBox(width: 4), const Icon(Icons.arrow_forward, size: 18)])),
        ]),
        const SizedBox(height: CareSpacing.sm),
        child,
      ],
    ),
  );
}

class _ReviewTile extends StatelessWidget {
  const _ReviewTile({required this.review});
  final ProReview review;

  @override
  Widget build(BuildContext context) {
    final ago = DateTime.now().difference(review.createdAt);
    final when = ago.inDays >= 14 ? '${ago.inDays ~/ 7} weeks ago' : (ago.inDays >= 1 ? '${ago.inDays} day${ago.inDays == 1 ? '' : 's'} ago' : 'Today');
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: CareSpacing.md),
      padding: const EdgeInsets.all(CareSpacing.lg),
      decoration: BoxDecoration(color: CareColors.surface, borderRadius: BorderRadius.circular(CareRadius.tile), boxShadow: CareShadows.tile),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 26,
            backgroundColor: CareColors.accentPeachSoft,
            child: Text(review.authorName.isEmpty ? '?' : review.authorName[0].toUpperCase(), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: CareColors.accentWarm)),
          ),
          const SizedBox(width: CareSpacing.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(review.authorName, style: CareText.tileLabel),
              const SizedBox(height: 2),
              Row(children: [
                for (var i = 1; i <= 5; i++) Icon(i <= review.rating ? Icons.star_rounded : Icons.star_outline_rounded, color: CareColors.accentAmber, size: 20),
                const SizedBox(width: 8),
                Text(when, style: const TextStyle(fontSize: 14, color: CareColors.textMuted)),
              ]),
              if (review.comment != null) ...[const SizedBox(height: 6), Text(review.comment!, style: CareText.cardBody)],
            ]),
          ),
        ],
      ),
    );
  }
}

class _DayChip extends StatelessWidget {
  const _DayChip({required this.day, required this.selected, required this.hasSlots, required this.onTap});
  final DateTime day;
  final bool selected;
  final bool hasSlots;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : (hasSlots ? CareColors.textDark : CareColors.textMuted);
    return Semantics(
      button: true,
      selected: selected,
      label: DateFormat('EEEE d MMMM').format(day),
      excludeSemantics: true,
      child: Material(
        color: selected ? CareColors.primaryDark : CareColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CareRadius.tile), side: const BorderSide(color: CareColors.cardBorder)),
        child: InkWell(
          borderRadius: BorderRadius.circular(CareRadius.tile),
          onTap: onTap,
          child: SizedBox(
            width: 72,
            height: 92,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(DateFormat('EEE').format(day), style: TextStyle(fontSize: 15, color: fg)),
              Text('${day.day}', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: fg)),
              Text(DateFormat('MMM').format(day), style: TextStyle(fontSize: 14, color: fg)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Review and confirm: service, time, visit address and how payment works, then book.
class _BookingSheet extends ConsumerStatefulWidget {
  const _BookingSheet({required this.professional, required this.service, required this.date, required this.startMinute, this.elderId});
  final Professional professional;
  final ProService? service;
  final String date;
  final int startMinute;
  final String? elderId;

  @override
  ConsumerState<_BookingSheet> createState() => _BookingSheetState();
}

class _BookingSheetState extends ConsumerState<_BookingSheet> {
  final _address = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    ref.read(findCaregiversRepositoryProvider).lastAddress(elderId: widget.elderId).then((a) {
      if (mounted && a != null && _address.text.isEmpty) _address.text = a;
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_address.text.trim().length < 5) {
      setState(() => _error = 'Enter the full address where the caregiver should come.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final b = await ref.read(findCaregiversRepositoryProvider).book(
        professionalId: widget.professional.id,
        elderId: widget.elderId,
        serviceId: widget.service?.id,
        date: widget.date,
        startMinute: widget.startMinute,
        address: _address.text.trim(),
      );
      if (mounted) Navigator.of(context).pop(b);
    } catch (e) {
      if (mounted) setState(() => _error = AppFailure.fromError(e).message);
      ref.invalidate(professionalSlotsProvider(widget.professional.id));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.professional;
    final day = DateTime.parse(widget.date);
    final rows = [
      (Icons.calendar_today_outlined, 'Date', DateFormat('EEE, d MMM yyyy').format(day)),
      (Icons.schedule, 'Time', '${slotLabel(widget.startMinute)} – ${slotLabel(widget.startMinute + 60)} (1 hour)'),
      (Icons.favorite_border, 'Service', widget.service?.title ?? p.headline ?? serviceName(p.primaryService)),
      (Icons.account_balance_wallet_outlined, 'Payment', 'Pay ${p.fullName.split(' ').first} directly (cash or UPI) at the visit'),
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(CareSpacing.xl, 0, CareSpacing.xl, MediaQuery.viewInsetsOf(context).bottom + CareSpacing.xl),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Book ${p.fullName}', style: CareText.sectionTitle),
            const SizedBox(height: CareSpacing.md),
            for (final (icon, label, value) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(icon, color: CareColors.primary),
                  const SizedBox(width: CareSpacing.md),
                  SizedBox(width: 84, child: Text(label, style: CareText.cardBody)),
                  Expanded(child: Text(value, style: CareText.tileLabel.copyWith(fontSize: 16.5))),
                ]),
              ),
            const SizedBox(height: CareSpacing.md),
            TextField(
              controller: _address,
              minLines: 2,
              maxLines: 3,
              maxLength: 300,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Visit address', hintText: 'House no., street, area, city', prefixIcon: Icon(Icons.location_on_outlined)),
            ),
            if (_error != null) ...[const SizedBox(height: CareSpacing.sm), CareInlineError(message: _error!)],
            const SizedBox(height: CareSpacing.md),
            Row(children: [
              const Expanded(child: Text('Total amount', style: CareText.cardBody)),
              Text(rupees(p.hourlyRatePaise ?? 0), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: CareColors.textDark)),
            ]),
            const SizedBox(height: CareSpacing.lg),
            SizedBox(
              height: CareSizes.buttonHeight,
              child: FilledButton(
                onPressed: _busy ? null : _confirm,
                style: FilledButton.styleFrom(backgroundColor: CareColors.primaryDark, shape: const StadiumBorder()),
                child: _busy
                    ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white))
                    : const Text('Confirm Booking', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
