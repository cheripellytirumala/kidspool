import 'package:equatable/equatable.dart';

import '../../../Auth/domain/entities/phone_country.dart';

/// Contact details of the signed-in parent (`profiles` row).
class ProfileDetails extends Equatable {
  const ProfileDetails({
    this.firstName = '',
    this.lastName = '',
    this.phone,
    this.email,
  });

  /// Legal name from the photo ID (falls back to the sign-up name).
  final String firstName;
  final String lastName;

  /// E.164, e.g. `+14155550142`.
  final String? phone;

  /// Optional contact email from About you.
  final String? email;

  /// "+1 (415) 555-0142" (US), "+91 98765 43210" (India), otherwise the raw
  /// value.
  String? get displayPhone {
    final raw = phone?.trim();
    if (raw == null || raw.isEmpty) return null;
    final parsed = PhoneCountry.parse(raw);
    if (parsed == null) return raw;
    return parsed.country.formatInternational(parsed.digits);
  }

  @override
  List<Object?> get props => [firstName, lastName, phone, email];
}
