import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_card.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/domain/app_user.dart';
import '../../communication/presentation/chat_widgets.dart';
import '../../dashboard/application/dashboard_providers.dart';
import '../../dashboard/domain/elder_dashboard_row.dart';
import '../../home/application/caregiver_home_providers.dart';
import '../../medicines/data/medicines_repository.dart';
import '../../medicines/domain/medicine_models.dart';
import '../../profile/application/profile_providers.dart';
import '../../profile/presentation/profile_widgets.dart';
import '../../wearables/data/wearables_repository.dart';
import '../../wearables/presentation/wearable_widgets.dart';
import '../application/health_tracker_providers.dart';
import '../data/health_tracker_repository.dart';
import '../domain/health_tracker_demo.dart';
import '../domain/health_tracker_models.dart';
import 'health_record_sheet.dart';
import 'health_tracker_widgets.dart';

/// Health Tracker (elder and caregiver).
///
/// - Readings, trends and logs come from `/api/health-tracker` (PostgreSQL), combining what was
///   typed in by hand with what a connected watch synced. Medication reminders are today's doses
///   from the medicines module; the smartwatch panel is the wearables module's data.
/// - An elder sees their own record. A caregiver sees a linked elder's (route `elderId`, else the
///   loved one selected on Home, else the first linked elder) and only once that elder has chosen
///   to share health readings; medicines follow the medicines module's own rules.
/// - Values are shown as recorded with where they came from, never judged normal or abnormal.
/// - Without a watch, readings can be added by hand, and "See an example" shows a local,
///   clearly labelled demo that is never saved or mixed with real readings.
class HealthTrackerScreen extends ConsumerStatefulWidget {
  const HealthTrackerScreen({super.key, this.elderId});

  /// The linked elder a caregiver is looking at (from the route); null otherwise.
  final String? elderId;

  @override
  ConsumerState<HealthTrackerScreen> createState() => _HealthTrackerScreenState();
}

class _HealthTrackerScreenState extends ConsumerState<HealthTrackerScreen> {
  int _days = 7;
  TrackerKind _metric = TrackerKind.bloodPressure;
  bool _example = false;
  bool _demoBusy = false;
  String? _pickedElderId;

  /// The last overview shown, kept while another period loads so the page does not blank out.
  TrackerOverview? _last;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _refresh(String? elderId, String doseElderId) async {
    refreshHealthTracker(ref);
    ref.invalidate(elderTodayCareProvider(doseElderId));
    try {
      await ref.read(healthOverviewProvider((elderId: elderId, days: _days)).future);
    } catch (_) {
      // The page shows the error state.
    }
  }

  Future<void> _addRecord(String? elderId) async {
    final s = AppStrings.of(context);
    final initial = _metric == TrackerKind.bloodOxygen ? null : _metric;
    final saved = await showHealthRecordSheet(context, elderId: elderId, initialKind: initial);
    if (saved == true) _snack(s.readingSaved);
  }

  Future<void> _edit(String? elderId, HealthLog log) async {
    final s = AppStrings.of(context);
    final saved = await showHealthRecordSheet(context, elderId: elderId, existing: log);
    if (saved == true) _snack(s.readingUpdated);
  }

  Future<void> _delete(String? elderId, HealthLog log) async {
    await confirmDeleteReading(context, ref, elderId: elderId, log: log, onDone: _snack);
  }

  Future<void> _markDose(MedicineDose dose, bool taken) async {
    final s = AppStrings.of(context);
    final repo = ref.read(medicinesRepositoryProvider);
    try {
      await (taken ? repo.markTaken(dose.id) : repo.markSkipped(dose.id));
      refreshDoses(ref);
      _snack(s.doseUpdated);
    } catch (e) {
      _snack(AppFailure.fromError(e).message);
    }
  }

