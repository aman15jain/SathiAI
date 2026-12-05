import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../../dashboard/application/dashboard_providers.dart';
import '../application/wearables_providers.dart';
import '../data/health_platform_service.dart';
import '../data/wearables_repository.dart';
import '../domain/wearable_models.dart';
import 'connect_wearable_sheet.dart';
import 'wearable_widgets.dart';

/// Wearable errors: offline is said plainly; older data is never shown as if it were current.
String wearableErrorMessage(Object e) => AppFailure.isNetworkError(e)
    ? "You're offline, so health data can't be loaded right now. Nothing older is shown, to avoid out-of-date readings."
    : AppFailure.fromError(e).message;

/// "My Health & Wearables" for the elder ([elderId] null), or the read-only "Wearable Health
/// Monitoring" view of a linked elder for a caregiver.
class WearablesScreen extends ConsumerStatefulWidget {
  const WearablesScreen({super.key, this.elderId, this.elderName});
  final String? elderId;
  final String? elderName;

  @override
  ConsumerState<WearablesScreen> createState() => _WearablesScreenState();
}

class _WearablesScreenState extends ConsumerState<WearablesScreen> {
  int _days = 7;
  bool _syncing = false;

  bool get _isElder => widget.elderId == null;

  Future<void> _sync(WearableStatus status) async {
    setState(() => _syncing = true);
    final outcome = await ref.read(wearableSyncServiceProvider).syncNow(status);
    refreshWearables(ref);
    if (mounted) {
      setState(() => _syncing = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(outcome.message)));
    }
  }

  Future<void> _disconnect(WearableConnection c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Disconnect wearable?'),
        content: Text("Sathi will stop reading from ${c.platformLabel}. Health data already saved stays in your history."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Disconnect')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      if (c.platform != 'DEMO') await ref.read(healthPlatformServiceProvider).revokePermissions();
      await ref.read(wearablesRepositoryProvider).disconnect(c.platform);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(wearableErrorMessage(e))));
    }
    refreshWearables(ref);
  }

  Future<void> _resetDemo() async {
    try {
      await ref.read(wearablesRepositoryProvider).demoReload(reset: true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(wearableErrorMessage(e))));
    }
    refreshWearables(ref);
  }

  void _openMetric(String metric) {
    final base = _isElder ? '/wearables' : '/wearables/elder/${widget.elderId}';
    context.push('$base/metric/$metric');
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(wearableStatusProvider(widget.elderId));
    final summary = ref.watch(healthSummaryProvider((elderId: widget.elderId, days: _days)));
    final title = _isElder ? 'My Health & Wearables' : 'Wearable Health · ${widget.elderName ?? 'Elder'}';

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async => refreshWearables(ref),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, CareSpacing.sm, CareSpacing.screenH - 4, CareSpacing.xl),
            children: [
              if (!_isElder) _ElderSwitcher(currentElderId: widget.elderId!),
              ...status.when(
                loading: () => [const SizedBox(height: 120, child: Center(child: CareInlineLoading()))],
                error: (e, _) => [CareErrorState(message: wearableErrorMessage(e), onRetry: () => refreshWearables(ref))],
                data: (s) => [
                  if (s.demoMode) ...[DemoDataBanner(label: s.demoLabel ?? 'DEMO DATA – NOT REAL HEALTH READINGS'), const SizedBox(height: CareSpacing.md)],
                  _ConnectionCard(
                    status: s,
                    isElder: _isElder,
                    syncing: _syncing,
                    onConnect: () => showConnectWearableSheet(context, s),
                    onSync: () => _sync(s),
                    onRefresh: () => refreshWearables(ref),
                    onDisconnect: _disconnect,
                    onResetDemo: _resetDemo,
                    onShareChanged: (v) async {
                      await ref.read(wearablesRepositoryProvider).setSharing(v);
                      refreshWearables(ref);
                    },
                  ),
                  const SizedBox(height: CareSpacing.lg),
                  SegmentedButton<int>(
                    segments: const [ButtonSegment(value: 7, label: Text('Week')), ButtonSegment(value: 30, label: Text('Month')), ButtonSegment(value: 90, label: Text('3 months'))],
                    selected: {_days},
                    onSelectionChanged: (v) => setState(() => _days = v.first),
                  ),
                  const SizedBox(height: CareSpacing.lg),
                  ...summary.when(
                    skipLoadingOnReload: true,
                    loading: () => [const CareInlineLoading()],
                    error: (e, _) => [CareInlineError(message: wearableErrorMessage(e))],
                    data: (h) => _sections(context, h),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _sections(BuildContext context, HealthSummary h) {
    final text = Theme.of(context).textTheme;
    final labels = h.daily.isEmpty ? <String>[] : [_short(h.daily.first.date), _short(h.daily.last.date)];
    LatestReading? l(String m) => h.latest[m];
    String? v(String m, {int d = 0}) => l(m) == null ? null : fmtNumber(l(m)!.value, decimals: d);
    MetricTile tile(String metric, String label, IconData icon, {int d = 0}) => MetricTile(
      label: label,
      value: v(metric, d: d),
      unit: l(metric)?.unit,
      measuredAt: l(metric)?.measuredAt,
      source: l(metric)?.source,
      icon: icon,
      onTap: () => _openMetric(metric),
    );
    final today = h.today;
    String? todayValue(String key, {String Function(double)? fmt}) => today[key] == null ? null : (fmt ?? (x) => fmtNumber(x))(today[key]!);

    return [
      Text('Heart', style: text.titleLarge),
      const SizedBox(height: CareSpacing.sm),
      tile('HEART_RATE', 'Heart rate (latest)', Icons.favorite),
      if (h.heartRateToday != null)
        Card(
          margin: const EdgeInsets.only(bottom: CareSpacing.sm),
          child: Padding(
            padding: const EdgeInsets.all(CareSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("Today's heart rate: ${fmtNumber(h.heartRateToday!.min)}–${fmtNumber(h.heartRateToday!.max)} bpm (average ${fmtNumber(h.heartRateToday!.avg)}, ${h.heartRateToday!.readings} readings)", style: text.bodyLarge),
                const SizedBox(height: CareSpacing.sm),
                SampleLineChart(points: h.heartRateToday!.series),
              ],
            ),
          ),
        ),
      tile('RESTING_HEART_RATE', 'Resting heart rate', Icons.bedtime_outlined),
      tile('HEART_RATE_VARIABILITY', 'Heart rate variability', Icons.show_chart),
      _TrendCard(title: 'Average heart rate per day', values: h.daily.map((d) => d.avgHeartRate).toList(), labels: labels, color: CareColors.danger),
      const SizedBox(height: CareSpacing.lg),
      Text('Activity today', style: text.titleLarge),
      const SizedBox(height: CareSpacing.sm),
      MetricTile(label: 'Steps', value: todayValue('steps'), measuredAt: l('STEPS')?.measuredAt, source: l('STEPS')?.source, icon: Icons.directions_walk, onTap: () => _openMetric('STEPS')),
      MetricTile(label: 'Walking time', value: todayValue('walkingMinutes', fmt: fmtMinutes), measuredAt: l('WALKING_DURATION')?.measuredAt, icon: Icons.timer_outlined, onTap: () => _openMetric('WALKING_DURATION')),
      MetricTile(label: 'Distance', value: todayValue('distanceMeters', fmt: (x) => fmtNumber(x / 1000, decimals: 2)), unit: today['distanceMeters'] == null ? null : 'km', measuredAt: l('DISTANCE')?.measuredAt, icon: Icons.route, onTap: () => _openMetric('DISTANCE')),
      MetricTile(label: 'Exercise time', value: todayValue('exerciseMinutes', fmt: fmtMinutes), measuredAt: l('EXERCISE_DURATION')?.measuredAt, icon: Icons.fitness_center, onTap: () => _openMetric('EXERCISE_DURATION')),
      MetricTile(label: 'Active calories', value: todayValue('activeCalories'), unit: today['activeCalories'] == null ? null : 'kcal', measuredAt: l('ACTIVE_CALORIES')?.measuredAt, icon: Icons.local_fire_department_outlined, onTap: () => _openMetric('ACTIVE_CALORIES')),
      MetricTile(label: 'Total calories', value: todayValue('totalCalories'), unit: today['totalCalories'] == null ? null : 'kcal', measuredAt: l('TOTAL_CALORIES')?.measuredAt, icon: Icons.whatshot_outlined, onTap: () => _openMetric('TOTAL_CALORIES')),
      MetricTile(label: 'Floors climbed', value: todayValue('floorsClimbed'), measuredAt: l('FLOORS_CLIMBED')?.measuredAt, icon: Icons.stairs_outlined, onTap: () => _openMetric('FLOORS_CLIMBED')),
      _TrendCard(title: 'Steps per day', values: h.daily.map((d) => d.steps).toList(), labels: labels),
      if (h.workouts.isNotEmpty) ...[
        const SizedBox(height: CareSpacing.sm),
        Text('Recent workouts', style: text.titleMedium),
        for (final w in h.workouts.take(5))
          ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.directions_run), title: Text('${_titleCase(w.type)} · ${w.minutes} min'), subtitle: Text(fmtWhen(w.start))),
      ],
      const SizedBox(height: CareSpacing.lg),
      Text('Sleep', style: text.titleLarge),
      const SizedBox(height: CareSpacing.sm),
      Card(
        margin: const EdgeInsets.only(bottom: CareSpacing.sm),
        child: InkWell(
          onTap: () => _openMetric('SLEEP_SESSION'),
          child: Padding(
            padding: const EdgeInsets.all(CareSpacing.lg),
            child: h.lastSleep == null
                ? Text('Last night: $notAvailableText', style: text.bodyLarge)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Last night: ${fmtMinutes(h.lastSleep!.totalMinutes.toDouble())}', style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                      Text('${DateFormat.jm().format(h.lastSleep!.start)} – ${DateFormat.jm().format(h.lastSleep!.end)}${h.lastSleep!.source == null ? '' : ' · ${h.lastSleep!.source}'}', style: text.bodyMedium),
                      const SizedBox(height: CareSpacing.md),
                      SleepStagesBar(night: h.lastSleep!),
                    ],
                  ),
          ),
        ),
      ),
      _TrendCard(title: 'Sleep per night', values: h.daily.map((d) => d.sleepMinutes == null ? null : d.sleepMinutes! / 60).toList(), labels: labels, color: const Color(0xFF5C8DEB), unit: 'hours'),
      const SizedBox(height: CareSpacing.lg),
      Text('Vitals', style: text.titleLarge),
      const SizedBox(height: CareSpacing.sm),
      tile('BLOOD_OXYGEN', 'Blood oxygen (SpO2)', Icons.water_drop_outlined),
      MetricTile(
        label: 'Blood pressure',
        value: l('BLOOD_PRESSURE_SYSTOLIC') == null || l('BLOOD_PRESSURE_DIASTOLIC') == null ? null : '${v('BLOOD_PRESSURE_SYSTOLIC')}/${v('BLOOD_PRESSURE_DIASTOLIC')}',
        unit: 'mmHg',
        measuredAt: l('BLOOD_PRESSURE_SYSTOLIC')?.measuredAt,
        source: l('BLOOD_PRESSURE_SYSTOLIC')?.source,
        icon: Icons.speed,
        onTap: () => _openMetric('BLOOD_PRESSURE_SYSTOLIC'),
      ),
      tile('RESPIRATORY_RATE', 'Respiratory rate', Icons.air, d: 1),
      tile('BODY_TEMPERATURE', 'Body temperature', Icons.thermostat, d: 1),
      tile('BLOOD_GLUCOSE', 'Blood glucose', Icons.bloodtype_outlined),
      const SizedBox(height: CareSpacing.lg),
      Text('Body & fitness', style: text.titleLarge),
      const SizedBox(height: CareSpacing.sm),
      tile('WEIGHT', 'Weight', Icons.monitor_weight_outlined, d: 1),
      tile('BMI', 'BMI', Icons.accessibility_new, d: 1),
      tile('VO2_MAX', 'VO2 max', Icons.directions_bike, d: 1),
      tile('HYDRATION', 'Water intake', Icons.local_drink_outlined, d: 1),
      if (h.missingMetrics.isNotEmpty) ...[
        const SizedBox(height: CareSpacing.lg),
        Card(
          margin: EdgeInsets.zero,
          child: ExpansionTile(
            title: Text('Not available from connected device (${h.missingMetrics.length})'),
            subtitle: const Text('Not every watch measures or shares every metric. These show no value, not zero.'),
            childrenPadding: const EdgeInsets.fromLTRB(CareSpacing.lg, 0, CareSpacing.lg, CareSpacing.md),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [Text(h.missingMetrics.map(_metricName).join(', '), style: text.bodyMedium)],
          ),
        ),
      ],
      const SizedBox(height: CareSpacing.lg),
      Text(
        'These readings come from your devices as recorded. Sathi does not interpret them or make a diagnosis. '
        'If you feel unwell or a reading worries you, please contact your doctor.',
        style: text.bodySmall,
      ),
    ];
  }
}

