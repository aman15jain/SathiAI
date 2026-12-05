import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../shared/widgets/care/care_states.dart';
import '../../../shared/widgets/care/care_pill.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/services/location_service.dart';
import '../../../core/services/phone_service.dart';
import '../../../shared/widgets/big_button.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/error_view.dart';
import '../../../shared/widgets/loading_view.dart';
import '../data/emergency_repository.dart';
import '../domain/emergency_contact.dart';
import '../domain/emergency_event.dart';

/// The Emergency/SOS screen (spec section 15/33). Triggering, notifying caregivers and
/// tracking status are all deterministic backend calls — nothing here is AI-driven.
class SosScreen extends ConsumerStatefulWidget {
  const SosScreen({super.key});

  @override
  ConsumerState<SosScreen> createState() => _SosScreenState();
}

class _SosScreenState extends ConsumerState<SosScreen> {
  bool _isTriggering = false;
  bool _isResolving = false;

  Future<void> _confirmAndTrigger() async {
    final s = AppStrings.of(context);
    final confirmed = await showConfirmDialog(
      context,
      title: s.emergencySosTitle,
      message: s.sosConfirmMessage,
      confirmLabel: s.sosConfirmLabel,
      cancelLabel: s.cancel,
      isDestructive: true,
    );
    if (!confirmed) return;

    setState(() => _isTriggering = true);
    try {
      final location = await ref.read(locationServiceProvider).getCurrentLocationOrNull();
      await ref.read(emergencyRepositoryProvider).triggerSOS(latitude: location?.latitude, longitude: location?.longitude);
      ref.invalidate(emergencyEventsProvider);
      ref.invalidate(activeEmergencyEventProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.caregiversAlerted)));
      }
    } catch (e) {
      if (mounted) await _showTriggerFailure(e);
    } finally {
      if (mounted) setState(() => _isTriggering = false);
    }
  }

  /// SOS is the one place a network failure must never be a quiet toast: if the server was
  /// never reached, the caregiver notification almost certainly did not go out either, so this
  /// says so plainly and sends the elder straight to their contacts to call manually instead.
  Future<void> _showTriggerFailure(Object error) async {
    if (!AppFailure.isNetworkError(error)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppFailure.fromError(error).message)));
      return;
    }
    final s = AppStrings.of(context);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(s.couldNotSendTitle),
        content: Text(s.couldNotSendMessage),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text(s.close)),
          FilledButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              context.push('/emergency/contacts');
            },
            child: Text(s.callAContact),
          ),
        ],
      ),
    );
  }

  Future<void> _resolve(String eventId) async {
    final s = AppStrings.of(context);
    final confirmed = await showConfirmDialog(context, title: s.imOkNowTitle, message: s.imOkMessage, confirmLabel: s.imOk, cancelLabel: s.cancel);
    if (!confirmed) return;

    setState(() => _isResolving = true);
    try {
      await ref.read(emergencyRepositoryProvider).resolve(eventId);
      ref.invalidate(emergencyEventsProvider);
      ref.invalidate(activeEmergencyEventProvider);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppFailure.fromError(e).message)));
    } finally {
      if (mounted) setState(() => _isResolving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeEvent = ref.watch(activeEmergencyEventProvider);
    final s = AppStrings.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(s.emergency),
        actions: [IconButton(icon: const Icon(Icons.contacts), tooltip: s.emergencyContacts, onPressed: () => context.push('/emergency/contacts'))],
      ),
      body: SafeArea(
        child: activeEvent.when(
          loading: () => const LoadingView(),
          error: (e, _) => ErrorView(message: AppFailure.fromError(e).message, onRetry: () => ref.invalidate(activeEmergencyEventProvider)),
          data: (event) => event == null
              ? _IdleView(isTriggering: _isTriggering, onTrigger: _confirmAndTrigger)
              : _ActiveEmergencyView(event: event, isResolving: _isResolving, onResolve: () => _resolve(event.id)),
        ),
      ),
    );
  }
}