  Future<void> _loadDemoWatch() async {
    setState(() => _demoBusy = true);
    try {
      await ref.read(wearablesRepositoryProvider).demoConnect();
      refreshHealthTracker(ref);
    } catch (e) {
      _snack(AppFailure.fromError(e).message);
    } finally {
      if (mounted) setState(() => _demoBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    final user = auth is AuthAuthenticated ? auth.user : null;
    if (user == null) return const Scaffold(body: SizedBox.shrink());
    final s = AppStrings.of(context);

    if (user.role != AppRole.caregiver) return _page(s, user, elderId: null, doseElderId: user.id, elders: const []);

    // Caregiver: which loved one?
    final dashboard = ref.watch(caregiverDashboardProvider);
    final rows = dashboard.value ?? const <ElderDashboardRow>[];
    final chosen = _pickedElderId ?? widget.elderId ?? ref.watch(selectedElderIdProvider);
    final elderId = chosen ?? (rows.isEmpty ? null : rows.first.elderId);
    if (elderId == null) {
      return _shell(
        s,
        canAdd: false,
        onAdd: null,
        children: [
          if (dashboard.isLoading)
            const ProfileCardSkeleton()
          else if (dashboard.hasError)
            ProfileMessageCard(
              icon: Icons.cloud_off_outlined,
              message: AppFailure.fromError(dashboard.error!).message,
              actionLabel: s.tryAgain,
              onAction: () => ref.invalidate(caregiverDashboardProvider),
            )
          else
            ProfileMessageCard(
              icon: Icons.diversity_3,
              message: s.noLovedOneLinked,
              actionLabel: s.eldersAndInvites,
              onAction: () => context.go('/caregiver/family'),
            ),
        ],
      );
    }
    return _page(s, user, elderId: elderId, doseElderId: elderId, elders: rows);
  }

  /// Page frame: header with Add Record, then the sections.
  Widget _shell(AppStrings s, {required bool canAdd, required VoidCallback? onAdd, required List<Widget> children, Future<void> Function()? onRefresh}) {
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: onRefresh ?? () async {},
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = math.min(constraints.maxWidth, 760.0);
              final gutter = width >= 600 ? CareSpacing.xl : CareSpacing.lg;
              return Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: width,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(gutter, CareSpacing.md, gutter, CareSpacing.xl),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _Header(canAdd: canAdd, onAdd: onAdd),
                        const SizedBox(height: CareSpacing.lg),
                        ...children,
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _page(AppStrings s, AppUser user, {required String? elderId, required String doseElderId, required List<ElderDashboardRow> elders}) {
    final isCaregiver = user.role == AppRole.caregiver;
    final async = ref.watch(healthOverviewProvider((elderId: elderId, days: _days)));
    final expectedId = elderId ?? user.id;
    if (async.hasValue) _last = async.value;
    final real = async.value ?? (_last?.elder.id == expectedId ? _last : null);

    final example = _example && real != null ? HealthTrackerDemo(DateTime.now(), elder: real.elder) : null;
    final o = example?.overview(_days) ?? real;
    final canAdd = example == null && (o?.canAdd ?? false);

    final children = <Widget>[];
    if (isCaregiver && elders.length > 1) {
      children
        ..add(
          _ElderPicker(
            elders: elders,
            selected: expectedId,
            onSelected: (id) => setState(() {
              _pickedElderId = id;
              _example = false;
              _last = null;
            }),
          ),
        )
        ..add(const SizedBox(height: CareSpacing.lg));
    }

    if (o == null) {
      if (async.hasError) {
        children.add(
          ProfileMessageCard(
            icon: Icons.cloud_off_outlined,
            message: '${s.couldNotLoadHealth} ${AppFailure.fromError(async.error!).message}',
            actionLabel: s.tryAgain,
            onAction: () => ref.invalidate(healthOverviewProvider((elderId: elderId, days: _days))),
          ),
        );
      } else {
        children.addAll([
          const ProfileCardSkeleton(key: Key('health-loading')),
          const SizedBox(height: CareSpacing.lg),
          const ProfileCardSkeleton(),
          const SizedBox(height: CareSpacing.lg),
          const ProfileCardSkeleton(),
        ]);
      }
    } else {
      final name = o.elder.name?.trim().isNotEmpty == true ? o.elder.name! : (isCaregiver ? s.yourLovedOne : user.displayName);
      if (o.demoLabel != null) {
        children
          ..add(DemoDataBanner(label: o.demoLabel!))
          ..add(const SizedBox(height: CareSpacing.sm));
      }
      if (example != null) {
        children
          ..add(_ExampleNotice(onExit: () => setState(() => _example = false)))
          ..add(const SizedBox(height: CareSpacing.sm));
      }
      children.addAll([
        _ElderCard(
          elder: o.elder,
          name: name,
          isSelf: !isCaregiver,
          onViewProfile: () {
            if (isCaregiver) {
              ref.read(selectedElderIdProvider.notifier).select(o.elder.id);
              context.go('/caregiver');
            } else {
              context.go('/profile');
            }
          },
        ),
        const SizedBox(height: CareSpacing.lg),
      ]);

      if (!o.canView) {
        children.addAll([_NotShared(name: name), const SizedBox(height: CareSpacing.xl)]);
      } else {
        children.addAll([
          _VitalsGrid(vitals: o.vitals, selected: _metric, onSelect: (k) => setState(() => _metric = k)),
          const SizedBox(height: CareSpacing.lg),
          _TrendsCard(
            trends: o.trends,
            metric: _metric,
            days: _days,
            loading: async.isLoading && example == null,
            onMetric: (k) => setState(() => _metric = k),
            onDays: (d) => setState(() => _days = d),
          ),
          const SizedBox(height: CareSpacing.lg),
        ]);
      }

      children.addAll([
        _MedicationReminders(
          elderId: doseElderId,
          canMark: !isCaregiver,
          onViewAll: isCaregiver ? null : () => context.push('/medicines/today'),
          onMark: _markDose,
        ),
        const SizedBox(height: CareSpacing.lg),
      ]);

      if (o.canView) {
        children.addAll([
          _RecentLogs(
            elderId: elderId,
            example: example?.logs(),
            onViewAll: example != null ? null : () => context.push(isCaregiver ? '/health/elder/${o.elder.id}/logs' : '/health/logs'),
            onEdit: (log) => _edit(elderId, log),
            onDelete: (log) => _delete(elderId, log),
          ),
          const SizedBox(height: CareSpacing.lg),
          _SmartwatchCard(
            overview: o,
            isCaregiver: isCaregiver,
            isExample: example != null,
            demoBusy: _demoBusy,
            onConnect: () => context.push(isCaregiver ? '/wearables/elder/${o.elder.id}' : '/wearables'),
            onLoadDemo: _loadDemoWatch,
            onExample: () => setState(() => _example = true),
          ),
          const SizedBox(height: CareSpacing.lg),
          Text(
            s.valuesAsRecorded,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: CareColors.textMuted),
          ),
        ]);
      }
    }

    return _shell(s, canAdd: canAdd, onAdd: canAdd ? () => _addRecord(elderId) : null, onRefresh: () => _refresh(elderId, doseElderId), children: children);
  }
}

/// Asks, deletes the reading on the server and refreshes. Shared with the All Health Logs list.
Future<void> confirmDeleteReading(
  BuildContext context,
  WidgetRef ref, {
  required String? elderId,
  required HealthLog log,
  required void Function(String message) onDone,
}) async {
  final s = AppStrings.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(s.deleteReadingTitle),
      content: Text(s.deleteReadingMessage),
      actions: [
        TextButton(onPressed: () => Navigator.of(dialog).pop(false), child: Text(s.cancel)),
        TextButton(
          key: const Key('confirm-delete-reading'),
          onPressed: () => Navigator.of(dialog).pop(true),
          style: TextButton.styleFrom(foregroundColor: CareColors.danger),
          child: Text(s.deleteReading),
        ),
      ],
    ),
  );
  if (ok != true) return;
  try {
    await ref.read(healthTrackerRepositoryProvider).delete(log.id, elderId: elderId);
    refreshHealthTracker(ref);
    onDone(s.readingDeleted);
  } catch (e) {
    onDone(AppFailure.fromError(e).message);
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.canAdd, required this.onAdd});

  final bool canAdd;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final text = Theme.of(context).textTheme;
    final canPop = Navigator.of(context).canPop();
    return Row(
      children: [
        if (canPop) ...[
          IconButton(
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back),
          ),
          const SizedBox(width: CareSpacing.xs),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  s.healthTrackerTitle,
                  style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: CareColors.textDark),
                ),
              ),
              const SizedBox(height: 2),
              Text(s.healthTrackerSubtitle, style: text.bodyMedium?.copyWith(color: CareColors.textMuted)),
            ],
          ),
        ),
        if (canAdd) ...[
          const SizedBox(width: CareSpacing.sm),
          FilledButton.icon(
            key: const Key('add-health-record'),
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: Text(s.addRecord),
            style: FilledButton.styleFrom(minimumSize: const Size(0, CareSizes.minTouch)),
          ),
        ],
      ],
    );
  }
}

