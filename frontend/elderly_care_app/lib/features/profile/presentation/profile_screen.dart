import 'dart:math' as math;

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_card.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/domain/app_user.dart';
import '../../care_providers/application/care_providers_providers.dart';
import '../../care_providers/domain/care_provider.dart';
import '../../emergency/application/caregiver_emergency_providers.dart';
import '../../family/application/family_providers.dart';
import '../../family/domain/family_link.dart';
import '../../medicines/application/medicines_providers.dart';
import '../../medicines/domain/medicine_models.dart';
import '../../notifications/application/notifications_providers.dart';
import '../application/profile_providers.dart';
import '../data/profile_photo_picker.dart';
import 'profile_widgets.dart';

enum _PhotoAction { gallery, camera, remove }

/// My Profile (both roles). Everything shown comes from the backend through the app's existing
/// providers: the account from GET /api/users/me, the photo from /api/users/me/photo, and the
/// statistics and care sections from the same endpoints the Medicines, Family, Alerts and
/// Notices screens use — so the numbers always match those screens and their permissions.
/// SathiAI has no bookings, ratings or payments, so none are shown.
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  bool _refreshFailed = false;
  bool _photoBusy = false;
  bool _savingAlerts = false;

  @override
  void initState() {
    super.initState();
    // The signed-in profile was loaded at sign-in; fetch it again so details changed on another
    // device show up here. Failures keep the saved profile on screen with a quiet notice.
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshProfile());
  }

  Future<void> _refreshProfile() async {
    try {
      await ref.read(authControllerProvider.notifier).refreshProfile();
      if (mounted && _refreshFailed) setState(() => _refreshFailed = false);
    } catch (_) {
      if (mounted) setState(() => _refreshFailed = true);
    }
  }

  Future<void> _pullToRefresh(AppRole role) async {
    ref.invalidate(familyLinksProvider);
    if (role == AppRole.caregiver) {
      ref.invalidate(caregiverEmergencyEventsProvider);
      ref.invalidate(notificationsProvider);
    } else {
      ref.invalidate(medicinesListProvider);
      ref.invalidate(todayDosesProvider);
      ref.invalidate(adherenceSummaryProvider);
      ref.invalidate(careProvidersProvider);
    }
    ref.invalidate(profilePhotoProvider);
    await _refreshProfile();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _changePhoto(AppUser user) async {
    final s = AppStrings.of(context);
    final picker = ref.read(profilePhotoPickerProvider);
    final action = await showModalBottomSheet<_PhotoAction>(
      context: context,
      // Above the tab bar and any snackbar (e.g. "Photo updated"), which would otherwise cover
      // the sheet's last option.
      useRootNavigator: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: CareSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(CareSpacing.xl, 0, CareSpacing.xl, CareSpacing.sm),
                child: Semantics(header: true, child: Text(user.hasPhoto ? s.changePhoto : s.addPhoto, style: Theme.of(sheet).textTheme.titleLarge)),
              ),
              _SheetOption(icon: Icons.photo_library_outlined, label: s.chooseFromGallery, onTap: () => Navigator.of(sheet).pop(_PhotoAction.gallery)),
              if (picker.supportsCamera)
                _SheetOption(icon: Icons.photo_camera_outlined, label: s.takePhoto, onTap: () => Navigator.of(sheet).pop(_PhotoAction.camera)),
              if (user.hasPhoto)
                _SheetOption(
                  icon: Icons.delete_outline,
                  label: s.removePhoto,
                  color: CareColors.danger,
                  onTap: () => Navigator.of(sheet).pop(_PhotoAction.remove),
                ),
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;

    final auth = ref.read(authControllerProvider.notifier);
    try {
      if (action == _PhotoAction.remove) {
        setState(() => _photoBusy = true);
        await auth.removeProfilePhoto();
        _snack(s.photoRemoved);
        return;
      }
      final picked = await picker.pick(action == _PhotoAction.camera ? ProfilePhotoSource.camera : ProfilePhotoSource.gallery);
      if (picked == null || !mounted) return;
      setState(() => _photoBusy = true);
      await auth.updateProfilePhoto(picked.bytes, contentType: picked.contentType);
      _snack(s.photoUpdated);
    } on UnsupportedPhotoException {
      _snack(s.unsupportedPhoto);
    } on PlatformException {
      // image_picker reports a denied permission or an unavailable camera this way.
      _snack(s.couldNotOpenPhotos);
    } catch (e) {
      _snack(AppFailure.fromError(e).message);
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  Future<void> _setMissedDoseAlerts(bool value) async {
    setState(() => _savingAlerts = true);
    try {
      await ref.read(authRepositoryProvider).updateNotificationPreferences(notifyOnMissedDose: value);
      await ref.read(authControllerProvider.notifier).refreshProfile();
    } catch (e) {
      _snack(AppFailure.fromError(e).message);
    } finally {
      if (mounted) setState(() => _savingAlerts = false);
    }
  }

  /// The app's real help channels: the voice assistant, family chat and calls, and (for an
  /// elder) Emergency SOS. There is no separate support desk, so none is offered.
  Future<void> _openHelp(bool isElder) async {
    final s = AppStrings.of(context);
    final route = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: CareSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(CareSpacing.xl, 0, CareSpacing.xl, CareSpacing.sm),
                child: Semantics(header: true, child: Text(s.needHelp, style: Theme.of(sheet).textTheme.titleLarge)),
              ),
              _SheetOption(
                icon: Icons.record_voice_over_outlined,
                label: s.talkToSathi,
                subtitle: s.talkToSathiSubtitle,
                onTap: () => Navigator.of(sheet).pop('/voice'),
              ),
              _SheetOption(
                icon: Icons.forum_outlined,
                label: s.messageFamily,
                subtitle: s.actionMessagesSubtitle,
                onTap: () => Navigator.of(sheet).pop('/connect'),
              ),
              if (isElder)
                _SheetOption(
                  icon: Icons.sos_outlined,
                  label: s.emergency,
                  subtitle: s.emergencySosSubtitle,
                  color: CareColors.danger,
                  onTap: () => Navigator.of(sheet).pop('/emergency'),
                ),
            ],
          ),
        ),
      ),
    );
    if (route != null && mounted) context.push(route);
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    final user = auth is AuthAuthenticated ? auth.user : null;
    if (user == null) return const Scaffold(body: SizedBox.shrink());

    final s = AppStrings.of(context);
    final isCaregiver = user.role == AppRole.caregiver;

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => _pullToRefresh(user.role),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = math.min(constraints.maxWidth, 760.0);
              final gutter = width >= 600 ? CareSpacing.xl : CareSpacing.lg;
              final content = width - gutter * 2;
              final statColumns = content >= 600 ? 4 : 2;
              final tileColumns = content >= 300 ? 2 : 1;
              // A two-column tile narrower than this stacks its icon above the text.
              final verticalTiles = tileColumns == 2 && (content - CareSpacing.md) / 2 < 330;

              return Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: width,
                  // Not lazy: the page is a short, fixed set of sections, all reachable by tests and
                  // screen readers without scrolling first.
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(gutter, CareSpacing.md, gutter, CareSpacing.xl),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _PageHeader(onSettings: () => context.push('/settings')),
                        if (_refreshFailed) ...[
                          const SizedBox(height: CareSpacing.md),
                          ProfileMessageCard(
                            icon: Icons.cloud_off_outlined,
                            message: s.profileRefreshFailed,
                            actionLabel: s.tryAgain,
                            onAction: _refreshProfile,
                          ),
                        ],
                        const SizedBox(height: CareSpacing.lg),
                        _ProfileHeaderCard(
                          user: user,
                          avatar: ProfileAvatar(
                            name: user.displayName,
                            photo: ref.watch(profilePhotoProvider),
                            busy: _photoBusy,
                            semanticLabel: '${s.profilePhotoOf(user.displayName)}. ${user.hasPhoto ? s.changePhoto : s.addPhoto}',
                            onTap: () => _changePhoto(user),
                          ),
                          onEdit: () => context.push('/profile/edit'),
                        ),
                        const SizedBox(height: CareSpacing.lg),
                        ProfileGrid(columns: statColumns, children: isCaregiver ? _caregiverStats(s) : _elderStats(s)),
                        const SizedBox(height: CareSpacing.xl),
                        if (isCaregiver) _caregiverElders(s, user) else _elderCareTeam(s),
                        const SizedBox(height: CareSpacing.xl),
                        CareSectionHeader(title: s.quickActions),
                        const SizedBox(height: CareSpacing.sm),
                        ProfileGrid(
                          columns: tileColumns,
                          children: [for (final t in isCaregiver ? _caregiverActions(s) : _elderActions(s)) t.build(vertical: verticalTiles)],
                        ),
                        const SizedBox(height: CareSpacing.xl),
                        CareSectionHeader(title: s.preferences),
                        const SizedBox(height: CareSpacing.sm),
                        ProfileGrid(
                          columns: tileColumns,
                          children: [for (final t in _preferences(s, user)) t.build(vertical: verticalTiles)],
                        ),
                        const SizedBox(height: CareSpacing.xl),
                        ProfileHelpBanner(title: s.needHelp, subtitle: s.needHelpSubtitle, actionLabel: s.getHelp, onAction: () => _openHelp(!isCaregiver)),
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

  // --- Statistics -------------------------------------------------------------------------

  List<Widget> _elderStats(AppStrings s) {
    final medicines = ref.watch(medicinesListProvider);
    final today = ref.watch(todayScheduleProvider);
    final adherence = ref.watch(adherenceSummaryProvider);
    final links = ref.watch(familyLinksProvider);
    return [
      ProfileStatTile(
        icon: Icons.medication_outlined,
        tone: ProfileTone.green,
        label: s.statActiveMedicines,
        value: medicines.whenData((m) => '${m.where((x) => x.isActive).length}'),
        onTap: () => context.go('/medicines'),
        onRetry: () => ref.invalidate(medicinesListProvider),
        retryLabel: s.statCouldNotLoad,
      ),
      ProfileStatTile(
        icon: Icons.task_alt,
        tone: ProfileTone.rose,
        label: s.statTakenToday,
        value: today.whenData((d) => '${d.where((v) => v.dose.status == DoseStatus.taken).length}/${d.length}'),
        onTap: () => context.push('/medicines/today'),
        onRetry: () {
          ref.invalidate(medicinesListProvider);
          ref.invalidate(todayDosesProvider);
        },
        retryLabel: s.statCouldNotLoad,
      ),
      ProfileStatTile(
        icon: Icons.insights_outlined,
        tone: ProfileTone.blue,
        label: s.statTaken30Days,
        // No dose was due in the period: there is no rate to show, so say so rather than "0%".
        value: adherence.whenData((a) => a.takenRate == null ? '—' : '${a.takenRate}%'),
        onTap: () => context.push('/medicines/history'),
        onRetry: () => ref.invalidate(adherenceSummaryProvider),
        retryLabel: s.statCouldNotLoad,
      ),
      ProfileStatTile(
        icon: Icons.diversity_3_outlined,
        tone: ProfileTone.amber,
        label: s.statFamilyCaregivers,
        value: links.whenData((l) => '${l.where((x) => x.status == FamilyLinkStatus.accepted).length}'),
        onTap: () => context.go('/family'),
        onRetry: () => ref.invalidate(familyLinksProvider),
        retryLabel: s.statCouldNotLoad,
      ),
    ];
  }

  List<Widget> _caregiverStats(AppStrings s) {
    final links = ref.watch(familyLinksProvider);
    final alerts = ref.watch(caregiverEmergencyEventsProvider);
    final notices = ref.watch(notificationsProvider);
    return [
      ProfileStatTile(
        icon: Icons.elderly,
        tone: ProfileTone.green,
        label: s.statEldersLinked,
        value: links.whenData((l) => '${l.where((x) => x.status == FamilyLinkStatus.accepted).length}'),
        onTap: () => context.go('/caregiver/family'),
        onRetry: () => ref.invalidate(familyLinksProvider),
        retryLabel: s.statCouldNotLoad,
      ),
      ProfileStatTile(
        icon: Icons.warning_amber_rounded,
        tone: ProfileTone.rose,
        label: s.statActiveAlerts,
        value: alerts.whenData((a) => '${a.where((e) => e.event.isActive).length}'),
        onTap: () => context.go('/caregiver/alerts'),
        onRetry: () => ref.invalidate(caregiverEmergencyEventsProvider),
        retryLabel: s.statCouldNotLoad,
      ),
      ProfileStatTile(
        icon: Icons.notifications_none,
        tone: ProfileTone.blue,
        label: s.statUnreadNotices,
        value: notices.whenData((n) => '${n.where((x) => x.isUnread).length}'),
        onTap: () => context.go('/caregiver/notifications'),
        onRetry: () => ref.invalidate(notificationsProvider),
        retryLabel: s.statCouldNotLoad,
      ),
      ProfileStatTile(
        icon: Icons.mark_email_unread_outlined,
        tone: ProfileTone.amber,
        label: s.statPendingInvites,
        value: links.whenData((l) => '${l.where((x) => x.status == FamilyLinkStatus.pending).length}'),
        onTap: () => context.go('/caregiver/family'),
        onRetry: () => ref.invalidate(familyLinksProvider),
        retryLabel: s.statCouldNotLoad,
      ),
    ];
  }

  // --- Care section (the design's "My Bookings" slot) -------------------------------------

  /// The elder's care team: the nurses, physios and helpers their family saved (Find Care).
  Widget _elderCareTeam(AppStrings s) {
    final providers = ref.watch(careProvidersProvider(null));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CareSectionHeader(title: s.myCareTeam, actionLabel: s.viewAll, onAction: () => context.push('/care-providers')),
        const SizedBox(height: CareSpacing.sm),
        providers.when(
          skipLoadingOnRefresh: true,
          loading: () => const ProfileCardSkeleton(),
          error: (e, _) => ProfileMessageCard(
            icon: Icons.cloud_off_outlined,
            message: AppFailure.fromError(e).message,
            actionLabel: s.tryAgain,
            onAction: () => ref.invalidate(careProvidersProvider(null)),
          ),
          data: (list) => list.isEmpty
              ? ProfileMessageCard(icon: Icons.groups_outlined, message: s.noProvidersElder)
              : Column(
                  children: [
                    for (final (i, p) in list.take(2).indexed) ...[
                      if (i > 0) const SizedBox(height: CareSpacing.md),
                      _CareProviderCard(provider: p, onTap: () => context.push('/care-providers')),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  /// The caregiver's linked elders, each opening that elder's care team.
  Widget _caregiverElders(AppStrings s, AppUser user) {
    final links = ref.watch(familyLinksProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CareSectionHeader(title: s.eldersInYourCare, actionLabel: s.viewAll, onAction: () => context.go('/caregiver/family')),
        const SizedBox(height: CareSpacing.sm),
        links.when(
          skipLoadingOnRefresh: true,
          loading: () => const ProfileCardSkeleton(),
          error: (e, _) => ProfileMessageCard(
            icon: Icons.cloud_off_outlined,
            message: AppFailure.fromError(e).message,
            actionLabel: s.tryAgain,
            onAction: () => ref.invalidate(familyLinksProvider),
          ),
          data: (all) {
            final elders = all.where((l) => l.status == FamilyLinkStatus.accepted).toList();
            if (elders.isEmpty) return ProfileMessageCard(icon: Icons.diversity_3_outlined, message: s.noEldersLinked);
            return Column(
              children: [
                for (final (i, link) in elders.take(3).indexed) ...[
                  if (i > 0) const SizedBox(height: CareSpacing.md),
                  _ElderCard(
                    name: link.counterpartLabel(user.id),
                    email: link.elderEmail,
                    linkedLabel: s.linked,
                    hint: s.openCareTeam,
                    onTap: () => context.push('/care-providers/${link.elderId}', extra: link.counterpartLabel(user.id)),
                  ),
                ],
              ],
            );
          },
        ),
      ],
    );
  }

  // --- Quick actions & preferences --------------------------------------------------------

  List<_Tile> _elderActions(AppStrings s) => [
    _Tile(Icons.event_note_outlined, ProfileTone.green, s.todaysSchedule, s.actionTodaysMedicinesSubtitle, () => context.push('/medicines/today')),
    _Tile(Icons.forum_outlined, ProfileTone.blue, s.familyConnect, s.actionMessagesSubtitle, () => context.push('/connect')),
    _Tile(Icons.contact_phone_outlined, ProfileTone.rose, s.emergencyContacts, s.actionEmergencyContactsSubtitle, () => context.push('/emergency/contacts')),
    _Tile(Icons.monitor_heart_outlined, ProfileTone.amber, s.healthData, s.healthDataSubtitle, () => context.push('/wearables')),
  ];

  List<_Tile> _caregiverActions(AppStrings s) => [
    _Tile(Icons.notifications_none, ProfileTone.rose, s.notifications, s.notificationsSubtitle, () => context.go('/caregiver/notifications')),
    _Tile(Icons.forum_outlined, ProfileTone.blue, s.familyConnect, s.actionMessagesSubtitle, () => context.push('/connect')),
    _Tile(Icons.warning_amber_rounded, ProfileTone.amber, s.emergencyAlerts, s.emergencyAlertsSubtitle, () => context.go('/caregiver/alerts')),
    _Tile(Icons.diversity_3_outlined, ProfileTone.green, s.eldersAndInvites, s.eldersAndInvitesSubtitle, () => context.go('/caregiver/family')),
  ];

  List<_Tile> _preferences(AppStrings s, AppUser user) {
    final language = languageLabel(appLocaleFor(user.preferredLanguage).languageCode);
    final common = [
      _Tile(Icons.translate, ProfileTone.amber, s.language, language, () => context.push('/settings')),
      _Tile(Icons.tune, ProfileTone.violet, s.settings, s.settingsSubtitle, () => context.push('/settings')),
    ];
    if (user.role == AppRole.caregiver) {
      final on = user.notifyOnMissedDose ?? true;
      return [
        _Tile(
          Icons.notifications_active_outlined,
          ProfileTone.green,
          s.missedDoseAlerts,
          s.missedDoseAlertsSubtitle,
          _savingAlerts ? null : () => _setMissedDoseAlerts(!on),
          trailing: _savingAlerts
              ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))
              : Semantics(
                  label: s.missedDoseAlerts,
                  child: Switch(value: on, onChanged: _setMissedDoseAlerts),
                ),
        ),
        ...common,
      ];
    }
    return [
      _Tile(Icons.health_and_safety_outlined, ProfileTone.green, s.healthProfile, s.healthProfileSubtitle, () => context.push('/medicines/health-profile')),
      _Tile(Icons.shield_outlined, ProfileTone.blue, s.medicineSafety, s.safetyCheckSubtitle, () => context.push('/medicines/safety')),
      ...common,
    ];
  }
}

/// One Quick Action / Preference, built as a [ProfileActionTile] once the layout is known.
class _Tile {
  const _Tile(this.icon, this.tone, this.title, this.subtitle, this.onTap, {this.trailing});

  final IconData icon;
  final ProfileTone tone;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;

  Widget build({required bool vertical}) =>
      ProfileActionTile(icon: icon, tone: tone, title: title, subtitle: subtitle, onTap: onTap, trailing: trailing, vertical: vertical);
}

class _PageHeader extends StatelessWidget {
  const _PageHeader({required this.onSettings});

  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final text = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  s.myProfile,
                  style: text.headlineMedium?.copyWith(fontWeight: FontWeight.w800, color: CareColors.textDark, letterSpacing: -0.5),
                ),
              ),
              const SizedBox(height: CareSpacing.xs),
              Text(s.myProfileSubtitle, style: text.bodyLarge?.copyWith(color: CareColors.textMuted)),
            ],
          ),
        ),
        IconButton(
          tooltip: s.settings,
          iconSize: 30,
          constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
          color: CareColors.textDark,
          onPressed: onSettings,
          icon: const Icon(Icons.settings_outlined),
        ),
      ],
    );
  }
}

