import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../data/find_caregivers_repository.dart';
import '../domain/find_caregivers_models.dart';
import 'caregiver_widgets.dart';

/// Find Caregivers: search verified professionals by name, skill or location, filter by service,
/// save favourites and open a profile. [elderId] is set when a family caregiver books for a
/// linked loved one; null for an elder booking for themself.
class FindCaregiversScreen extends ConsumerStatefulWidget {
  const FindCaregiversScreen({super.key, this.elderId, this.initialService});
  final String? elderId;
  final String? initialService;

  @override
  ConsumerState<FindCaregiversScreen> createState() => _FindCaregiversScreenState();
}

class _FindCaregiversScreenState extends ConsumerState<FindCaregiversScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  String _q = '';
  late String? _service = widget.initialService;
  bool _savedOnly = false;

  CaregiverQuery get _query => (q: _q, service: _service, favorites: _savedOnly);

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearch(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => setState(() => _q = v));
  }

  void _openProfile(Professional p) {
    final q = widget.elderId == null ? '' : '?elderId=${widget.elderId}';
    context.push('/find-caregivers/${p.id}$q');
  }

  @override
  Widget build(BuildContext context) {
    final results = ref.watch(caregiverSearchProvider(_query));
    final upcoming = ref.watch(upcomingBookingsProvider(widget.elderId)).value ?? const <CareBooking>[];

    return Scaffold(
      backgroundColor: CareColors.background,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(caregiverSearchProvider(_query));
            ref.invalidate(upcomingBookingsProvider(widget.elderId));
          },
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(child: _Header(onBack: () => context.canPop() ? context.pop() : context.go('/'))),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, CareSpacing.lg, CareSpacing.screenH - 4, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(color: CareColors.surface, borderRadius: BorderRadius.circular(CareRadius.pill), boxShadow: CareShadows.tile),
                          child: TextField(
                            controller: _search,
                            onChanged: _onSearch,
                            textInputAction: TextInputAction.search,
                            style: const TextStyle(fontSize: 17, color: CareColors.inputText),
                            decoration: const InputDecoration(
                              hintText: 'Search by name, skill, or location…',
                              prefixIcon: Icon(Icons.search, size: 28),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              contentPadding: EdgeInsets.symmetric(vertical: 18),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: CareSpacing.md),
                      Tooltip(
                        message: _savedOnly ? 'Show all caregivers' : 'Show saved only',
                        child: Material(
                          color: _savedOnly ? CareColors.primaryDark : CareColors.surface,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CareRadius.tile)),
                          elevation: 0,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(CareRadius.tile),
                            onTap: () => setState(() => _savedOnly = !_savedOnly),
                            child: SizedBox(
                              width: 58,
                              height: 58,
                              child: Icon(_savedOnly ? Icons.favorite : Icons.tune, color: _savedOnly ? Colors.white : CareColors.textDark),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 76,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: CareSpacing.screenH - 4, vertical: CareSpacing.md),
                    children: [
                      for (final s in findCareServices)
                        Padding(
                          padding: const EdgeInsets.only(right: CareSpacing.sm),
                          child: ChoiceChip(
                            label: Text(s.label),
                            selected: _service == s.type,
                            showCheckmark: false,
                            labelStyle: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: _service == s.type ? Colors.white : CareColors.textDark),
                            selectedColor: CareColors.primaryDark,
                            backgroundColor: CareColors.neutralSoft,
                            side: BorderSide.none,
                            shape: const StadiumBorder(),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            onSelected: (_) => setState(() => _service = s.type),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (upcoming.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, 0, CareSpacing.screenH - 4, CareSpacing.md),
                    child: _UpcomingStrip(bookings: upcoming),
                  ),
                ),
              ...results.when(
                loading: () => [const SliverFillRemaining(hasScrollBody: false, child: CareInlineLoading())],
                error: (e, _) => [
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: CareErrorState(message: AppFailure.fromError(e).message, onRetry: () => ref.invalidate(caregiverSearchProvider(_query))),
                  ),
                ],
                data: (list) => list.isEmpty
                    ? [
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: CareEmptyState(
                            icon: _savedOnly ? Icons.favorite_border : Icons.person_search_outlined,
                            title: _savedOnly ? 'No saved caregivers' : 'No caregivers found',
                            message: _savedOnly
                                ? 'Tap the heart on a caregiver to save them here.'
                                : (_q.isNotEmpty || _service != null)
                                    ? 'Try another name, skill or city, or choose All.'
                                    : 'No verified caregivers are available yet. Please check again later.',
                          ),
                        ),
                      ]
                    : [
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, 0, CareSpacing.screenH - 4, CareSpacing.xl),
                          sliver: SliverList.separated(
                            itemCount: list.length,
                            separatorBuilder: (_, _) => const SizedBox(height: CareSpacing.md),
                            itemBuilder: (_, i) => _CaregiverCard(professional: list[i], onOpen: () => _openProfile(list[i])),
                          ),
                        ),
                      ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.onBack});
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(CareSpacing.sm, CareSpacing.sm, CareSpacing.sm, 0),
    child: Row(
      children: [
        IconButton(onPressed: onBack, tooltip: 'Back', icon: const Icon(Icons.arrow_back, size: 30, color: CareColors.textDark)),
        Expanded(
          child: Column(
            children: [
              Semantics(header: true, child: Text('Find Caregivers', style: CareText.sectionTitle, textAlign: TextAlign.center)),
              SizedBox(height: 4),
              Text('Choose from verified and trusted professionals', style: CareText.cardBody, textAlign: TextAlign.center),
            ],
          ),
        ),
        const SizedBox(width: 48),
      ],
    ),
  );
}