/// Shown above the local example: what it is, and the way back to the real readings.
class _ExampleNotice extends StatelessWidget {
  const _ExampleNotice({required this.onExit});
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return CareCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.science_outlined, size: 28, color: CareColors.primary),
              const SizedBox(width: CareSpacing.md),
              Expanded(child: Text(s.exampleNote, style: CareText.cardBody)),
            ],
          ),
          const SizedBox(height: CareSpacing.sm),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(onPressed: onExit, icon: const Icon(Icons.arrow_back), label: Text(s.exitExample)),
          ),
        ],
      ),
    );
  }
}

class _ElderPicker extends StatelessWidget {
  const _ElderPicker({required this.elders, required this.selected, required this.onSelected});

  final List<ElderDashboardRow> elders;
  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(s.chooseLovedOne, style: CareText.tileLabel),
        const SizedBox(height: CareSpacing.sm),
        Wrap(
          spacing: CareSpacing.sm,
          runSpacing: CareSpacing.sm,
          children: [
            for (final e in elders)
              ChoiceChip(
                label: Text(e.elderName?.trim().isNotEmpty == true ? e.elderName! : e.elderEmail),
                selected: e.elderId == selected,
                onSelected: (_) => onSelected(e.elderId),
              ),
          ],
        ),
      ],
    );
  }
}

