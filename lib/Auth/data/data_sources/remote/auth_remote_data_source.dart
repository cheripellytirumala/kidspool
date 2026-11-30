import 'package:dio/dio.dart';

import '../../../../common/core/error/exceptions.dart';
import '../../../../common/core/network/api_client.dart';
import '../../../../common/core/network/auth_token_provider.dart';
import '../../../../common/core/utils/json_parser.dart';
import '../../../core/constants/auth_api_constants.dart';
import '../../../domain/entities/auth_requests.dart';
import '../../../domain/entities/phone_country.dart';

/// Throws only `AppException` subtypes; never returns raw JSON.
abstract interface class AuthRemoteDataSource {
  Future<OtpRequest> requestOtp(String phone);

  /// Returns the session created by `verify-otp`.
  Future<AuthSession> verifyOtp({required String phone, required String code});

  Future<void> setMyRole(String role);

  /// Saves the name; [startNow] approves a parent who skips the ID.
  /// Does nothing (no error) while that SQL isn't on the server.
  Future<void> saveProfileBasics({
    required String firstName,
    required String lastName,
    required bool startNow,
    String? email,
  });

  Future<void> addAddress(HomeAddress address);

  Future<void> submitIdentity(IdentitySubmission submission);

  /// Whether the app checks the driving licence before it's sent
  /// (`app_settings.license_auto_check`). True while the server has no
  /// `get_app_flags` yet.
  Future<bool> licenseAutoCheck();

  /// Enabled sign-in countries (`public.phone_countries` via
  /// `get_app_flags.phoneCountryRules`), in order. Null while the server
  /// doesn't send them.
  Future<List<PhoneCountry>?> phoneCountries();
}

class AuthRemoteDataSourceImpl implements AuthRemoteDataSource {
  const AuthRemoteDataSourceImpl(this._apiClient);

  final ApiClient _apiClient;

  @override
  Future<OtpRequest> requestOtp(String phone) {
    return _apiClient.invokeFunction(
      AuthApiConstants.requestOtp,
      data: {'phone': phone},
      skipAuth: true,
      parser: (json) {
        final map = _asMap(json);
        return OtpRequest(
          expiresIn: map.readInt('expiresIn') ?? 300,
          resendAfter: map.readInt('resendAfter') ?? 30,
          demoCode: map.readString('otp'),
        );
      },
    );
  }

  @override
  Future<AuthSession> verifyOtp({required String phone, required String code}) {
    return _apiClient.invokeFunction(
      AuthApiConstants.verifyOtp,
      data: {'phone': phone, 'otp': code},
      skipAuth: true,
      parser: (json) {
        final map = _asMap(json);
        final session = map['session'];
        final user = map['user'];
        if (session is! Map) throw const ParsingException();
        final s = Map<String, dynamic>.from(session);
        final access = s.readString('accessToken');
        final refresh = s.readString('refreshToken');
        if (access == null || refresh == null) throw const ParsingException();
        final expiresIn = s.readInt('expiresIn') ?? 3600;
        return AuthSession(
          accessToken: access,
          refreshToken: refresh,
          expiresAt:
              s.readInt('expiresAt') ??
              DateTime.now().millisecondsSinceEpoch ~/ 1000 + expiresIn,
          userId: user is Map ? user['id']?.toString() : null,
        );
      },
    );
  }

  @override
  Future<void> saveProfileBasics({
    required String firstName,
    required String lastName,
    required bool startNow,
    String? email,
  }) async {
    try {
      await _apiClient.rpc<void>(
        AuthApiConstants.setMyProfileBasics,
        params: {
          'firstName': firstName,
          'lastName': lastName,
          'startNow': startNow,
          // Optional; blank keeps the saved one.
          'email': (email == null || email.trim().isEmpty)
              ? null
              : email.trim(),
        },
        parser: (_) {},
      );
    } on ServerException catch (e) {
      // Older server without the function: keep the old behaviour.
      if (e.statusCode == 404 || e.data['code'] == 'PGRST202') return;
      rethrow;
    }
  }

  @override
  Future<bool> licenseAutoCheck() async {
    try {
      return await _apiClient.rpc<bool>(
        AuthApiConstants.getAppFlags,
        parser: (json) => json is! Map || json['licenseAutoCheck'] != false,
      );
    } on ServerException catch (e) {
      if (e.statusCode == 404 || e.data['code'] == 'PGRST202') return true;
      rethrow;
    }
  }

  @override
  Future<List<PhoneCountry>?> phoneCountries() async {
    try {
      return await _apiClient.rpc<List<PhoneCountry>?>(
        AuthApiConstants.getAppFlags,
        // Before sign-in: the anon key only.
        skipAuth: true,
        parser: (json) {
          final list = json is Map ? json['phoneCountryRules'] : null;
          if (list is! List) return null;
          return [
            for (final e in list)
              if (e is Map)
                ?PhoneCountry.fromJson(Map<String, dynamic>.from(e)),
          ];
        },
      );
    } on ServerException catch (e) {
      if (e.statusCode == 404 || e.data['code'] == 'PGRST202') return null;
      rethrow;
    }
  }

  @override
  Future<void> setMyRole(String role) {
    return _apiClient.rpc<void>(
      AuthApiConstants.setMyRole,
      params: {'role': role},
      parser: (_) {},
    );
  }

  @override
  Future<void> addAddress(HomeAddress address) {
    return _apiClient.rpc<void>(
      AuthApiConstants.addAddress,
      params: {
        'addressLine1': address.street.trim(),
        'addressLine2': address.apt.trim().isEmpty ? null : address.apt.trim(),
        'city': address.city.trim(),
        'state': address.stateCode.trim(),
        'zip': address.zip.trim(),
        'latitude': address.latitude,
        'longitude': address.longitude,
        'label': 'Home',
        'isDefault': address.isDefault,
      },
      parser: (_) {},
    );
  }

  @override
  Future<void> submitIdentity(IdentitySubmission submission) async {
    final form = FormData.fromMap({
      'firstName': submission.firstName.trim(),
      'lastName': submission.lastName.trim(),
      'idType': submission.idType,
      if (submission.selfiePath != null)
        'selfie': await MultipartFile.fromFile(submission.selfiePath!),
      'idFront': await MultipartFile.fromFile(submission.idFrontPath),
      if (submission.idBackPath != null)
        'idBack': await MultipartFile.fromFile(submission.idBackPath!),
    });
    await _apiClient.invokeFunction<void>(
      AuthApiConstants.submitIdentityVerification,
      data: form,
      parser: (_) {},
    );
  }

  static Map<String, dynamic> _asMap(dynamic json) {
    if (json is! Map) throw const ParsingException();
    return Map<String, dynamic>.from(json);
  }
}
