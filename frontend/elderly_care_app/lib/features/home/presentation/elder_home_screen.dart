import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../core/services/sync_queue_service.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/big_button.dart';
import '../../../shared/widgets/care/care_connect_logo.dart';
import '../../../shared/widgets/care/care_pill.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../../auth/application/auth_controller.dart';
import '../../medicines/application/medicines_providers.dart';
import '../../medication_safety/application/medication_safety_providers.dart';
import '../../medication_safety/presentation/safety_dashboard_widgets.dart';
import '../../wearables/application/wearables_providers.dart';
import '../../wearables/presentation/wearable_summary_card.dart';
import '../../medicines/data/medicines_repository.dart';
import '../../medicines/domain/dose_window.dart';
import '../../medicines/domain/medicine_models.dart';
import '../../communication/application/communication_providers.dart';

/// The elder's landing screen — see spec section 34. Talk, Play Game, This Week and
/// Emergency are all real, working buttons (Phases 5-7).
class ElderHomeScreen extends ConsumerStatefulWidget {
  const ElderHomeScreen({super.key});

  @override
  ConsumerState<ElderHomeScreen> createState() => _ElderHomeScreenState();
}

class _ElderHomeScreenState extends ConsumerState<ElderHomeScreen> {
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    // Best-effort, once per app open — see ActivityRepository.recordAppOpened. Not part
    // of build() so it fires once, not on every rebuild.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ref.read(syncQueueServiceProvider).recordAppOpenedWithQueue());
      // Wearables: sync when the app is opened or brought back, if the last sync is stale.
      unawaited(autoSyncWearablesIfStale(ref));
    });
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(autoSyncWearablesIfStale(ref)));
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Flush any queued offline "app opened" ping as soon as connectivity returns, rather than
    // waiting for the next app launch.
    ref.listen(isOnlineProvider, (previous, next) {
      final wasOffline = previous?.value == false;
      final isNowOnline = next.value == true;
      if (wasOffline && isNowOnline) unawaited(ref.read(syncQueueServiceProvider).flushPending());
    });

    final authState = ref.watch(authControllerProvider);
    final name = authState is AuthAuthenticated ? authState.user.displayName : '';
    final nextDoses = ref.watch(nextDosesProvider);
    final schedule = ref.watch(todayScheduleProvider);
    final s = AppStrings.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const CareConnectLogo(markSize: 40, wordmarkSize: 26, showTagline: false),
        actions: [IconButton(icon: const Icon(Icons.person), tooltip: s.navProfile, onPressed: () => context.push('/profile'))],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(nextDosesProvider);
            ref.invalidate(todayScheduleProvider);
            ref.invalidate(safetySummaryProvider(null));
            ref.invalidate(healthSummaryProvider);
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, CareSpacing.xs, CareSpacing.screenH - 4, CareSpacing.xl),
            children: [
              Text(s.goodDay(name), style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 2),
              Text(DateFormat.MMMMEEEEd(s.localeName).format(DateTime.now()), style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(height: CareSpacing.lg),
              _TalkCard(onTap: () => context.push('/voice')),
              const SizedBox(height: CareSpacing.lg),
              nextDoses.when(
                // Keep showing the cards during the 30-second clock re-checks instead of flashing a spinner.
                skipLoadingOnRefresh: true,
                skipLoadingOnReload: true,
                loading: () => const SizedBox(height: 80, child: Center(child: CircularProgressIndicator())),
                error: (e, _) => CareInlineError(message: AppFailure.fromError(e).message),
                data: (views) => views.isEmpty
                    ? const _AllCaughtUpCard()
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (views.length > 1)
                            Padding(
                              padding: const EdgeInsets.only(bottom: CareSpacing.sm),
                              child: Text(
                                s.medicinesHeader(views.length, dueNow: views.any((v) => v.dose.canRespond(DateTime.now()))),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                          for (var i = 0; i < views.length; i++) ...[
                            if (i > 0) const SizedBox(height: CareSpacing.md),
                            // Keyed by dose id so each card keeps its own "submitting" state.
                            _NextMedicineCard(key: ValueKey(views[i].dose.id), view: views[i]),
                          ],
                        ],
                      ),
              ),
              schedule.maybeWhen(
                data: (views) {
                  if (views.isEmpty) return const SizedBox.shrink();
                  final taken = views.where((v) => v.dose.status == DoseStatus.taken).length;
                  return Padding(
                    padding: const EdgeInsets.only(top: CareSpacing.xs),
                    child: Center(
                      child: TextButton.icon(
                        onPressed: () => context.push('/medicines/today'),
                        icon: const Icon(Icons.event_note),
                        label: Text(s.seeFullSchedule(taken, views.length)),
                      ),
                    ),
                  );
                },
                orElse: () => const SizedBox.shrink(),
              ),
              // Emergency sits right after the medicine section so it is visible without scrolling.
              const SizedBox(height: CareSpacing.sm),
              BigButton(label: s.emergency, icon: Icons.warning_amber, color: CareColors.danger, onPressed: () => context.push('/emergency')),
              const SizedBox(height: CareSpacing.lg),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _HomeTile(
                        icon: Icons.extension,
                        color: CareColors.accentViolet,
                        background: CareColors.accentVioletSoft,
                        label: s.playGame,
                        onTap: () => context.push('/games'),
                      ),
                    ),
                    const SizedBox(width: CareSpacing.md),
                    Expanded(
                      child: _HomeTile(
                        icon: Icons.insights,
                        color: CareColors.accentBlue,
                        background: CareColors.accentBlueSoft,
                        label: s.weekActivity,
                        onTap: () => context.push('/activity'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: CareSpacing.md),
              // Find Care: the providers the family saved for this elder (read-only here).
              // Find Care: the family's own providers (read-only) and booking verified caregivers.
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _HomeTile(
                        icon: Icons.medical_services_outlined,
                        color: CareColors.primary,
                        background: CareColors.primarySoft,
                        label: s.myCareTeam,
                        onTap: () => context.push('/care-providers'),
                      ),
                    ),
                    const SizedBox(width: CareSpacing.md),
                    Expanded(
                      child: _HomeTile(
                        icon: Icons.person_search_outlined,
                        color: CareColors.accentViolet,
                        background: CareColors.accentVioletSoft,
                        label: 'Find Caregivers',
                        onTap: () => context.push('/find-caregivers'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: CareSpacing.md),
              // Family calls & chat, with the number of unread messages.
              _HomeTile(
                icon: Icons.forum_outlined,
                color: CareColors.accentBlue,
                background: CareColors.accentBlueSoft,
                label: s.familyConnect,
                badge: ref.watch(unreadMessagesProvider).value?.total ?? 0,
                onTap: () => context.push('/connect'),
              ),
              const SizedBox(height: CareSpacing.lg),
              MedicineSafetySummaryCard(elderId: null, onOpen: () => context.push('/medicines/safety')),
              const SizedBox(height: CareSpacing.lg),
              WearableSummaryCard(elderId: null, onOpen: () => context.push('/wearables')),
              const SizedBox(height: CareSpacing.md),
              // Health Tracker: readings, trends, today's medicines and the watch. Last, so the
              // tiles above keep their places.
              _HomeTile(
                icon: Icons.monitor_heart_outlined,
                color: CareColors.danger,
                background: CareColors.dangerSoft,
                label: s.healthTrackerTitle,
                onTap: () => context.push('/health'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The voice assistant entry — the elder's primary action, so it is the hero of the page.
class _TalkCard extends StatelessWidget {
  const _TalkCard({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final s = AppStrings.of(context);
    return Semantics(
      button: true,
      label: s.talkSemantics,
      excludeSemantics: true,
      child: Material(
        borderRadius: BorderRadius.circular(CareRadius.card),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: const BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [CareColors.primary, CareColors.primaryDark]),
          ),
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(CareSpacing.lg + 4),
              child: Row(
                children: [
                  Container(
                    width: 68,
                    height: 68,
                    decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                    child: const Icon(Icons.mic, size: 36, color: CareColors.primaryDark),
                  ),
                  const SizedBox(width: CareSpacing.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.talk, style: text.headlineSmall?.copyWith(color: Colors.white)),
                        const SizedBox(height: 2),
                        Text(s.talkSubtitle, style: text.bodyMedium?.copyWith(color: Colors.white.withValues(alpha: 0.92))),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: Colors.white, size: 32),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeTile extends StatelessWidget {
  const _HomeTile({required this.icon, required this.color, required this.background, required this.label, required this.onTap, this.badge = 0});
  final IconData icon;
  final Color color;
  final Color background;
  final String label;
  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(CareSpacing.md),
          child: Row(
            children: [
              CareIconTile(icon: icon, color: color, background: background, size: 44),
              const SizedBox(width: CareSpacing.md),
              Expanded(child: Text(label, style: Theme.of(context).textTheme.titleSmall)),
              if (badge > 0) Badge(label: Text('$badge'), largeSize: 26, textStyle: const TextStyle(fontSize: 15)),
            ],
          ),
        ),
      ),
    );
  }
}

class _AllCaughtUpCard extends StatelessWidget {
  const _AllCaughtUpCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(CareSpacing.lg + 4),
      decoration: BoxDecoration(color: CareColors.successSoft, borderRadius: BorderRadius.circular(CareRadius.card)),
      child: Row(
        children: [
          const CareIconTile(icon: Icons.check_circle, color: CareColors.success, background: Colors.white, circle: true),
          const SizedBox(width: CareSpacing.lg),
          Expanded(child: Text(AppStrings.of(context).allCaughtUp, style: Theme.of(context).textTheme.titleMedium)),
        ],
      ),
    );
  }
}

class _NextMedicineCard extends ConsumerStatefulWidget {
  const _NextMedicineCard({required this.view, super.key});
  final DoseView view;

  @override
  ConsumerState<_NextMedicineCard> createState() => _NextMedicineCardState();
}

class _NextMedicineCardState extends ConsumerState<_NextMedicineCard> {
  bool _isSubmitting = false;

  Future<void> _markTaken() async {
    setState(() => _isSubmitting = true);
    try {
      await ref.read(medicinesRepositoryProvider).markTaken(widget.view.dose.id);
      ref.invalidate(nextDosesProvider);
      ref.invalidate(todayDosesProvider);
      ref.invalidate(todayScheduleProvider);
      ref.invalidate(adherenceSummaryProvider);
      refreshMedicationSafety(ref);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppFailure.fromError(e).message)));
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  /// "9:15 PM", or "Tomorrow, 9:00 AM" for a dose that isn't today.
  static String _when(DateTime t, DateTime now, AppStrings s) {
    final time = DateFormat.jm().format(t);
    final isToday = t.year == now.year && t.month == now.month && t.day == now.day;
    return isToday ? time : s.tomorrowAt(time);
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(clockProvider).value ?? DateTime.now();
    final dose = widget.view.dose;
    final window = doseWindowAt(dose.scheduledFor, now);
    final canTake = dose.canRespond(now);
    final s = AppStrings.of(context);
    final time = _when(dose.scheduledFor, now, s);
    final text = Theme.of(context).textTheme;

    // The button only works inside the take window (15 min before .. 60 min after); outside it,
    // the label says when it will open instead of letting the elder record a dose too early.
    final (buttonLabel, hint) = switch (window) {
      DoseWindow.upcoming => (s.availableAt(_when(doseOpensAt(dose.scheduledFor), now, s)), null),
      DoseWindow.open => (s.takeMedicine, null),
      DoseWindow.late => (s.takeMedicineLate, s.lateDoseHint),
      DoseWindow.missed => (s.statusMissed, null),
    };
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(CareSpacing.lg + 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const CareIconTile(icon: Icons.medication, color: CareColors.accentWarm, background: CareColors.accentWarmSoft),
                const SizedBox(width: CareSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(canTake ? s.takeNow : s.nextMedicine, style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                      Text(widget.view.medicineName, style: text.headlineSmall),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: CareSpacing.md),
            CareStatusPill(label: '${widget.view.dosage} • $time', icon: Icons.schedule),
            const SizedBox(height: CareSpacing.lg),
            BigButton(
              label: buttonLabel,
              icon: canTake ? Icons.check : Icons.lock_clock,
              isLoading: _isSubmitting,
              color: window == DoseWindow.late ? CareColors.warning : null,
              onPressed: canTake ? _markTaken : null,
            ),
            if (hint != null) ...[
              const SizedBox(height: CareSpacing.sm),
              Text(hint, style: text.bodyMedium?.copyWith(color: CareColors.warning, fontWeight: FontWeight.w600)),
            ],
          ],
        ),
      ),
    );
  }
}