String _short(String date) => DateFormat('d MMM').format(DateTime.parse(date));
String _titleCase(String s) => s.isEmpty ? s : s[0] + s.substring(1).toLowerCase().replaceAll('_', ' ');
String _metricName(String m) => _titleCase(m);

class _TrendCard extends StatelessWidget {
  const _TrendCard({required this.title, required this.values, required this.labels, this.color = CareColors.primary, this.unit});
  final String title;
  final List<double?> values;
  final List<String> labels;
  final Color color;
  final String? unit;

  @override
  Widget build(BuildContext context) {
    if (values.every((v) => v == null)) return const SizedBox.shrink();
    return Card(
      margin: const EdgeInsets.only(bottom: CareSpacing.sm),
      child: Padding(
        padding: const EdgeInsets.all(CareSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(unit == null ? title : '$title ($unit)', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: CareSpacing.sm),
            DailyBarChart(values: values, labels: labels, color: color),
          ],
        ),
      ),
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard({
    required this.status,
    required this.isElder,
    required this.syncing,
    required this.onConnect,
    required this.onSync,
    required this.onRefresh,
    required this.onDisconnect,
    required this.onResetDemo,
    required this.onShareChanged,
  });

  final WearableStatus status;
  final bool isElder;
  final bool syncing;
  final VoidCallback onConnect;
  final VoidCallback onSync;
  final VoidCallback onRefresh;
  final ValueChanged<WearableConnection> onDisconnect;
  final VoidCallback onResetDemo;
  final ValueChanged<bool> onShareChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = status.activeConnection;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(CareSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(c == null ? Icons.watch_off_outlined : Icons.watch, size: 32, color: c == null ? CareColors.textMuted : CareColors.primary),
                const SizedBox(width: CareSpacing.md),
                Expanded(
                  child: Text(c == null ? 'No wearable connected' : 'Connected: ${c.platformLabel}', style: text.titleMedium),
                ),
              ],
            ),
            if (c != null) ...[
              const SizedBox(height: CareSpacing.sm),
              Text('Last successful sync: ${c.lastSyncAt == null ? 'not yet' : fmtWhen(c.lastSyncAt!)}', style: text.bodyLarge),
              if (c.lastSyncStatus == 'FAILED') Text('The last sync attempt failed${c.lastSyncError == null ? '' : ': ${c.lastSyncError}'}. It will be retried.', style: text.bodyMedium?.copyWith(color: CareColors.warning)),
              if (c.sourceNames.isNotEmpty) Text('Data sources: ${c.sourceNames.join(', ')}', style: text.bodyMedium),
              Text('${c.grantedMetrics.length} metric${c.grantedMetrics.length == 1 ? '' : 's'} allowed', style: text.bodySmall),
            ],
            if (isElder) ...[
              const SizedBox(height: CareSpacing.md),
              if (c == null)
                FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(CareSizes.buttonHeight)),
                  onPressed: onConnect,
                  icon: const Icon(Icons.add_link),
                  label: const Text('Connect Wearable'),
                )
              else ...[
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(CareSizes.buttonHeight)),
                        onPressed: syncing ? null : onSync,
                        icon: syncing ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.sync),
                        label: const Text('Sync Now'),
                      ),
                    ),
                    const SizedBox(width: CareSpacing.sm),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(CareSizes.buttonHeight)),
                        onPressed: onRefresh,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Refresh'),
                      ),
                    ),
                  ],
                ),
                if (status.demoMode) TextButton.icon(onPressed: onResetDemo, icon: const Icon(Icons.restart_alt), label: const Text('Reset demo data')),
                TextButton.icon(onPressed: () => onDisconnect(c), icon: const Icon(Icons.link_off), label: const Text('Disconnect')),
              ],
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Share with my family caregivers'),
                value: status.shareWithCaregivers,
                onChanged: onShareChanged,
              ),
            ] else
              Padding(
                padding: const EdgeInsets.only(top: CareSpacing.sm),
                child: Text('Read-only: shared by the elder. Only they can connect, sync or stop sharing.', style: text.bodySmall),
              ),
          ],
        ),
      ),
    );
  }
}

class _ElderSwitcher extends ConsumerWidget {
  const _ElderSwitcher({required this.currentElderId});
  final String currentElderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(caregiverDashboardProvider).value ?? const [];
    if (rows.length < 2) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: CareSpacing.md),
      child: Wrap(
        spacing: CareSpacing.sm,
        runSpacing: CareSpacing.sm,
        children: [
          for (final r in rows)
            ChoiceChip(
              label: Text(r.displayName),
              selected: r.elderId == currentElderId,
              onSelected: (_) {
                if (r.elderId != currentElderId) context.replace('/wearables/elder/${r.elderId}', extra: r.displayName);
              },
            ),
        ],
      ),
    );
  }
}