class _ElderCard extends ConsumerWidget {
  const _ElderCard({required this.elder, required this.name, required this.isSelf, required this.onViewProfile});

  final TrackerElder elder;
  final String name;
  final bool isSelf;
  final VoidCallback onViewProfile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final text = Theme.of(context).textTheme;
    const size = 64.0;
    final Widget avatar;
    if (isSelf) {
      final bytes = ref.watch(profilePhotoProvider).value;
      final initial = name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();
      avatar = ClipOval(
        child: SizedBox(
          width: size,
          height: size,
          child: bytes == null
              ? ColoredBox(
                  color: CareColors.primaryDark,
                  child: Center(
                    child: Text(
                      initial,
                      style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                )
              : Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true),
        ),
      );
    } else {
      avatar = ContactAvatar(userId: elder.id, name: name, photoUpdatedAt: elder.photoUpdatedAt, radius: size / 2);
    }

    return CareCard(
      child: Row(
        children: [
          ExcludeSemantics(child: avatar),
          const SizedBox(width: CareSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                ),
                if (elder.age != null) ...[
                  const SizedBox(height: 2),
                  Text(s.ageYears(elder.age!), style: text.bodyMedium?.copyWith(color: CareColors.textMuted)),
                ],
              ],
            ),
          ),
          const SizedBox(width: CareSpacing.sm),
          OutlinedButton(
            key: const Key('view-elder-profile'),
            onPressed: onViewProfile,
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, CareSizes.minTouch)),
            child: Text(s.viewProfile),
          ),
        ],
      ),
    );
  }
}

