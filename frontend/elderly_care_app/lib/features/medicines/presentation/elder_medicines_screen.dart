import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_card.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../../../shared/widgets/error_view.dart';
import '../../../shared/widgets/loading_view.dart';
import '../../home/application/caregiver_home_providers.dart';
import 'medicines_screen.dart';

/// A caregiver's read-only view of a linked elder's medicines. Each one opens the same details
/// page the elder sees, including "Ask Sathi AI" (answers from the medicine knowledge base).
class ElderMedicinesScreen extends ConsumerWidget {
  const ElderMedicinesScreen({required this.elderId, super.key, this.elderName});
  final String elderId;
  final String? elderName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final care = ref.watch(elderTodayCareProvider(elderId));
    return Scaffold(
      appBar: AppBar(title: Text(elderName == null ? 'Medicines' : "$elderName's Medicines")),
      body: SafeArea(
        child: care.when(
          loading: () => const LoadingView(),
          error: (e, _) => ErrorView(message: AppFailure.fromError(e).message, onRetry: () => ref.invalidate(elderTodayCareProvider(elderId))),
          data: (c) => c.medicines.isEmpty
              ? CareEmptyState(
                  icon: Icons.medication_outlined,
                  iconColor: CareColors.accentWarm,
                  iconBackground: CareColors.accentWarmSoft,
                  title: 'No medicines yet',
                  message: "Medicines are added in ${elderName == null ? "your loved one's" : "$elderName's"} Sathi app.",
                )
              : RefreshIndicator(
                  onRefresh: () => ref.refresh(elderTodayCareProvider(elderId).future).then((_) {}, onError: (_) {}),
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, CareSpacing.sm, CareSpacing.screenH - 4, 104),
                    itemCount: c.medicines.length + 1,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, i) {
                      if (i == 0) return SafetyEntryCard(onTap: () => context.push('/safety/$elderId', extra: elderName));
                      final m = c.medicines[i - 1];
                      return MedicineCard(medicine: m, onTap: () => context.push('/safety/$elderId/medicines/${m.id}', extra: m));
                    },
                  ),
                ),
        ),
      ),
    );
  }
}

/// The caregiver home's medicine list: the first few, with the rest behind "View all".
class ElderMedicinesCard extends ConsumerWidget {
  const ElderMedicinesCard({required this.elderId, required this.elderName, super.key});
  final String elderId;
  final String elderName;

  static const _shown = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final care = ref.watch(elderTodayCareProvider(elderId));
    return care.when(
      loading: () => const CareCard(child: CareInlineLoading()),
      error: (e, _) => CareCard(child: CareInlineError(message: "Medicines couldn't load. ${AppFailure.fromError(e).message}")),
      data: (c) => c.medicines.isEmpty
          ? CareCard(child: Text("No medicines yet. They are added in $elderName's app.", style: CareText.cardBody))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final m in c.medicines.take(_shown)) ...[
                  MedicineCard(medicine: m, onTap: () => context.push('/safety/$elderId/medicines/${m.id}', extra: m)),
                  const SizedBox(height: CareSpacing.sm),
                ],
                const Text('Open a medicine to ask Sathi AI about its uses, side effects and precautions.', style: CareText.cardBody),
              ],
            ),
    );
  }
}