class _IdleView extends StatelessWidget {
  const _IdleView({required this.isTriggering, required this.onTrigger});
  final bool isTriggering;
  final VoidCallback onTrigger;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(s.sosIdlePrompt, style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
            const SizedBox(height: CareSpacing.xxl),
            // Soft concentric halo so the SOS button reads as the one thing on the screen.
            Container(
              padding: const EdgeInsets.all(22),
              decoration: const BoxDecoration(color: CareColors.dangerSoft, shape: BoxShape.circle),
              child: SizedBox(
                width: 220,
                height: 220,
                child: ElevatedButton(
                  onPressed: isTriggering ? null : onTrigger,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: CareColors.danger,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: CareColors.danger.withValues(alpha: 0.6),
                    shape: const CircleBorder(),
                    elevation: 6,
                    shadowColor: CareColors.danger,
                  ),
                  child: isTriggering
                      ? const CircularProgressIndicator(color: Colors.white)
                      : const Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.warning_amber, size: 56),
                            SizedBox(height: 8),
                            Text('SOS', style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800)),
                          ],
                        ),
                ),
              ),
            ),
            const SizedBox(height: CareSpacing.xl),
            Text(s.sosIdleFooter, style: Theme.of(context).textTheme.bodyMedium, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

class _ActiveEmergencyView extends ConsumerWidget {
  const _ActiveEmergencyView({required this.event, required this.isResolving, required this.onResolve});
  final EmergencyEvent event;
  final bool isResolving;
  final VoidCallback onResolve;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contacts = ref.watch(emergencyContactsProvider);
    final s = AppStrings.of(context);
    final statusText = event.status == EmergencyEventStatus.acknowledged ? s.caregiverResponding : s.caregiversNotified;

    return ListView(
      padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, CareSpacing.sm, CareSpacing.screenH - 4, CareSpacing.xl),
      children: [
        Container(
          padding: const EdgeInsets.all(CareSpacing.lg + 4),
          decoration: BoxDecoration(
            color: CareColors.dangerSoft,
            borderRadius: BorderRadius.circular(CareRadius.card),
            border: Border.all(color: CareColors.dangerBorder),
          ),
          child: Row(
            children: [
              const CareIconTile(icon: Icons.warning_amber, color: Colors.white, background: CareColors.danger, circle: true, size: 56),
              const SizedBox(width: CareSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.emergencyActive, style: Theme.of(context).textTheme.titleLarge?.copyWith(color: CareColors.danger)),
                    Text(statusText, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: CareColors.textDark)),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: CareSpacing.xl),
        Text(s.callForHelp, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: CareSpacing.sm),
        contacts.when(
          loading: () => const CareInlineLoading(),
          error: (e, _) => CareInlineError(message: AppFailure.fromError(e).message),
          data: (list) => list.isEmpty
              ? Text(s.noEmergencyContacts, style: Theme.of(context).textTheme.bodyMedium)
              : Column(children: list.map((c) => _ContactCallCard(contact: c)).toList()),
        ),
        const SizedBox(height: 28),
        BigButton(label: s.imOkNowTitle, icon: Icons.check_circle, isLoading: isResolving, onPressed: onResolve),
      ],
    );
  }
}

class _ContactCallCard extends ConsumerWidget {
  const _ContactCallCard({required this.contact});
  final EmergencyContact contact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A Column (name/phone above, a full-width Call button below) rather than a
    // ListTile with a trailing button: at phone width, "Call" alongside a leading
    // icon and title/subtitle doesn't reliably fit a ListTile's trailing slot.
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(CareSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const CareIconTile(icon: Icons.person, circle: true),
                const SizedBox(width: CareSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(contact.name, style: Theme.of(context).textTheme.titleMedium),
                      Text(contact.relationship ?? contact.phone, style: Theme.of(context).textTheme.bodyMedium),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: CareSpacing.md),
            FilledButton.icon(onPressed: () => ref.read(phoneServiceProvider).call(contact.phone), icon: const Icon(Icons.call), label: Text(AppStrings.of(context).call)),
          ],
        ),
      ),
    );
  }
}
