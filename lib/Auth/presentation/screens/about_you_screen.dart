import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:provider/provider.dart';

import '../../../common/core/constants/app_constants.dart';
import '../../../common/core/di/injection_container.dart';
import '../../../common/core/usecase/usecase.dart';
import '../../../common/core/router/app_routes.dart';
import '../../../common/domain/entities/picked_address.dart';
import '../../../common/presentation/screens/map_address_picker_screen.dart';
import '../../../common/presentation/theme/app_assets.dart';
import '../../../common/presentation/theme/app_colors.dart';
import '../../../common/presentation/widgets/app_button.dart';
import '../../../common/presentation/widgets/app_loader.dart';
import '../../../common/presentation/widgets/app_checkbox_row.dart';
import '../../../common/presentation/widgets/app_chip_button.dart';
import '../../../common/presentation/widgets/app_icon.dart';
import '../../../common/presentation/widgets/app_screen.dart';
import '../../../common/presentation/widgets/app_snack.dart';
import '../../../common/presentation/theme/app_text_styles.dart';
import '../../../common/presentation/widgets/app_select_card.dart';
import '../../core/constants/auth_assets.dart';
import '../../domain/entities/ride_role.dart';
import '../../../profile/domain/entities/ride_mode.dart';
import '../../../profile/domain/usecases/sign_out.dart';
import '../../../profile/presentation/widgets/profile_sheets.dart';
import '../providers/auth_flow_provider.dart';
import '../widgets/home_map_preview.dart';
import '../widgets/about_you_widgets.dart';
import '../widgets/verified_phone_tile.dart';

/// Route arguments for [AboutYouScreen].
class AboutYouArgs {
  const AboutYouArgs({this.fromProfile = false});

  /// Opened from Profile → "Edit my details": shows a back button and,
  /// once saved, returns to Profile instead of continuing sign-up.
  final bool fromProfile;
}

/// S04 · About you — Figma nodes 1018:7939 ("I can offer and request rides"
/// selected) and 1018:8075 ("I need rides" selected). Both frames are the
/// two states of the role picker on this one screen.
class AboutYouScreen extends StatelessWidget {
  const AboutYouScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments;
    final fromProfile = args is AboutYouArgs && args.fromProfile;
    return ChangeNotifierProvider<AuthFlowProvider>.value(
      value: sl<AuthFlowProvider>(),
      child: _AboutYouBody(fromProfile: fromProfile),
    );
  }
}

class _AboutYouBody extends StatefulWidget {
  const _AboutYouBody({required this.fromProfile});

  final bool fromProfile;

  @override
  State<_AboutYouBody> createState() => _AboutYouBodyState();
}

class _AboutYouBodyState extends State<_AboutYouBody> {
  late final AuthFlowProvider _flow = context.read<AuthFlowProvider>();

  late final TextEditingController _firstName = TextEditingController(
    text: _flow.firstName,
  );
  late final TextEditingController _lastName = TextEditingController(
    text: _flow.lastName,
  );
  late final TextEditingController _email = TextEditingController(
    text: _flow.email,
  );
  late final TextEditingController _street = TextEditingController(
    text: _flow.street,
  );
  late final TextEditingController _apt = TextEditingController(
    text: _flow.apt,
  );
  late final TextEditingController _zip = TextEditingController(
    text: _flow.zip,
  );
  late final TextEditingController _city = TextEditingController(
    text: _flow.city,
  );
  late final TextEditingController _stateCode = TextEditingController(
    text: _flow.stateCode,
  );

  @override
  void initState() {
    super.initState();
    // Show the verified number (and saved name) even when About you is
    // opened later, e.g. after an app restart.
    _flow.restoreFromProfile().then((_) {
      if (!mounted) return;
      if (_firstName.text.isEmpty) _firstName.text = _flow.firstName;
      if (_lastName.text.isEmpty) _lastName.text = _flow.lastName;
      if (_email.text.isEmpty) _email.text = _flow.email;
    });
  }