/// Photo, name, email, phone, Edit Profile, and the account status card.
class _ProfileHeaderCard extends StatelessWidget {
  const _ProfileHeaderCard({required this.user, required this.avatar, required this.onEdit});

  final AppUser user;
  final Widget avatar;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final text = Theme.of(context).textTheme;
    final muted = text.bodyLarge?.copyWith(color: CareColors.textMuted);

    final editButton = FilledButton.tonalIcon(
      onPressed: onEdit,
      icon: const Icon(Icons.edit_outlined, size: 20),
      label: Text(s.editProfile),
      style: FilledButton.styleFrom(
        backgroundColor: CareColors.primarySoft,
        foregroundColor: CareColors.primaryDark,
        minimumSize: const Size(0, CareSizes.minTouch),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        shape: const StadiumBorder(),
      ),
    );
    final name = Semantics(
      header: true,
      child: Text(
        user.displayName,
        style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: CareColors.textDark),
      ),
    );

    Widget detail(IconData icon, String value) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 20, color: CareColors.primary),
        ),
        const SizedBox(width: CareSpacing.sm),
        Expanded(child: Text(value, style: muted)),
      ],
    );

    final memberSince = user.memberSince;
    final status = Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: const Color(0xFFEFF7F2), borderRadius: BorderRadius.circular(18)),
      child: Row(
        children: [
          const Icon(Icons.shield_outlined, size: 30, color: CareColors.primaryDark),
          const SizedBox(width: CareSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  user.role == AppRole.caregiver ? s.caregiverAccount : s.elderAccount,
                  style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: CareColors.primaryDark),
                ),
                const SizedBox(height: 2),
                Text(
                  memberSince == null ? s.signedInSecurely : '${s.memberSince(DateFormat.yMMM(s.localeName).format(memberSince))} · ${s.signedInSecurely}',
                  style: text.bodyMedium?.copyWith(color: CareColors.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return CareCard(
      child: LayoutBuilder(
        builder: (context, c) {
          final wide = c.maxWidth >= 520;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  avatar,
                  const SizedBox(width: 18),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (wide)
                          Row(
                            children: [
                              Expanded(child: name),
                              const SizedBox(width: CareSpacing.sm),
                              editButton,
                            ],
                          )
                        else
                          name,
                        const SizedBox(height: 6),
                        detail(Icons.email_outlined, user.email),
                        const SizedBox(height: 6),
                        detail(Icons.phone_outlined, user.phone ?? s.notAdded),
                        if (!wide) ...[const SizedBox(height: CareSpacing.md), editButton],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: CareSpacing.lg),
              status,
            ],
          );
        },
      ),
    );
  }
}