class _NotShared extends StatelessWidget {
  const _NotShared({required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final text = Theme.of(context).textTheme;
    return CareCard(
      key: const Key('health-not-shared'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.lock_outline, size: 32, color: CareColors.primary),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.notSharedTitle, style: CareText.cardTitle),
                const SizedBox(height: CareSpacing.xs),
                Text(s.notSharedMessage(name), style: text.bodyMedium?.copyWith(color: CareColors.textMuted, height: 1.4)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Rows of equal-height cells.
class _Grid extends StatelessWidget {
  const _Grid({required this.columns, required this.children});
  final int columns;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += columns) {
      if (rows.isNotEmpty) rows.add(const SizedBox(height: CareSpacing.md));
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var j = 0; j < columns; j++) ...[
                if (j > 0) const SizedBox(width: CareSpacing.md),
                Expanded(child: i + j < children.length ? children[i + j] : const SizedBox.shrink()),
              ],
            ],
          ),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
  }
}

class _VitalsGrid extends StatelessWidget {
  const _VitalsGrid({required this.vitals, required this.selected, required this.onSelect});

  final TrackerVitals? vitals;
  final TrackerKind selected;
  final ValueChanged<TrackerKind> onSelect;

  @override
  Widget build(BuildContext context) {
    final v = vitals;
    final bp = v?.bloodPressure;
    Widget card(TrackerKind kind, Reading? r) => VitalCard(
      key: Key('vital-${kind.api}'),
      kind: kind,
      value: r == null ? null : displayValue(kind, r.value),
      measuredAt: r?.measuredAt,
      source: r?.source,
      onTap: () => onSelect(kind),
    );
    final cards = [
      VitalCard(
        key: Key('vital-${TrackerKind.bloodPressure.api}'),
        kind: TrackerKind.bloodPressure,
        value: bp == null ? null : bloodPressureText(bp.systolic, bp.diastolic),
        measuredAt: bp?.measuredAt,
        source: bp?.source,
        onTap: () => onSelect(TrackerKind.bloodPressure),
      ),
      card(TrackerKind.bloodGlucose, v?.bloodGlucose),
      card(TrackerKind.heartRate, v?.heartRate),
      card(TrackerKind.bodyTemperature, v?.bodyTemperature),
    ];
    return LayoutBuilder(
      builder: (context, c) => _Grid(columns: c.maxWidth >= 600 ? 4 : 2, children: cards),
    );
  }
}

class _TrendsCard extends StatelessWidget {
  const _TrendsCard({required this.trends, required this.metric, required this.days, required this.loading, required this.onMetric, required this.onDays});

  final TrackerTrends? trends;
  final TrackerKind metric;
  final int days;
  final bool loading;
  final ValueChanged<TrackerKind> onMetric;
  final ValueChanged<int> onDays;

  static const _kinds = [TrackerKind.bloodPressure, TrackerKind.bloodGlucose, TrackerKind.heartRate, TrackerKind.bodyTemperature];

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final shown = _kinds.contains(metric) ? metric : TrackerKind.bloodPressure;
    final points = trends?.of(shown) ?? const <TrendPoint>[];
    final hasData = points.any((p) => p.value != null);