class _UpcomingStrip extends StatelessWidget {
  const _UpcomingStrip({required this.bookings});
  final List<CareBooking> bookings;

  @override
  Widget build(BuildContext context) {
    final b = bookings.first;
    final when = DateFormat('EEE, d MMM · h:mm a').format(b.startAt);
    return Material(
      color: CareColors.primarySoft,
      borderRadius: BorderRadius.circular(CareRadius.tile),
      child: InkWell(
        borderRadius: BorderRadius.circular(CareRadius.tile),
        onTap: () => context.push('/care-bookings/${b.id}'),
        child: Padding(
          padding: const EdgeInsets.all(CareSpacing.lg),
          child: Row(
            children: [
              const Icon(Icons.event_available, color: CareColors.primaryDark, size: 30),
              const SizedBox(width: CareSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(bookings.length == 1 ? 'Upcoming visit' : 'Upcoming visits (${bookings.length})', style: CareText.tileLabel),
                    Text('${b.professionalName} · $when', style: CareText.cardBody.copyWith(fontSize: 15)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: CareColors.primaryDark),
            ],
          ),
        ),
      ),
    );
  }
}

class _CaregiverCard extends StatelessWidget {
  const _CaregiverCard({required this.professional, required this.onOpen});
  final Professional professional;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final p = professional;
    final tags = p.skills.isNotEmpty ? p.skills : p.serviceTypes.map(serviceName).toList();
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(CareRadius.card), boxShadow: CareShadows.tile),
      child: Material(
        color: CareColors.surface,
        borderRadius: BorderRadius.circular(CareRadius.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(CareSpacing.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ProAvatar(id: p.id, name: p.fullName, photoVersion: p.photoUpdatedAt, verified: p.verified, size: 104),
                const SizedBox(width: CareSpacing.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(p.fullName, style: CareText.cardTitle.copyWith(fontSize: 20)),
                                Text(p.headline ?? serviceName(p.primaryService), style: CareText.cardBody),
                              ],
                            ),
                          ),
                          FavoriteButton(professional: p),
                        ],
                      ),
                      const SizedBox(height: CareSpacing.xs),
                      Wrap(
                        spacing: CareSpacing.md,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          RatingLine(rating: p.rating),
                          if (p.city != null)
                            Row(mainAxisSize: MainAxisSize.min, children: [
                              const Icon(Icons.location_on_outlined, size: 20, color: CareColors.textDark),
                              const SizedBox(width: 2),
                              Text(p.city!, style: const TextStyle(fontSize: 16, color: CareColors.textDark)),
                            ]),
                          if (p.yearsExperience != null) Text('${p.yearsExperience}+ yrs', style: const TextStyle(fontSize: 15, color: CareColors.textMuted)),
                        ],
                      ),
                      if (tags.isNotEmpty) ...[
                        const SizedBox(height: CareSpacing.sm),
                        Wrap(spacing: 6, runSpacing: 6, children: [for (final t in tags.take(3)) SkillTag(t)]),
                      ],
                      const SizedBox(height: CareSpacing.sm),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              p.hourlyRatePaise == null ? '' : '${rupees(p.hourlyRatePaise!)}/hr',
                              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: CareColors.textDark),
                            ),
                          ),
                          TextButton(
                            onPressed: onOpen,
                            style: TextButton.styleFrom(
                              backgroundColor: CareColors.primarySoft,
                              foregroundColor: CareColors.primaryDark,
                              shape: const StadiumBorder(),
                              minimumSize: const Size(48, CareSizes.minTouch),
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                            ),
                            child: const Row(mainAxisSize: MainAxisSize.min, children: [Text('View Profile'), SizedBox(width: 6), Icon(Icons.arrow_forward, size: 20)]),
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
      ),
    );
  }
}