class _CareProviderCard extends StatelessWidget {
  const _CareProviderCard({required this.provider, required this.onTap});

  final CareProvider provider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final text = Theme.of(context).textTheme;
    final schedule = provider.visitSchedule;
    return CareCard(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: CareColors.primarySoft, borderRadius: BorderRadius.circular(18)),
            child: Icon(careServiceIcon(provider.serviceType), size: 32, color: CareColors.primaryDark),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  provider.name,
                  style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: CareColors.textDark),
                ),
                if (provider.organization?.trim().isNotEmpty == true) ...[
                  const SizedBox(height: 2),
                  Text(provider.organization!, style: text.bodyMedium?.copyWith(color: CareColors.textMuted)),
                ],
                if (schedule?.trim().isNotEmpty == true) ...[
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.event_outlined, size: 18, color: CareColors.textMuted),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(s.visits(schedule!), style: text.bodyMedium?.copyWith(color: CareColors.textMuted)),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: CareSpacing.sm),
                ProfilePill(label: s.serviceLabel(provider.serviceType)),
              ],
            ),
          ),
          const Icon(Icons.chevron_right, color: CareColors.textMuted),
        ],
      ),
    );
  }
}

class _ElderCard extends StatelessWidget {
  const _ElderCard({required this.name, required this.email, required this.linkedLabel, required this.hint, required this.onTap});

