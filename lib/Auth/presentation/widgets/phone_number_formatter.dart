import 'package:flutter/services.dart';

import '../../domain/entities/phone_country.dart';

/// Formats a mobile number for [country] as the user types:
/// "+1  (415) 555-0142", "+91  98765 43210".
///
/// Keeps at most the country's national digits. Deleting a formatting
/// character removes the digit before it so backspace never gets stuck.
class PhoneNumberFormatter extends TextInputFormatter {
  const PhoneNumberFormatter(this.country);

  final PhoneCountry country;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final oldDigits = country.digitsOfField(oldValue.text);
    var digits = country.digitsOfField(newValue.text);

    final deletedFormattingOnly =
        newValue.text.length < oldValue.text.length && digits == oldDigits;
    if (deletedFormattingOnly && digits.isNotEmpty) {
      digits = digits.substring(0, digits.length - 1);
    }

    final text = country.formatField(digits);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// US shortcuts (kept for existing callers and tests).
abstract final class UsPhoneNumberFormatter {
  static const String countryPrefix = '+1  ';

  /// National digits contained in a formatted [text]. US numbers never
  /// start with 1: a leading 1 is the country code typed again.
  static String digitsOf(String text) => PhoneCountry.us.digitsOf(text);

  /// Formatted text for [digits]; empty when there are none.
  static String format(String digits) => PhoneCountry.us.formatField(digits);
}

/// The phone field's formatter and helpers for a [PhoneCountry].
extension PhoneCountryField on PhoneCountry {
  TextInputFormatter get formatter => PhoneNumberFormatter(this);

  /// "+91  " — the code shown at the start of the field.
  String get fieldPrefix => '$dialCode  ';

  /// Field text for [digits]: "+91  98765 43210"; empty without digits.
  String formatField(String digits) =>
      digits.isEmpty ? '' : '$fieldPrefix${formatNational(digits)}';

  /// National digits in the field's [text].
  String digitsOfField(String text) => digitsOf(text);

  /// "+91  98765 43210" shown in the empty field.
  String get fieldHint => '$fieldPrefix$example';
}
