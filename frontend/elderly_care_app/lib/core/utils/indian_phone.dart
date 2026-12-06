import 'package:flutter/services.dart';

/// Indian mobile numbers: the app always stores them as `+91` followed by exactly 10 digits.
/// Screens show and edit only the 10 digits; the `+91` is added when saving.
class IndianPhone {
  const IndianPhone._();

  static const countryCode = '+91';
  static const length = 10;

  /// The 10 digits of a number typed, pasted or stored in any common format
  /// ("+91 98765 43210", "098765-43210", "9876543210"). Never returns more than 10 digits.
  static String digitsOf(String? value) {
    var d = (value ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    if (d.length > length && d.startsWith('91')) {
      d = d.substring(2);
    } else if (d.length > length && d.startsWith('0')) {
      d = d.substring(1);
    }
    return d.length > length ? d.substring(0, length) : d;
  }

  static bool isValid(String digits) => RegExp(r'^[0-9]{10}$').hasMatch(digits);

  /// "+919876543210", or an empty string when nothing was entered.
  static String toStored(String digits) => digits.isEmpty ? '' : '$countryCode$digits';
}

/// Keeps a phone field to digits only and at most 10 of them. A pasted "+91 98765 43210" is
/// reduced to its 10 digits instead of being rejected.
class IndianPhoneFormatter extends TextInputFormatter {
  const IndianPhoneFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = IndianPhone.digitsOf(newValue.text);
    return TextEditingValue(text: digits, selection: TextSelection.collapsed(offset: digits.length));
  }
}