  @override
  void dispose() {
    for (final controller in [
      _firstName,
      _lastName,
      _email,
      _street,
      _apt,
      _zip,
      _city,
      _stateCode,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _useCurrentLocation() async {
    FocusScope.of(context).unfocus();
    final error = await _flow.useCurrentLocation();
    if (!mounted) return;
    if (error != null) return showAppSnack(context, error);
    _street.text = _flow.street;
    _zip.text = _flow.zip;
    _city.text = _flow.city;
    _stateCode.text = _flow.stateCode;
  }

  void _openWebPage(String title, String url) {
    FocusScope.of(context).unfocus();
    Navigator.pushNamed(
      context,
      AppRoutes.webPage,
      arguments: WebPageArgs(title: title, url: url),
    );
  }

  /// The profile photo doubles as the selfie checked against the ID.
  Future<void> _addPhoto() async {
    final fromCamera = await showPhotoSourceSheet(context);
    if (fromCamera == null || !mounted) return;
    final error = await _flow.pickSelfie(fromCamera: fromCamera);
    if (error != null && mounted) showAppSnack(context, error);
  }

  /// Full map: search or drag to the home, then fill the fields from it.
  Future<void> _pickOnMap() async {
    FocusScope.of(context).unfocus();
    final point = _flow.mapPoint;
    final picked = await MapAddressPickerScreen.open(
      context,
      title: 'Your home address',
      initial: point == null
          ? null
          : PickedAddress(
              latitude: point.latitude,
              longitude: point.longitude,
              street: _flow.street,
              city: _flow.city,
              stateCode: _flow.stateCode,
              zip: _flow.zip,
            ),
    );
    if (picked == null || !mounted) return;
    _flow.applyPickedAddress(picked);
    _street.text = _flow.street;
    _zip.text = _flow.zip;
    _city.text = _flow.city;
    _stateCode.text = _flow.stateCode;
  }

  /// Back during sign-up: the number is already verified (signed in), so
  /// sign out and return to the phone screen with the number filled in,
  /// ready to change.
  Future<void> _changePhoneNumber() async {
    FocusScope.of(context).unfocus();
    final ok = await showProfileConfirm(
      context,
      title: 'Change phone number?',
      message:
          'You’ll go back to enter a different number and verify it '
          'with a new code.',
      confirmLabel: 'Change number',
    );
    if (!ok || !mounted) return;
    final digits = _flow.phoneDigits;
    final result = await sl<SignOut>()(const NoParams());
    if (!mounted) return;
    final failure = result.getLeft().toNullable();
    if (failure != null) return showAppSnack(context, failure.message);
    resetSessionState();
    // The fresh sign-up flow starts with the old number, to edit.
    sl<AuthFlowProvider>().setPhoneDigits(digits);
    Navigator.of(
      context,
    ).pushNamedAndRemoveUntil(AppRoutes.phoneNumber, (_) => false);
  }

  Future<void> _continue() async {
    FocusScope.of(context).unfocus();
    if (!_flow.isProfileComplete) {
      // Mark each missing field; the summary shows above Continue (a snack
      // would cover the button).
      _flow.revealMissing();
      return;
    }
    final error = await _flow.submitProfile();
    if (!mounted) return;
    if (error != null) return showAppSnack(context, error);
    // Editing from Profile: saved, so go back there.
    if (widget.fromProfile) {
      showAppSnack(context, 'Your details are saved');
      Navigator.pop(context, true);
      return;
    }
    // Only parents who offer rides scan their driver's license; parents who
    // only need rides go straight to adding their kids.
    Navigator.pushNamed(
      context,
      _flow.role == RideRole.seeker
          ? AppRoutes.addChild
          : AppRoutes.scanPhotoId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final flow = context.watch<AuthFlowProvider>();

    // Transparent Material so the overlay message gets app text styles.
    return PopScope(
      // During sign-up this is the first screen: system back (Android) asks
      // to change the number instead of closing the app.
      canPop: widget.fromProfile,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !flow.isSaving) _changePhoneNumber();
      },
      child: Material(
        type: MaterialType.transparency,
        child: AppLoadingOverlay(
          isLoading: flow.isSaving || flow.isLocating || flow.isPreparingPhoto,
          message: flow.isSaving
              ? 'Saving…'
              : flow.isPreparingPhoto
              ? 'Preparing photo…'
              : 'Finding your location…',
          child: _buildForm(flow),
        ),
      ),
    );
  }

  Widget _buildForm(AuthFlowProvider flow) {
    final point = flow.mapPoint;
    return AppScreen(
      title: widget.fromProfile ? 'Your details' : 'About you',
      subtitle: widget.fromProfile
          ? null
          : 'A few details so other families know who they’re riding with.',
      backgroundColor: aboutPageBackground,
      gap: 16,
      // From Profile: back to Profile. During sign-up: change the number.
      showBack: true,
      onBack: widget.fromProfile ? null : _changePhoneNumber,
      children: [
        // ── You ──────────────────────────────────────────────────────────
        AboutSection(
          icon: const AppIcon(AppAssets.iconUser, size: 20),
          title: 'Your details',
          subtitle: 'Use your legal name, as on your photo ID.',
          children: [
            Center(
              child: AboutPhotoPicker(
                imagePath: flow.selfiePath,
                onTap: _addPhoto,
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: AboutTextField(
                    label: 'First name',
                    hint: 'e.g. Alex',
                    controller: _firstName,
                    textCapitalization: TextCapitalization.words,
                    autofillHints: const [AutofillHints.givenName],
                    onChanged: flow.setFirstName,
                    errorText: flow.errorFor(ProfileField.firstName),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: AboutTextField(
                    label: 'Last name',
                    hint: 'e.g. Morgan',
                    controller: _lastName,
                    textCapitalization: TextCapitalization.words,
                    autofillHints: const [AutofillHints.familyName],
                    onChanged: flow.setLastName,
                    errorText: flow.errorFor(ProfileField.lastName),
                  ),
                ),
              ],
            ),
            AboutTextField(
              label: 'Email',
              optional: true,
              hint: 'name@example.com',
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              onChanged: flow.setEmail,
              errorText: flow.errorFor(ProfileField.email),
            ),
            // Read-only: the number verified by OTP (or from the profile).
            if (flow.internationalPhone.isNotEmpty)
              VerifiedPhoneTile(phone: flow.internationalPhone),
          ],
        ),

        // ── Home ─────────────────────────────────────────────────────────
        AboutSection(
          icon: const AppIcon(AppAssets.iconHome, size: 20),
          title: 'Home address',
          subtitle: 'Used to find families near you. Never shown exactly.',
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: AppChipButton(
                label: flow.isLocating
                    ? 'Finding your location…'
                    : 'Use my current location',
                icon: const AppIcon(AppAssets.iconLocate, size: 16),
                onTap: flow.isLocating ? () {} : _useCurrentLocation,
              ),
            ),
            HomeMapPreview(
              label: flow.addressLabel,
              point: point == null
                  ? null
                  : LatLng(point.latitude, point.longitude),
              onTap: flow.isLocating ? null : _pickOnMap,
            ),
            AboutTextField(
              label: 'Street address',
              hint: '123 Main Street',
              controller: _street,
              textCapitalization: TextCapitalization.words,
              autofillHints: const [AutofillHints.streetAddressLine1],
              onChanged: flow.setStreet,
              errorText: flow.errorFor(ProfileField.street),
              leading: SvgPicture.asset(
                AuthAssets.iconHomeGlyph,
                width: 18,
                height: 17,
              ),
            ),
            AboutTextField(
              label: 'Apt / Unit',
              optional: true,
              hint: 'Apt 4B',
              controller: _apt,
              autofillHints: const [AutofillHints.streetAddressLine2],
              onChanged: flow.setApt,
            ),
            AboutTextField(
              label: 'City',
              hint: 'Your city',
              controller: _city,
              textCapitalization: TextCapitalization.words,
              autofillHints: const [AutofillHints.addressCity],
              onChanged: flow.setCity,
              errorText: flow.errorFor(ProfileField.city),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: AboutTextField(
                    label: 'State',
                    hint: 'e.g. CA',
                    controller: _stateCode,
                    textCapitalization: TextCapitalization.characters,
                    autofillHints: const [AutofillHints.addressState],
                    onChanged: flow.setStateCode,
                    errorText: flow.errorFor(ProfileField.state),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: AboutTextField(
                    label: 'ZIP',
                    optional: true,
                    hint: '94107',
                    controller: _zip,
                    keyboardType: TextInputType.number,
                    autofillHints: const [AutofillHints.postalCode],
                    onChanged: flow.setZip,
                  ),
                ),
              ],
            ),
            Text(
              'You can add more addresses later in Profile.',
              style: AppTextStyles.caption,
            ),
          ],
        ),

        // ── Role ─────────────────────────────────────────────────────────
        AboutSection(
          icon: SvgPicture.asset(AuthAssets.iconCar, width: 18, height: 14),
          title: 'How will you use ${AppConstants.appName}?',
          subtitle: 'You can change this any time.',
          children: [
            AppSelectCard(
              title: RideMode.seeker.title,
              subtitle: RideMode.seeker.description,
              icon: const AppIcon(AppAssets.iconKid, size: 22),
              selected: flow.role == RideRole.seeker,
              onTap: () => flow.selectRole(RideRole.seeker),
            ),
            AppSelectCard(
              title: RideMode.both.title,
              subtitle: RideMode.both.description,
              // Figma shows the car when selected (1018:7939) and the heart
              // when not (1018:8075).
              icon: flow.role == RideRole.both
                  ? SvgPicture.asset(
                      AuthAssets.iconCar,
                      width: 17.42,
                      height: 13.43,
                    )
                  : const AppIcon(AppAssets.iconHeart, size: 22),
              selected: flow.role == RideRole.both,
              onTap: () => flow.selectRole(RideRole.both),
            ),
            if (flow.errorFor(ProfileField.role) case final error?)
              _FieldError(error),
          ],
        ),

        // ── Agreements ───────────────────────────────────────────────────
        AboutSection(
          icon: const AppIcon(AppAssets.iconShield, size: 18),
          title: 'Almost done',
          children: [
            _Outlined(
              error: flow.errorFor(ProfileField.guardian) != null,
              child: AppCheckboxRow(
                value: flow.isGuardian,
                label:
                    'I’m 18 or older, and I only add people I’m responsible for or who agreed to it',
                onChanged: flow.setGuardian,
              ),
            ),
            if (flow.errorFor(ProfileField.guardian) case final error?)
              _FieldError(error),
            _Outlined(
              error: flow.errorFor(ProfileField.terms) != null,
              child: AppCheckboxRow(
                value: flow.agreedToTerms,
                label: 'I agree to the Terms and Privacy Policy',
                links: {
                  'Terms': () => _openWebPage('Terms', AppConstants.termsUrl),
                  'Privacy Policy': () =>
                      _openWebPage('Privacy Policy', AppConstants.privacyUrl),
                },
                onChanged: flow.setAgreedToTerms,
              ),
            ),
            if (flow.errorFor(ProfileField.terms) case final error?)
              _FieldError(error),
          ],
        ),
        if (flow.missingSummary case final summary?) _FieldError(summary),
        AppButton(
          label: widget.fromProfile ? 'Save' : 'Continue',
          isLoading: flow.isSaving,
          // Stays tappable: with fields missing it points them out.
          onPressed: _continue,
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}

/// A required choice that's still missing (red, under it).
class _FieldError extends StatelessWidget {
  const _FieldError(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        message,
        style: AppTextStyles.caption.copyWith(color: AppColors.danger),
      ),
    );
  }
}

/// Red outline around a required checkbox row that is still unticked.
class _Outlined extends StatelessWidget {
  const _Outlined({required this.error, required this.child});

  final bool error;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: error ? AppColors.danger : Colors.transparent,
          width: 1.5,
        ),
      ),
      child: child,
    );
  }
}
