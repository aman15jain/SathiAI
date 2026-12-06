import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_card.dart';
import '../../profile/presentation/profile_widgets.dart';
import '../application/health_tracker_providers.dart';
import 'health_record_sheet.dart';
import 'health_tracker_screen.dart';
import 'health_tracker_widgets.dart';

/// Every health log, newest first, grouped by day and loaded a page at a time. Same permissions
/// as the Health Tracker: hand-typed readings the viewer may change have Edit / Delete.
class HealthLogsScreen extends ConsumerWidget {
  const HealthLogsScreen({super.key, this.elderId});

  /// The linked elder a caregiver is looking at; null for the signed-in elder.
  final String? elderId;

  void _snack(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _dayHeader(AppStrings s, DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    if (day == today) return s.today;
    if (day == today.subtract(const Duration(days: 1))) return s.yesterday;
    return DateFormat('EEEE, d MMM yyyy').format(d);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final provider = healthLogsControllerProvider(elderId);
    final async = ref.watch(provider);

    Widget content;
    if (async.hasError && !async.hasValue) {
      content = ListView(
        padding: const EdgeInsets.all(CareSpacing.lg),
        children: [
          ProfileMessageCard(
            icon: Icons.cloud_off_outlined,
            message: AppFailure.fromError(async.error!).message,
            actionLabel: s.tryAgain,
            onAction: () => ref.invalidate(provider),
          ),
        ],
      );
    } else if (!async.hasValue) {
      content = const Center(child: CircularProgressIndicator());
    } else {
      final page = async.value!;
      final items = <Widget>[];
      DateTime? lastDay;
      for (final log in page.logs) {
        final day = DateTime(log.measuredAt.year, log.measuredAt.month, log.measuredAt.day);
        if (day != lastDay) {
          if (lastDay != null) items.add(const SizedBox(height: CareSpacing.md));
          items.add(
            Padding(
              padding: const EdgeInsets.only(bottom: CareSpacing.xs),
              child: Semantics(
                header: true,
                child: Text(_dayHeader(s, day), style: CareText.tileLabel.copyWith(color: CareColors.textMuted)),
              ),
            ),
          );
          lastDay = day;
        }
        items.add(
          HealthLogTile(
            log: log,
            onEdit: () async {
              final saved = await showHealthRecordSheet(context, elderId: elderId, existing: log);
              if (saved == true && context.mounted) _snack(context, s.readingUpdated);
            },
            onDelete: () => confirmDeleteReading(
              context,
              ref,
              elderId: elderId,
              log: log,
              onDone: (m) {
                if (context.mounted) _snack(context, m);
              },
            ),
          ),
        );
      }
      content = RefreshIndicator(
        onRefresh: () => ref.refresh(provider.future),
        child: ListView(
          key: const Key('all-health-logs'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(CareSpacing.lg, CareSpacing.sm, CareSpacing.lg, CareSpacing.xl),
          children: [
            if (page.logs.isEmpty)
              ProfileMessageCard(icon: Icons.monitor_heart_outlined, message: s.noHealthLogs)
            else
              CareCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: items),
              ),
            if (page.hasMore) ...[
              const SizedBox(height: CareSpacing.md),
              Center(
                child: OutlinedButton(
                  key: const Key('load-more-logs'),
                  onPressed: () => ref.read(provider.notifier).loadMore().catchError((Object e) {
                    if (context.mounted) _snack(context, AppFailure.fromError(e).message);
                  }),
                  child: Text(s.loadMore),
                ),
              ),
            ],
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(s.allHealthLogs)),
      body: SafeArea(child: content),
    );
  }
}