    return CareCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TrackerSectionTitle(
            title: s.healthTrends,
            trailing: Container(
              padding: const EdgeInsets.symmetric(horizontal: CareSpacing.md),
              decoration: BoxDecoration(color: CareColors.primarySoft, borderRadius: BorderRadius.circular(CareRadius.pill)),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<int>(
                  key: const Key('trend-range'),
                  value: days,
                  borderRadius: BorderRadius.circular(16),
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: CareColors.primaryDark),
                  icon: const Icon(Icons.keyboard_arrow_down, color: CareColors.primaryDark),
                  items: [
                    DropdownMenuItem(value: 7, child: Text(s.last7Days)),
                    DropdownMenuItem(value: 30, child: Text(s.last30Days)),
                  ],
                  onChanged: (d) => d == null ? null : onDays(d),
                ),
              ),
            ),
          ),
          const SizedBox(height: CareSpacing.sm),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final k in _kinds) ...[
                  ChoiceChip(key: Key('trend-${k.api}'), label: Text(vitalLabel(s, k)), selected: k == shown, onSelected: (_) => onMetric(k)),
                  const SizedBox(width: CareSpacing.sm),
                ],
              ],
            ),
          ),
          const SizedBox(height: CareSpacing.md),
          SizedBox(height: 3, child: loading ? const LinearProgressIndicator() : null),
          const SizedBox(height: CareSpacing.sm),
          if (!hasData)
            SizedBox(
              height: 120,
              child: Center(
                child: Text(
                  s.noTrendData,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: CareColors.textMuted),
                ),
              ),
            )
          else ...[
            TrendChart(kind: shown, points: points),
            const SizedBox(height: CareSpacing.sm),
            Text('${s.dailyAverage} · ${s.trendTapHint}', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: CareColors.textMuted)),
          ],
        ],
      ),
    );
  }
}

class _MedicationReminders extends ConsumerWidget {
  const _MedicationReminders({required this.elderId, required this.canMark, required this.onViewAll, required this.onMark});

  final String elderId;
  final bool canMark;
  final VoidCallback? onViewAll;
  final void Function(MedicineDose dose, bool taken) onMark;

  static const _shown = 4;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final async = ref.watch(elderTodayCareProvider(elderId));
    final Widget body = async.when(
      skipLoadingOnRefresh: true,
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: CareSpacing.lg),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Row(
        children: [
          const Icon(Icons.cloud_off_outlined, color: CareColors.textMuted),
          const SizedBox(width: CareSpacing.md),
          Expanded(child: Text(AppFailure.fromError(e).message, style: CareText.cardBody)),
          TextButton(onPressed: () => ref.invalidate(elderTodayCareProvider(elderId)), child: Text(s.tryAgain)),
        ],
      ),
      data: (care) {
        if (care.doses.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: CareSpacing.sm),
            child: Text(s.noMedsToday, style: CareText.cardBody),
          );
        }
        final doses = onViewAll == null ? care.doses : care.doses.take(_shown).toList();
        return Column(
          children: [
            for (var i = 0; i < doses.length; i++) ...[
              if (i > 0) const Divider(height: 1, color: CareColors.neutralSoft),
              _DoseRow(view: doses[i], canMark: canMark, onMark: onMark),
            ],
          ],
        );
      },
    );

    return CareCard(
      key: const Key('medication-reminders'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TrackerSectionTitle(
            title: s.medicationReminders,
            trailing: onViewAll == null ? null : TextButton(onPressed: onViewAll, child: Text(s.viewAll)),
          ),
          body,
        ],
      ),
    );
  }
}

class _DoseRow extends StatelessWidget {
  const _DoseRow({required this.view, required this.canMark, required this.onMark});

  final DoseView view;
  final bool canMark;
  final void Function(MedicineDose dose, bool taken) onMark;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final status = view.dose.status;
    final (label, fg, bg) = switch (status) {
      DoseStatus.taken => (s.statusTaken, CareColors.primaryDark, CareColors.primarySoft),
      DoseStatus.missed => (s.statusMissed, CareColors.danger, CareColors.dangerSoft),
      DoseStatus.skipped => (s.statusSkipped, CareColors.textMuted, CareColors.neutralSoft),
      DoseStatus.scheduled || DoseStatus.reminded => (s.statusPending, const Color(0xFFB7791F), const Color(0xFFFDF3E1)),
    };
    final pending = status == DoseStatus.scheduled || status == DoseStatus.reminded;
    final time = DateFormat.jm().format(view.dose.scheduledFor);
    final detail = [if (view.dosage.isNotEmpty) view.dosage, time].join(' · ');

