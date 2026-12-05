import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/big_button.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/domain/app_user.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _isLoggingOut = false;
  bool _isSavingPreference = false;
  bool _isSavingLanguage = false;

  Future<void> _logout() async {
    final s = AppStrings.of(context);
    final confirmed = await showConfirmDialog(context, title: s.logOutConfirmTitle, message: s.logOutConfirmMessage, confirmLabel: s.logOut, cancelLabel: s.cancel);
    if (!confirmed) return;
    setState(() => _isLoggingOut = true);
    try {
      await ref.read(authControllerProvider.notifier).logout();
    } catch (_) {
      // The controller has already switched to signed-out; there's nothing useful for the user
      // to do with a local storage error here, so don't surface it as an unhandled exception.
    } finally {
      // The router's redirect also handles this, but navigate explicitly so logout can
      // never leave the user stranded on this screen with a spinning button.
      if (mounted) context.go('/login');
    }
  }

  Future<void> _toggleNotifyOnMissedDose(bool value) async {
    setState(() => _isSavingPreference = true);
    try {
      await ref.read(authRepositoryProvider).updateNotificationPreferences(notifyOnMissedDose: value);
      await ref.read(authControllerProvider.notifier).refreshProfile();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppFailure.fromError(e).message)));
    } finally {
      if (mounted) setState(() => _isSavingPreference = false);
    }
  }

  /// Saves the chosen language to the account; the whole app switches as soon as it's saved.
  Future<void> _chooseLanguage(String current) async {
    final s = AppStrings.of(context);
    final picked = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(s.chooseLanguage),
        children: [
          RadioGroup<String>(
            groupValue: current,
            onChanged: (v) => Navigator.of(dialogContext).pop(v),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [for (final l in appLanguages) RadioListTile<String>(value: l.code, title: Text(l.label))],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
            child: Text(s.languageNote, style: Theme.of(dialogContext).textTheme.bodySmall),
          ),
        ],
      ),
    );
    if (picked == null || picked == current || !mounted) return;
    setState(() => _isSavingLanguage = true);
    try {
      await ref.read(authControllerProvider.notifier).updateProfile(preferredLanguage: picked);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppStrings.forLanguage(picked).languageUpdated)));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppFailure.fromError(e).message)));
    } finally {
      if (mounted) setState(() => _isSavingLanguage = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authControllerProvider);
    final user = authState is AuthAuthenticated ? authState.user : null;
    final isCaregiver = user?.role == AppRole.caregiver;
    final s = AppStrings.of(context);
    final language = appLocaleFor(user?.preferredLanguage).languageCode;

    return Scaffold(
      appBar: AppBar(title: Text(s.settings)),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, CareSpacing.sm, CareSpacing.screenH - 4, CareSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                child: ListTile(
                  leading: const Icon(Icons.translate),
                  title: Text(s.language),
                  subtitle: Text(languageLabel(language)),
                  trailing: _isSavingLanguage
                      ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))
                      : const Icon(Icons.chevron_right),
                  onTap: _isSavingLanguage || user == null ? null : () => _chooseLanguage(language),
                ),
              ),
              if (isCaregiver) ...[
                const SizedBox(height: 12),
                Card(
                  child: SwitchListTile(
                    secondary: const Icon(Icons.notifications_active),
                    title: Text(s.missedDoseAlerts),
                    subtitle: Text(s.missedDoseAlertsSubtitle),
                    value: user?.notifyOnMissedDose ?? true,
                    onChanged: _isSavingPreference ? null : _toggleNotifyOnMissedDose,
                  ),
                ),
              ],
              const Spacer(),
              BigButton(label: s.logOut, icon: Icons.logout, isLoading: _isLoggingOut, color: CareColors.danger, onPressed: _logout),
            ],
          ),
        ),
      ),
    );
  }
}
