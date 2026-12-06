import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/l10n/app_strings.dart';
import 'core/router/app_router.dart';
import 'core/theme/care_theme.dart';
import 'features/auth/application/auth_controller.dart';
import 'features/auth/domain/app_user.dart';
import 'features/communication/presentation/communication_bootstrap.dart';
import 'features/voice/presentation/assistant_bubble.dart';
import 'features/voice/presentation/voice_mic_button.dart';

class ElderlyCareApp extends ConsumerWidget {
  const ElderlyCareApp({super.key});

  static final _standardTheme = CareTheme.data();
  static final _comfortTheme = CareTheme.data(comfort: true);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // One Sathi design system everywhere; while an elder is signed in it uses the
    // comfort sizing (larger type, 64dp buttons).
    final auth = ref.watch(authControllerProvider);
    final isElder = auth is AuthAuthenticated && auth.user.role == AppRole.elder;
    // The signed-in user's language (Settings / Edit Profile); English before sign-in.
    final locale = appLocaleFor(auth is AuthAuthenticated ? auth.user.preferredLanguage : null);

    return MaterialApp.router(
      title: 'Sathi',
      theme: isElder ? _comfortTheme : _standardTheme,
      routerConfig: ref.watch(appRouterProvider),
      locale: locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [AppStrings.delegate, ...GlobalMaterialLocalizations.delegates],
      // Keeps the live call/chat connection and opens the call screen when a call rings.
      builder: (context, child) => CommunicationBootstrap(
        child: VoiceMicOverlay(child: AssistantBubbleOverlay(child: child ?? const SizedBox.shrink())),
      ),
    );
  }
}