    return Semantics(
      container: true,
      label: '${view.medicineName}, $detail, $label',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: CareSpacing.sm),
        child: Row(
          children: [
            const ExcludeSemantics(child: TrackerIcon(style: VitalStyle(Icons.medication_outlined, CareColors.primary, CareColors.primarySoft), size: 40)),
            const SizedBox(width: CareSpacing.md),
            Expanded(
              child: ExcludeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(view.medicineName, maxLines: 1, overflow: TextOverflow.ellipsis, style: CareText.tileLabel),
                    const SizedBox(height: 2),
                    Text(detail, style: const TextStyle(fontSize: 14, color: CareColors.textMuted)),
                  ],
                ),
              ),
            ),
            ExcludeSemantics(
              child: TrackerChip(label: label, foreground: fg, background: bg),
            ),
            if (canMark && pending)
              PopupMenuButton<bool>(
                key: Key('dose-menu-${view.dose.id}'),
                tooltip: s.moreOptions,
                icon: const Icon(Icons.more_vert, color: CareColors.textMuted),
                onSelected: (taken) => onMark(view.dose, taken),
                itemBuilder: (_) => [PopupMenuItem(value: true, child: Text(s.markAsTaken)), PopupMenuItem(value: false, child: Text(s.skipThisDose))],
              )
            else
              const SizedBox(width: CareSpacing.sm),
          ],
        ),
      ),
    );
  }
}

class _RecentLogs extends ConsumerWidget {
  const _RecentLogs({required this.elderId, required this.example, required this.onViewAll, required this.onEdit, required this.onDelete});

  final String? elderId;

  /// The local example's logs while "See an example" is on; null shows the real logs.
  final List<HealthLog>? example;
  final VoidCallback? onViewAll;
  final ValueChanged<HealthLog> onEdit;
  final ValueChanged<HealthLog> onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    Widget list(List<HealthLog> logs) {
      if (logs.isEmpty) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: CareSpacing.sm),
          child: Text(s.noHealthLogs, style: CareText.cardBody),
        );
      }
      return Column(
        children: [
          for (var i = 0; i < logs.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: CareColors.neutralSoft),
            HealthLogTile(
              log: logs[i],
              showDate: true,
              onEdit: example == null ? () => onEdit(logs[i]) : null,
              onDelete: example == null ? () => onDelete(logs[i]) : null,
            ),
          ],
        ],
      );
    }

    final Widget body;
    if (example != null) {
      body = list(example!);
    } else {
      final async = ref.watch(recentHealthLogsProvider(elderId));
      body = async.when(
        skipLoadingOnRefresh: true,
        loading: () => const Padding(
          padding: EdgeInsets.symmetric(vertical: CareSpacing.lg),
          child: Center(child: CircularProgressIndicator()),
        ),
        error: (e, _) => Row(
          children: [
            const Icon(Icons.cloud_off_outlined, color: CareColors.textMuted),
            const SizedBox(width: CareSpacing.md),
            Expanded(child: Text(AppFailure.fromError(e).message, style: CareText.cardBody)),
            TextButton(onPressed: () => ref.invalidate(recentHealthLogsProvider(elderId)), child: Text(s.tryAgain)),
          ],
        ),
        data: (page) => list(page.logs),
      );
    }

    return CareCard(
      key: const Key('recent-health-logs'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TrackerSectionTitle(
            title: s.recentHealthLogs,
            trailing: onViewAll == null ? null : TextButton(key: const Key('view-all-logs'), onPressed: onViewAll, child: Text(s.viewAll)),
          ),
          body,
        ],
      ),
    );
  }
}

class _SmartwatchCard extends StatelessWidget {
  const _SmartwatchCard({
    required this.overview,
    required this.isCaregiver,
    required this.isExample,
    required this.demoBusy,
    required this.onConnect,
    required this.onLoadDemo,
    required this.onExample,
  });