  final String name;
  final String email;
  final String linkedLabel;
  final String hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final initial = name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();
    return CareCard(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            width: 64,
            height: 64,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: CareColors.primarySoft, shape: BoxShape.circle),
            child: Text(
              initial,
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: CareColors.primaryDark),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: CareColors.textDark),
                ),
                if (email != name) ...[const SizedBox(height: 2), Text(email, style: text.bodyMedium?.copyWith(color: CareColors.textMuted))],
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(Icons.groups_outlined, size: 18, color: CareColors.primary),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        hint,
                        style: text.bodyMedium?.copyWith(color: CareColors.primary, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: CareSpacing.sm),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              ProfilePill(label: linkedLabel),
              const SizedBox(height: CareSpacing.sm),
              const Icon(Icons.chevron_right, color: CareColors.textMuted),
            ],
          ),
        ],
      ),
    );
  }
}

/// A large, easy-to-hit row in a bottom sheet.
class _SheetOption extends StatelessWidget {
  const _SheetOption({required this.icon, required this.label, required this.onTap, this.subtitle, this.color});

  final IconData icon;
  final String label;
  final String? subtitle;
  final Color? color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    minTileHeight: 64,
    contentPadding: const EdgeInsets.symmetric(horizontal: CareSpacing.xl),
    leading: Icon(icon, size: 28, color: color ?? CareColors.primaryDark),
    title: Text(
      label,
      style: TextStyle(fontWeight: FontWeight.w700, color: color ?? CareColors.textDark),
    ),
    subtitle: subtitle == null ? null : Text(subtitle!),
    onTap: onTap,
  );
}
