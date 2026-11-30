import 'package:flutter_test/flutter_test.dart';
import 'package:kidspool/Auth/domain/entities/phone_country.dart';
import 'package:kidspool/Auth/presentation/widgets/phone_number_formatter.dart';
import 'package:kidspool/profile/domain/entities/profile_details.dart';

void main() {
  tearDown(() => PhoneCountry.known = PhoneCountry.builtIn);

  group('India (+91)', () {
    final india = PhoneCountry.india;

    test('valid only with 10 digits starting 6-9 (same as the server)', () {
      expect(india.isValid('9876543210'), isTrue);
      expect(india.isValid('6000000000'), isTrue);
      expect(india.isValid('5876543210'), isFalse);
      expect(india.isValid('987654321'), isFalse);
    });

    test('field format and digits', () {
      expect(india.formatField('98765'), '+91  98765');
      expect(india.formatField('9876543210'), '+91  98765 43210');
      expect(india.digitsOf('+91  98765 43210'), '9876543210');
      // Country code typed again, or the trunk 0.
      expect(india.digitsOf('919876543210'), '9876543210');
      expect(india.digitsOf('09876543210'), '9876543210');
    });

    test('international format', () {
      expect(india.formatInternational('9876543210'), '+91 98765 43210');
    });
  });

  test('US unchanged', () {
    final us = PhoneCountry.us;
    expect(us.isValid('4155550142'), isTrue);
    expect(us.formatInternational('4155550142'), '+1 (415) 555-0142');
    expect(us.formatField('4155550142'), '+1  (415) 555-0142');
    expect(us.formatNational('415'), '(415)');
    expect(us.formatNational('4155'), '(415) 5');
    expect(UsPhoneNumberFormatter.digitsOf('+1  (999) 999-9999'), '9999999999');
  });

  group('country from the server', () {
    final gb = PhoneCountry.fromJson({
      'iso': 'GB',
      'dialCode': '+44',
      'flag': '🇬🇧',
      'name': 'United Kingdom',
      'pattern': r'^7[0-9]{9}$',
      'format': '#### ######',
      'example': '7400 123456',
      'stripLeading': r'^0+',
    })!;

    test('UK rules work with no app change', () {
      expect(gb.nationalLength, 10);
      expect(gb.digitsOf('07400 123456'), '7400123456');
      expect(gb.digitsOf('+44  7400 123456'), '7400123456');
      expect(gb.isValid('7400123456'), isTrue);
      expect(gb.isValid('2071234567'), isFalse);
      expect(gb.formatField('7400123456'), '+44  7400 123456');
    });

    test('malformed rows are skipped', () {
      expect(PhoneCountry.fromJson({'iso': 'XX'}), isNull);
      expect(
        PhoneCountry.fromJson({
          'iso': 'XX',
          'dialCode': '44',
          'pattern': '.*',
          'format': '###',
        }),
        isNull,
      );
    });

    test('stored UK numbers display once known', () {
      PhoneCountry.known = [...PhoneCountry.builtIn, gb];
      expect(
        const ProfileDetails(phone: '+447400123456').displayPhone,
        '+44 7400 123456',
      );
    });
  });

  test('parse stored numbers', () {
    final india = PhoneCountry.parse('+919876543210')!;
    expect(india.country, PhoneCountry.india);
    expect(india.digits, '9876543210');
    final us = PhoneCountry.parse('+14155550142')!;
    expect(us.country, PhoneCountry.us);
    expect(us.digits, '4155550142');
    expect(PhoneCountry.parse('+4420'), isNull);
  });

  test('profile shows US and Indian numbers', () {
    expect(
      const ProfileDetails(phone: '+919876543210').displayPhone,
      '+91 98765 43210',
    );
    expect(
      const ProfileDetails(phone: '+14155550142').displayPhone,
      '+1 (415) 555-0142',
    );
  });
}