  final TrackerOverview overview;
  final bool isCaregiver;
  final bool isExample;
  final bool demoBusy;
  final VoidCallback onConnect;
  final VoidCallback onLoadDemo;
  final VoidCallback onExample;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final w = overview.smartwatch;
    final noWatch = !isExample && !overview.wearableConnected && (w == null || w.isEmpty);

    final Widget body;
    if (noWatch) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(isCaregiver ? s.watchNotConnectedCaregiver : s.watchNotConnected, style: CareText.cardBody),
          const SizedBox(height: CareSpacing.md),
          Wrap(
            spacing: CareSpacing.sm,
            runSpacing: CareSpacing.sm,
            children: [
              if (!isCaregiver && !overview.demoMode)
                FilledButton.tonalIcon(onPressed: onConnect, icon: const Icon(Icons.watch_outlined), label: Text(s.connectWatch)),
              if (!isCaregiver && overview.demoMode)
                FilledButton.tonalIcon(
                  key: const Key('load-demo-watch'),
                  onPressed: demoBusy ? null : onLoadDemo,
                  icon: demoBusy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.science_outlined),
                  label: Text(s.loadDemoWatch),
                ),
              if (!overview.demoMode)
                OutlinedButton.icon(
                  key: const Key('see-example'),
                  onPressed: onExample,
                  icon: const Icon(Icons.visibility_outlined),
                  label: Text(s.seeExample),
                ),
            ],
          ),
        ],
      );
    } else {
      String? fmt(Reading? r) => r == null ? null : '${fmtNumber(r.value)} ${r.unit}';
      final tiles = [
        _WatchStat(icon: Icons.monitor_heart_outlined, label: s.vitalHeartRate, value: fmt(w?.heartRate)),
        _WatchStat(icon: Icons.air, label: 'SpO2', value: fmt(w?.bloodOxygen)),
        _WatchStat(icon: Icons.directions_walk, label: s.watchSteps, value: w?.steps == null ? null : fmtNumber(w!.steps!)),
        _WatchStat(icon: Icons.bedtime_outlined, label: s.watchSleep, value: w?.sleepMinutes == null ? null : fmtMinutes(w!.sleepMinutes!)),
        _WatchStat(icon: Icons.timer_outlined, label: s.watchWalking, value: w?.walkingMinutes == null ? null : fmtMinutes(w!.walkingMinutes!)),
      ];
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, c) => _Grid(columns: c.maxWidth >= 520 ? 5 : (c.maxWidth >= 300 ? 3 : 2), children: tiles),
          ),
          if (overview.lastSyncAt != null) ...[
            const SizedBox(height: CareSpacing.md),
            Text(s.lastSyncedAt(readingTime(s, overview.lastSyncAt!)), style: const TextStyle(fontSize: 13.5, color: CareColors.textMuted)),
          ],
          if (!isExample) ...[
            const SizedBox(height: CareSpacing.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(onPressed: onConnect, icon: const Icon(Icons.chevron_right), label: Text(s.manageWatch)),
            ),
          ],
        ],
      );
    }

    return CareCard(
      key: const Key('smartwatch-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TrackerSectionTitle(
            title: s.smartwatch,
            trailing: const TrackerIcon(style: VitalStyle(Icons.watch_outlined, CareColors.accentBlue, CareColors.accentBlueSoft), size: 36),
          ),
          const SizedBox(height: CareSpacing.xs),
          body,
        ],
      ),
    );
  }
}

class _WatchStat extends StatelessWidget {
  const _WatchStat({required this.icon, required this.label, this.value});

  final IconData icon;
  final String label;

  /// Null when the watch has not reported it (shown as a dash, never 0).
  final String? value;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return Semantics(
      container: true,
      label: '$label: ${value ?? s.watchNoData}',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.all(CareSpacing.md),
          decoration: BoxDecoration(color: CareColors.background, borderRadius: BorderRadius.circular(CareRadius.tile)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 22, color: CareColors.accentBlue),
              const SizedBox(height: CareSpacing.sm),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value ?? '—',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: CareColors.textDark),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, color: CareColors.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
