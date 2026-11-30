/// A country whose mobile numbers can sign in. The list comes from the
/// server (`public.phone_countries` via `get_app_flags.phoneCountryRules`),
/// so a country is added or switched off without an app release. [us] and
/// [india] are built in for when the server can't be reached.
class PhoneCountry {
  PhoneCountry({
    required this.iso,
    required this.dialCode,
    required this.name,
    required String pattern,
    required this.format,
    this.flag = '',
    this.example = '',
    String stripLeading = r'^0+',
  }) : _pattern = RegExp(pattern),
       _stripLeading = RegExp(stripLeading),
       nationalLength = '#'.allMatches(format).length;

  /// ISO code, e.g. "US", "IN", "GB".
  final String iso;

  /// "+1", "+91".
  final String dialCode;
  final String flag;
  final String name;

  /// Field layout, one `#` per digit: "(###) ###-####".
  final String format;

  /// Example shown in the empty field: "(555) 000-0000".
  final String example;

  /// Digits in a full national number (the `#`s in [format]).
  final int nationalLength;

  final RegExp _pattern;

  /// Removed from the start of what's typed: the trunk 0, or the country
  /// code typed again (US "1").
  final RegExp _stripLeading;

  static final PhoneCountry us = PhoneCountry(
    iso: 'US',
    dialCode: '+1',
    flag: '🇺🇸',
    name: 'United States',
    pattern: r'^[0-9]{10}$',
    format: '(###) ###-####',
    example: '(555) 000-0000',
    stripLeading: r'^1+',
  );

  static final PhoneCountry india = PhoneCountry(
    iso: 'IN',
    dialCode: '+91',
    flag: '🇮🇳',
    name: 'India',
    pattern: r'^[6-9][0-9]{9}$',
    format: '##### #####',
    example: '98765 43210',
  );

  /// Built-in countries, used until (or unless) the server sends its list.
  static final List<PhoneCountry> builtIn = [us, india];

  /// Every country known right now (server list once loaded), used to read
  /// stored numbers back ([parse]).
  static List<PhoneCountry> known = builtIn;

  /// From a `get_app_flags.phoneCountryRules` entry; null when malformed.
  static PhoneCountry? fromJson(Map<String, dynamic> json) {
    String? str(String key) {
      final v = json[key];
      return v is String && v.trim().isNotEmpty ? v.trim() : null;
    }

    final iso = str('iso');
    final dial = str('dialCode');
    final pattern = str('pattern');
    final format = str('format');
    if (iso == null || dial == null || pattern == null || format == null) {
      return null;
    }
    if (!RegExp(r'^\+[0-9]{1,4}$').hasMatch(dial) || !format.contains('#')) {
      return null;
    }
    try {
      return PhoneCountry(
        iso: iso,
        dialCode: dial,
        name: str('name') ?? iso,
        flag: str('flag') ?? '',
        pattern: pattern,
        format: format,
        example: str('example') ?? '',
        stripLeading: str('stripLeading') ?? r'^0+',
      );
    } on FormatException {
      return null; // a regex Dart can't read
    }
  }

  /// Whether [digits] (national, digits only) is a complete mobile number.
  bool isValid(String digits) =>
      digits.length == nationalLength && _pattern.hasMatch(digits);

  /// National digits in [text]: drops a typed "+<code>", formatting, the
  /// trunk prefix, and anything past [nationalLength].
  String digitsOf(String text) {
    final national = text.startsWith(dialCode)
        ? text.substring(dialCode.length)
        : text.replaceFirst(RegExp(r'^\+'), '');
    var digits = national.replaceAll(RegExp(r'\D'), '');
    // The country code typed again in front of a full number.
    final code = dialCode.substring(1);
    if (digits.length > nationalLength && digits.startsWith(code)) {
      digits = digits.substring(code.length);
    }
    digits = digits.replaceFirst(_stripLeading, '');
    return digits.length > nationalLength
        ? digits.substring(0, nationalLength)
        : digits;
  }

  /// Progressive national format following [format]: "(415) 555-01",
  /// "98765 43". A closing ")" right after the last digit is kept so
  /// "(415)" reads as complete.
  String formatNational(String digits) {
    if (digits.isEmpty) return '';
    final out = StringBuffer();
    var i = 0;
    var pos = 0;
    while (pos < format.length && i < digits.length) {
      final ch = format[pos++];
      out.write(ch == '#' ? digits[i++] : ch);
    }
    // Digits beyond the format (shouldn't happen) are appended as-is.
    if (i < digits.length) out.write(digits.substring(i));
    while (pos < format.length && format[pos] == ')') {
      out.write(format[pos++]);
    }
    return out.toString();
  }

  /// "+1 (415) 555-0142", "+91 98765 43210"; empty without digits.
  String formatInternational(String digits) =>
      digits.isEmpty ? '' : '$dialCode ${formatNational(digits)}';

  /// Splits a stored number ("+14155550142", "+919876543210") into country
  /// and national digits using [known]; null when no country matches.
  static ({PhoneCountry country, String digits})? parse(String raw) {
    final trimmed = raw.trim();
    final digits = trimmed.replaceAll(RegExp(r'\D'), '');
    if (trimmed.startsWith('+') || digits.length > 10) {
      // Longest code first so "+44…" never matches a "+4" country.
      final byCode = [...known]
        ..sort((a, b) => b.dialCode.length.compareTo(a.dialCode.length));
      for (final c in byCode) {
        final code = c.dialCode.substring(1);
        if (digits.startsWith(code) &&
            digits.length - code.length == c.nationalLength) {
          return (country: c, digits: digits.substring(code.length));
        }
      }
    }
    if (digits.length == us.nationalLength) {
      return (country: us, digits: digits);
    }
    return null;
  }

  @override
  bool operator ==(Object other) => other is PhoneCountry && other.iso == iso;

  @override
  int get hashCode => iso.hashCode;

  @override
  String toString() => 'PhoneCountry($iso)';
}
