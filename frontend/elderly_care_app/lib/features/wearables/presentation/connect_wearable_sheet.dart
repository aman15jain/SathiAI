import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/big_button.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../application/wearables_providers.dart';
import '../data/health_platform_service.dart';
import '../data/wearables_repository.dart';
import '../domain/wearable_models.dart';

/// Consent first: explains what is read and why, lets the elder choose metrics and whether to
/// share with family caregivers, then asks the platform (Health Connect / Apple Health) for READ
/// permission for exactly those metrics. In demo mode no platform permission is involved.
Future<void> showConnectWearableSheet(BuildContext context, WearableStatus status) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ConnectSheet(status: status),
  );
}

class _ConnectSheet extends ConsumerStatefulWidget {
  const _ConnectSheet({required this.status});
  final WearableStatus status;

  @override
  ConsumerState<_ConnectSheet> createState() => _ConnectSheetState();
}

class _ConnectSheetState extends ConsumerState<_ConnectSheet> {
  late final Set<String> _selected = widget.status.metrics.map((m) => m.type).toSet();
  late bool _share = widget.status.shareWithCaregivers;
  bool _consent = false;
  bool _busy = false;
  String? _error;
  bool _needsInstall = false;

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(wearablesRepositoryProvider);
    try {
      if (widget.status.demoMode) {
        await repo.demoConnect();
      } else {
        final platform = ref.read(healthPlatformServiceProvider);
        final availability = await platform.availability();
        if (availability == HealthPlatformAvailability.needsInstall) {
          setState(() => _needsInstall = true);
          return;
        }
        if (availability == HealthPlatformAvailability.unavailable) {
          setState(() => _error = platform.isSupported
              ? '${platform.platformLabel} is not available on this phone.'
              : 'Connecting a wearable needs the Sathi app on an Android phone (Health Connect) or an iPhone (Apple Health).');
          return;
        }
        final granted = await platform.requestPermissions(_selected.toList());
        if (granted.isEmpty) {
          setState(() => _error = 'No permission was given, so nothing will be read. You can try again at any time.');
          return;
        }
        await repo.connect(platform.platformId, granted);
      }
      if (_share != widget.status.shareWithCaregivers) await repo.setSharing(_share);
      refreshWearables(ref);
      if (!widget.status.demoMode) {
        final status = await repo.status();
        await ref.read(wearableSyncServiceProvider).syncNow(status);
        refreshWearables(ref);
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      setState(() => _error = AppFailure.fromError(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final categories = <String, List<MetricInfo>>{};
    for (final m in widget.status.metrics) {
      categories.putIfAbsent(m.category, () => []).add(m);
    }
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(CareSpacing.screenH, 0, CareSpacing.screenH, CareSpacing.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.status.demoMode ? 'Connect the demo watch' : 'Connect your wearable', style: text.headlineSmall),
            const SizedBox(height: CareSpacing.sm),
            Text(
              widget.status.demoMode
                  ? 'Demo mode: this loads synthetic sample data. No watch and no health permission are used, and it is not a real reading.'
                  : 'Sathi will READ the health data you choose from Health Connect (Android) or Apple Health (iPhone). '
                        'Your watch app (Samsung Health, Fitbit, Pixel Watch, Apple Watch…) must save its data there. '
                        'Sathi never writes health data, and you can disconnect at any time.',
              style: text.bodyLarge,
            ),
            const SizedBox(height: CareSpacing.lg),
            if (!widget.status.demoMode) ...[
              Text('What may Sathi read?', style: text.titleMedium),
              for (final entry in categories.entries)
                ExpansionTile(
                  title: Text(_categoryLabel(entry.key)),
                  subtitle: Text('${entry.value.where((m) => _selected.contains(m.type)).length} of ${entry.value.length} selected'),
                  children: [
                    for (final m in entry.value)
                      CheckboxListTile(
                        dense: true,
                        title: Text(m.label),
                        value: _selected.contains(m.type),
                        onChanged: (v) => setState(() => v == true ? _selected.add(m.type) : _selected.remove(m.type)),
                      ),
                  ],
                ),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Share with my family caregivers'),
              subtitle: const Text('Only caregivers you have accepted can see it. You can turn this off later.'),
              value: _share,
              onChanged: (v) => setState(() => _share = v),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('I agree that Sathi may read the selected health data'),
              value: _consent,
              onChanged: (v) => setState(() => _consent = v ?? false),
            ),
            if (_needsInstall) ...[
              const CareInlineError(message: 'Health Connect needs to be installed or updated first.'),
              TextButton(onPressed: () => ref.read(healthPlatformServiceProvider).installHealthConnect(), child: const Text('Install Health Connect')),
            ],
            if (_error != null) CareInlineError(message: _error!),
            const SizedBox(height: CareSpacing.md),
            BigButton(
              label: widget.status.demoMode ? 'Load demo data' : 'Continue',
              icon: Icons.watch,
              isLoading: _busy,
              onPressed: _consent && (widget.status.demoMode || _selected.isNotEmpty) ? _connect : null,
            ),
          ],
        ),
      ),
    );
  }
}

String _categoryLabel(String c) => switch (c) {
  'HEART' => 'Heart',
  'ACTIVITY' => 'Activity',
  'SLEEP' => 'Sleep',
  'VITALS' => 'Vitals',
  _ => 'Body',
};
