import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/utils/indian_phone.dart';

/// A phone field for Indian numbers. It always shows "+91" in front, accepts only digits, allows
/// at most 10, and warns below the field until exactly 10 digits are entered.
///
/// The controller holds just the 10 digits. Save with `IndianPhone.toStored(controller.text)`;
/// pre-fill with `IndianPhone.digitsOf(savedNumber)`.
class PhoneNumberField extends StatelessWidget {
  const PhoneNumberField({
    super.key,
    required this.controller,
    required this.label,
    this.required = true,
    this.requiredMessage,
    this.helperText,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String label;

  /// When false an empty field is fine (an optional number); anything typed must be 10 digits.
  final bool required;
  final String? requiredMessage;
  final String? helperText;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return TextFormField(
      controller: controller,
      autofocus: autofocus,
      keyboardType: TextInputType.phone,
      inputFormatters: const [IndianPhoneFormatter()],
      autovalidateMode: AutovalidateMode.onUserInteraction,
      decoration: InputDecoration(
        labelText: label,
        helperText: helperText,
        helperMaxLines: 2,
        prefixIcon: const Icon(Icons.phone_outlined),
        prefixText: '${IndianPhone.countryCode} ',
        // Keeps the label up so the "+91" is visible before anything is typed.
        floatingLabelBehavior: FloatingLabelBehavior.always,
        hintText: '10-digit number',
      ),
      validator: (value) {
        final digits = IndianPhone.digitsOf(value);
        if (digits.isEmpty) return required ? (requiredMessage ?? s.invalidPhone10) : null;
        return IndianPhone.isValid(digits) ? null : s.invalidPhone10;
      },
    );
  }
}
