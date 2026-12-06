import 'package:elderly_care_app/core/utils/indian_phone.dart';
import 'package:elderly_care_app/shared/widgets/phone_number_field.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:elderly_care_app/core/l10n/app_strings.dart';

void main() {
  test('digitsOf reduces any common format to the 10 digits', () {
    expect(IndianPhone.digitsOf('+91 98765 43210'), '9876543210');
    expect(IndianPhone.digitsOf('098765-43210'), '9876543210');
    expect(IndianPhone.digitsOf('9876543210'), '9876543210');
    expect(IndianPhone.digitsOf('98765432101234'), '9876543210'); // never more than 10
    expect(IndianPhone.digitsOf(null), '');
  });

  test('toStored adds +91, and leaves an empty field empty', () {
    expect(IndianPhone.toStored('9876543210'), '+919876543210');
    expect(IndianPhone.toStored(''), '');
    expect(IndianPhone.isValid('9876543210'), isTrue);
    expect(IndianPhone.isValid('98765'), isFalse);
    expect(IndianPhone.isValid('98765432101'), isFalse);
  });

  test('the field formatter keeps only digits, at most 10, and unwraps a pasted +91 number', () {
    const f = IndianPhoneFormatter();
    String run(String t) => f.formatEditUpdate(TextEditingValue.empty, TextEditingValue(text: t)).text;
    expect(run('98a76-5'), '98765');
    expect(run('+91 98765 43210'), '9876543210');
    expect(run('987654321055'), '9876543210');
  });

  testWidgets('the phone field shows +91 up front and warns below until there are 10 digits', (tester) async {
    final controller = TextEditingController();
    final formKey = GlobalKey<FormState>();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppStrings.delegate, ...GlobalMaterialLocalizations.delegates],
        supportedLocales: AppStrings.supportedLocales,
        home: Scaffold(body: Form(key: formKey, child: PhoneNumberField(controller: controller, label: 'Phone number'))),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('+91 '), findsOneWidget); // shown before anything is typed

    await tester.enterText(find.byType(TextFormField), '98765');
    await tester.pumpAndSettle();
    expect(find.text('Enter a 10-digit mobile number'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), '9876543210');
    await tester.pumpAndSettle();
    expect(find.text('Enter a 10-digit mobile number'), findsNothing);
    expect(formKey.currentState!.validate(), isTrue);
  });
}
