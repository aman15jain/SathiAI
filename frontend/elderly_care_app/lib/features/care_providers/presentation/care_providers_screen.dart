import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/services/phone_service.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_pill.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/error_view.dart';
import '../../../shared/widgets/loading_view.dart';
import '../application/care_providers_providers.dart';
import '../data/care_providers_repository.dart';
import '../domain/care_provider.dart';

/// Find Care: one elder's care team (nurses, physios, attendants... the family already uses).
///
/// - Elder (no [elderId]): their own list, read-only, with Call / WhatsApp.
/// - Caregiver ([elderId] of a linked elder): the same list plus add, edit and remove.
class CareProvidersScreen extends ConsumerStatefulWidget {
  const CareProvidersScreen({super.key, this.elderId, this.elderName, this.initialService});

  final String? elderId;
  final String? elderName;

  /// Pre-selected filter, e.g. 'NURSING' when opened from a Find Care tile.
  final String? initialService;

  @override
  ConsumerState<CareProvidersScreen> createState() => _CareProvidersScreenState();
}

class _CareProvidersScreenState extends ConsumerState<CareProvidersScreen> {
  late String? _filter = careServiceTypes.contains(widget.initialService) ? widget.initialService : null;

  bool get _canManage => widget.elderId != null;

  void _add() {
    final service = _filter == null ? '' : '?service=$_filter';
    context.push('/care-providers/${widget.elderId}/add$service');
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final providers = ref.watch(careProvidersProvider(widget.elderId));
    final name = widget.elderName;

    return Scaffold(
      appBar: AppBar(title: Text(name == null || !_canManage ? s.careProviders : '${s.careProviders} · $name')),
      floatingActionButton: _canManage ? FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add), label: Text(s.addProvider)) : null,
      body: SafeArea(
        child: providers.when(
          loading: () => const LoadingView(),
          error: (e, _) => ErrorView(message: AppFailure.fromError(e).message, onRetry: () => ref.invalidate(careProvidersProvider(widget.elderId))),
          data: (all) {
            final shown = _filter == null ? all : all.where((p) => p.serviceType == _filter).toList();
            return RefreshIndicator(
              onRefresh: () async => ref.invalidate(careProvidersProvider(widget.elderId)),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, CareSpacing.sm, CareSpacing.screenH - 4, 104),
                children: [
                  CareInfoBanner(icon: Icons.verified_user_outlined, message: _canManage ? s.careProvidersDisclaimer : '${s.familyManagesList} ${s.careProvidersDisclaimer}'),
                  const SizedBox(height: CareSpacing.md),
                  if (all.isNotEmpty) ...[
                    _FilterChips(selected: _filter, counts: {for (final t in careServiceTypes) t: all.where((p) => p.serviceType == t).length}, onSelected: (t) => setState(() => _filter = t)),
                    const SizedBox(height: CareSpacing.md),
                  ],
                  if (all.isEmpty)
                    CareEmptyState(
                      icon: Icons.medical_services_outlined,
                      title: s.careProviders,
                      message: _canManage ? s.noProvidersCaregiver(name ?? '') : s.noProvidersElder,
                      actionLabel: _canManage ? s.addProvider : null,
                      actionIcon: _canManage ? Icons.add : null,
                      onAction: _canManage ? _add : null,
                    )
                  else if (shown.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: CareSpacing.xl),
                      child: Text(s.noProvidersOfType, style: Theme.of(context).textTheme.bodyLarge, textAlign: TextAlign.center),
                    )
                  else
                    for (final p in shown) _ProviderCard(provider: p, elderId: widget.elderId, canManage: _canManage),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _FilterChips extends StatelessWidget {
  const _FilterChips({required this.selected, required this.counts, required this.onSelected});
  final String? selected;
  final Map<String, int> counts;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return Wrap(
      spacing: CareSpacing.sm,
      runSpacing: CareSpacing.xs,
      children: [
        ChoiceChip(label: Text(s.all), selected: selected == null, onSelected: (_) => onSelected(null)),
        for (final t in careServiceTypes)
          if (counts[t]! > 0 || selected == t)
            ChoiceChip(label: Text('${s.serviceLabel(t)} (${counts[t]})'), selected: selected == t, onSelected: (_) => onSelected(t)),
      ],
    );
  }
}

class _ProviderCard extends ConsumerWidget {
  const _ProviderCard({required this.provider, required this.elderId, required this.canManage});
  final CareProvider provider;
  final String? elderId;
  final bool canManage;

  Future<void> _launch(BuildContext context, Future<bool> Function() open) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = AppStrings.of(context).couldNotOpenPhone;
    var ok = false;
    try {
      ok = await open();
    } catch (_) {}
    if (!ok) messenger.showSnackBar(SnackBar(content: Text(failed)));
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final s = AppStrings.of(context);
    final confirmed = await showConfirmDialog(
      context,
      title: s.removeProviderTitle,
      message: s.removeProviderMessage(provider.name),
      confirmLabel: s.remove,
      cancelLabel: s.cancel,
      isDestructive: true,
    );
    if (!confirmed || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(careProvidersRepositoryProvider).delete(provider.id);
      ref.invalidate(careProvidersProvider(elderId));
      messenger.showSnackBar(SnackBar(content: Text(s.providerRemoved(provider.name))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(AppFailure.fromError(e).message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final text = Theme.of(context).textTheme;
    final phone = ref.read(phoneServiceProvider);
    final whatsApp = provider.whatsAppNumber;

    return Card(
      margin: const EdgeInsets.only(bottom: CareSpacing.md),
      child: Padding(
        padding: const EdgeInsets.all(CareSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CareIconTile(icon: careServiceIcon(provider.serviceType)),
                const SizedBox(width: CareSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(provider.name, style: text.titleMedium),
                      Text(
                        [s.serviceLabel(provider.serviceType), if (provider.organization != null) provider.organization!].join(' · '),
                        style: text.bodyMedium,
                      ),
                    ],
                  ),
                ),
                if (canManage)
                  PopupMenuButton<String>(
                    tooltip: s.edit,
                    onSelected: (v) => v == 'edit' ? context.push('/care-providers/$elderId/edit', extra: provider) : _remove(context, ref),
                    itemBuilder: (_) => [
                      PopupMenuItem(value: 'edit', child: Text(s.edit)),
                      PopupMenuItem(value: 'remove', child: Text(s.remove)),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: CareSpacing.sm),
            Text(provider.phone, style: text.titleMedium?.copyWith(color: CareColors.primaryDark)),
            if (provider.visitSchedule != null) ...[
              const SizedBox(height: CareSpacing.xs),
              CareStatusPill(label: s.visits(provider.visitSchedule!), icon: Icons.event_repeat),
            ],
            if (provider.notes != null) ...[const SizedBox(height: CareSpacing.sm), Text(provider.notes!, style: text.bodyMedium)],
            if (provider.addedByName != null) ...[
              const SizedBox(height: CareSpacing.xs),
              Text(s.addedBy(provider.addedByName!), style: text.bodySmall),
            ],
            const SizedBox(height: CareSpacing.md),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _launch(context, () => phone.call(provider.phone)),
                    icon: const Icon(Icons.call),
                    label: Text(s.call),
                  ),
                ),
                if (whatsApp != null) ...[
                  const SizedBox(width: CareSpacing.sm),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _launch(context, () => phone.openWhatsApp(whatsApp)),
                      icon: const Icon(Icons.chat_outlined),
                      label: const Text('WhatsApp'),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
