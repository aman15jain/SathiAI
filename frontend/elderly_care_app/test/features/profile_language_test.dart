import 'package:elderly_care_app/core/l10n/app_strings.dart';
import 'package:elderly_care_app/core/utils/validators.dart';
import 'package:elderly_care_app/features/auth/domain/app_user.dart';
import 'package:elderly_care_app/features/voice/domain/voice_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/pump_app.dart';

const _elder = AppUser(id: 'e1', email: 'rose@example.com', role: AppRole.elder, preferredLanguage: 'en', fullName: 'Rose');

Future<void> _openTab(WidgetTester tester, String label) async {
  await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Edit Profile saves only the changed fields and shows them on Profile', (tester) async {
    final harness = await pumpApp(tester, restoredSession: _elder);
    await _openTab(tester, 'Profile');
    expect(find.text('Not added'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);

    await tester.tap(find.text('Edit Profile'));
    await tester.pumpAndSettle();
    expect(find.text("Your email can't be changed here."), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextFormField, 'Full name'), 'Rose Sharma');
    await tester.enterText(find.widgetWithText(TextFormField, 'Phone number (optional)'), '+91 98765 43210');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(harness.auth.profileUpdates, [(fullName: 'Rose Sharma', phone: '+91 98765 43210', preferredLanguage: null)]);
    expect(find.text('Rose Sharma'), findsOneWidget);
    expect(find.text('+91 98765 43210'), findsOneWidget);
  });

  testWidgets('Edit Profile validates name and phone before saving', (tester) async {
    final harness = await pumpApp(tester, restoredSession: _elder);
    await _openTab(tester, 'Profile');
    await tester.tap(find.text('Edit Profile'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, 'Full name'), '  ');
    await tester.enterText(find.widgetWithText(TextFormField, 'Phone number (optional)'), 'call me');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Please enter your name'), findsOneWidget);
    expect(find.text('Enter a valid phone number'), findsOneWidget);
    expect(harness.auth.profileUpdates, isEmpty);
  });

  testWidgets('choosing Hindi in Settings switches the app and the voice assistant to Hindi', (tester) async {
    final harness = await pumpApp(tester, restoredSession: _elder);
    expect(find.text('Good day, Rose'), findsOneWidget);

    await _openTab(tester, 'Profile');
    // The Settings tile is further down the profile page.
    await tester.ensureVisible(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.textContaining('coming soon'), findsNothing);

    await tester.tap(find.text('Language'));
    await tester.pumpAndSettle();
    expect(find.text('Choose language'), findsOneWidget);
    await tester.tap(find.text('हिन्दी (Hindi)'));
    await tester.pumpAndSettle();

    expect(harness.auth.profileUpdates.single.preferredLanguage, 'hi');
    // The open screen switches immediately.
    expect(find.text('सेटिंग्स'), findsOneWidget);
    expect(find.text('भाषा'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await _openTab(tester, 'होम');
    expect(find.text('नमस्ते, Rose'), findsOneWidget);
    expect(find.text('बात करें'), findsOneWidget);
    expect(find.text('आपातकाल'), findsOneWidget);
    expect(find.text('दवाइयाँ'), findsOneWidget);

    // Voice: Hindi recognition, and the backend is asked to answer in Hindi.
    harness.voiceInput.transcriptToReturn = 'क्या मैंने दवा ली';
    harness.voice.resultToReturn = const VoiceProcessResult(type: 'information', response: 'आपने आज 1 में से 1 दवा ली है।', language: 'hi');
    await tester.tap(find.text('बात करें'));
    await tester.pumpAndSettle();
    expect(find.text('बोलने के लिए वेव दबाएँ'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.mic));
    await tester.pumpAndSettle();
    expect(harness.voiceInput.lastLocaleId, 'hi_IN');
    expect(harness.voice.lastLanguage, 'hi');
    expect(harness.voiceOutput.lastLanguageCode, 'hi-IN');
    expect(find.text('क्या मैंने दवा ली'), findsOneWidget);
  });

  testWidgets('a Hindi account opens straight into Hindi, including the SOS screen', (tester) async {
    await pumpApp(tester, restoredSession: _elder.copyWith(preferredLanguage: 'hi'));
    expect(find.text('नमस्ते, Rose'), findsOneWidget);

    await tester.ensureVisible(find.text('आपातकाल'));
    await tester.tap(find.text('आपातकाल'));
    await tester.pumpAndSettle();
    expect(find.text('अगर आपको अभी मदद चाहिए, तो नीचे का बटन दबाएँ।'), findsOneWidget);

    await tester.tap(find.text('SOS'));
    await tester.pumpAndSettle();
    expect(find.text('हाँ, मुझे मदद चाहिए'), findsOneWidget);
    expect(find.text('रद्द करें'), findsOneWidget);
  });

  test('language helpers fall back to English for unknown codes', () {
    expect(appLocaleFor('hi').languageCode, 'hi');
    expect(appLocaleFor('fr').languageCode, 'en');
    expect(appLocaleFor(null).languageCode, 'en');
    expect(languageLabel('hi'), 'हिन्दी (Hindi)');
    expect(AppStrings.forLanguage('xx'), isA<EnStrings>());
  });

  test('Hindi strings are filled in for every service type and differ from English', () {
    const en = EnStrings();
    const hi = HiStrings();
    for (final t in ['NURSING', 'ELDER_CARE', 'PHYSIOTHERAPY', 'COMPANION', 'OTHER']) {
      expect(hi.serviceLabel(t), isNot(en.serviceLabel(t)));
    }
    expect(hi.voiceExamples, isNotEmpty);
    expect(hi.goodDay('Rose'), contains('Rose'));
  });

  test('phone validation mirrors the backend rule', () {
    expect(Validators.isValidPhone('+91 98765 43210'), isTrue);
    expect(Validators.isValidPhone('011-2345 6789'), isTrue);
    expect(Validators.isValidPhone('12345'), isFalse);
    expect(Validators.isValidPhone('call me'), isFalse);
  });
}
