import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../auth/presentation/screens/scan_photo_id_screen.dart'
    show ScanIdArgs;
import '../../../auth/presentation/screens/about_you_screen.dart'
    show AboutYouArgs;
import '../../../add_kids/domain/entities/child.dart';
import '../../../add_kids/presentation/providers/kids_provider.dart';
import '../../../add_kids/presentation/screens/add_child_screen.dart'
    show AddChildArgs;
import '../../../add_kids/core/constants/kids_assets.dart';
import '../../../add_kids/data/data_sources/local/kid_activities_store.dart';
import '../../../add_kids/presentation/screens/where_kids_go_screen.dart'
    show WhereKidsGoArgs;
import '../../../common/core/constants/app_constants.dart';
import '../../../feedback/feedback_screen.dart';
import '../../../safety/presentation/widgets/account_safety.dart';
import '../../../common/core/di/injection_container.dart';
import '../../../common/core/router/app_routes.dart';
import '../../../common/domain/entities/my_status.dart';
import '../../../common/presentation/screens/map_address_picker_screen.dart';
import '../../../common/presentation/theme/app_assets.dart';
import '../../../common/presentation/theme/app_colors.dart';
import '../../../common/presentation/widgets/app_bottom_nav.dart';
import '../../../common/presentation/widgets/app_icon.dart';
import '../../../common/presentation/widgets/app_loader.dart';
import '../../../common/presentation/widgets/app_snack.dart';
import '../../../messages/domain/entities/ride_group.dart';
import '../../core/constants/profile_assets.dart';
import '../../core/constants/profile_styles.dart';
import '../../domain/entities/profile_overview.dart';
import '../../domain/entities/ride_mode.dart';
import '../../domain/entities/saved_address.dart';
import '../providers/profile_provider.dart';
import '../widgets/kid_profile_card.dart';
import '../widgets/profile_add_row.dart';
import '../widgets/profile_error_view.dart';
import '../widgets/profile_header.dart';
import '../widgets/profile_row.dart';
import '../widgets/profile_section_label.dart';
import '../widgets/profile_sheets.dart';
import '../../../common/presentation/theme/app_system_ui.dart';
import '../widgets/my_car_row.dart';

/// S18 · Profile.
///
/// Figma 960:8073 ("S18 · Profile1") is the base layout: header, how you use
/// RideHuddleAI, kids, driving, addresses, safety & log out. Tapping a kid opens
/// it into the detailed card of Figma 961:7601 ("S18 · Profile") with its
/// places; tapping the header again collapses it.
///
/// Data: `get_my_status`, `profiles` (phone, legal name), `get_my_kids`
/// (+ signed photo URLs), `get_my_addresses`.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<ProfileProvider>(
      create: (_) => sl<ProfileProvider>()..load(),
      child: const _ProfileView(),
    );
  }
}

class _ProfileView extends StatelessWidget {
  const _ProfileView();

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ProfileProvider>();
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final overview = provider.overview;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppSystemUi.dark,
      child: Scaffold(
        backgroundColor: AppColors.screen,
        body: AppLoadingOverlay(
          isLoading: provider.isLoading || provider.isSaving,
          child: Stack(
            children: [
              SafeArea(
                bottom: false,
                child: RefreshIndicator(
                  onRefresh: provider.load,
                  color: AppColors.ink,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      18,
                      8,
                      18,
                      AppBottomNav.height + bottomInset + 28,
                    ),
                    children: [
                      if (overview != null)
                        ..._withGaps(_sections(context, provider, overview))
                      else if (provider.showError)
                        ProfileErrorView(
                          message: provider.errorMessage ?? '',
                          onRetry: provider.load,
                        ),
                    ],
                  ),
                ),
              ),
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: AppBottomNav(current: AppTab.profile),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static List<Widget> _withGaps(List<Widget> children) => [
    for (final (i, child) in children.indexed) ...[
      if (i > 0) const SizedBox(height: 12),
      child,
    ],
  ];

  List<Widget> _sections(
    BuildContext context,
    ProfileProvider provider,
    ProfileOverview overview,
  ) {
    final actions = _ProfileActions(context, provider);
    return [
      ProfileHeader(
        name: overview.fullName,
        initials: overview.initials,
        contactLine: overview.contactLine,
        licenseVerified: overview.isLicenseVerified,
        rideModeLabel: overview.rideMode.title,
        onEdit: actions.editDetails,
      ),

      ProfileRow(
        icon: const _MaterialIcon(Icons.person_outline_rounded),
        title: 'Gender',
        subtitle: Gender.labelOf(overview.status.gender),
        onTap: () => actions.changeGender(overview.status.gender),
      ),

      // How you use RideHuddleAI
      const ProfileSectionLabel('How you use RideHuddleAI'),
      ProfileRow(
        background: AppColors.limeTint,
        icon: const AppIcon(ProfileAssets.swap22, size: 22),
        title: overview.rideMode.title,
        subtitle: overview.rideMode == RideMode.both
            ? 'Tap to change: get rides only'
            : 'Tap to change: get & give rides',
        onTap: () => actions.changeRideMode(overview.rideMode),
      ),

      // Kids
      const ProfileSectionLabel('Your members'),
      for (final kid in overview.kids)
        KidProfileCard(
          kid: kid,
          expanded: provider.isExpanded(kid.id),
          onToggle: () => provider.toggleKid(kid.id),
          onEdit: () => actions.editKid(kid.id),
          onRemove: kid.isSelf ? null : () => actions.removeKid(kid),
        ),
      if (overview.kidsError != null)
        ProfileSectionError(
          message: overview.kidsError!,
          onRetry: provider.load,
        ),
      ProfileAddRow(
        label: overview.kids.isEmpty ? 'Add your member' : 'Add a member',
        onTap: actions.addKid,
      ),

      // Locations: schools and activities (kept apart from the member cards)
      const ProfileSectionLabel('Locations'),
      for (final place in _kidPlaces(overview))
        ProfileRow(
          icon: AppIcon(
            place.isSchool ? ProfileAssets.school16 : KidsAssets.ball16,
            size: 20,
          ),
          title: place.name,
          subtitle: 'Location · ${place.kids}',
          onTap: () => actions.locationActions(place),
        ),
      ProfileAddRow(label: 'Add location', onTap: actions.addPlace),

      // Driving
      const ProfileSectionLabel('Driving'),
      _LicenseRow(status: overview.status, onScan: actions.scanLicense),
      // Seats only matter for parents who give rides.
      if (overview.rideMode == RideMode.both) const MyCarRow(),

      // Addresses
      const ProfileSectionLabel('Addresses'),
      for (final address in overview.addresses)
        ProfileRow(
          icon: const AppIcon(ProfileAssets.home, size: 22),
          title: address.title,
          subtitle: address.isDefault
              ? (address.city.isEmpty
                    ? 'Home point · used for every distance'
                    : 'Other members only see “${address.city}”')
              : address.region,
          trailing: address.isDefault
              ? const ProfilePill(label: 'Default')
              : null,
          onTap: () => actions.addressActions(address),
        ),
      if (overview.addressesError != null)
        ProfileSectionError(
          message: overview.addressesError!,
          onRetry: provider.load,
        ),
      ProfileAddRow(
        label: 'Add address',
        onTap: () => actions.addAddress(overview.addresses.isEmpty),
      ),

      // Ride groups
      if (overview.rideGroups.isNotEmpty) ...[
        const ProfileSectionLabel('Ride groups'),
        for (final group in overview.rideGroups.take(3))
          ProfileRow(
            icon: const _MaterialIcon(Icons.groups_outlined),
            title: group.name,
            subtitle: group.hasUnread
                ? '${group.membersLabel} · ${group.unread} new'
                : group.membersLabel,
            onTap: () => actions.openGroup(group),
          ),
        if (overview.rideGroups.length > 3)
          ProfileRow(
            icon: const AppIcon(AppAssets.iconChat, size: 22),
            title: 'See all ride groups',
            subtitle: '${overview.rideGroups.length} ride groups',
            onTap: actions.openRideGroups,
          ),
      ],

      // Safety & help
      const ProfileSectionLabel('Safety & help'),
      ProfileRow(
        icon: const AppIcon(ProfileAssets.lock, size: 22),
        title: 'Privacy',
        subtitle: 'We never show your phone or address',
        onTap: () => actions.openWeb('Privacy', AppConstants.privacyUrl),
      ),
      ProfileRow(
        icon: const _MaterialIcon(Icons.help_outline_rounded),
        title: 'Help & support',
        subtitle: 'Questions, safety, report a problem',
        onTap: () => actions.openWeb('Help & support', AppConstants.supportUrl),
      ),
      ProfileRow(
        icon: const _MaterialIcon(Icons.rate_review_outlined),
        title: 'Send feedback',
        subtitle: 'Report a problem or suggest an improvement',
        onTap: () => openFeedback(context),
      ),
      ProfileRow(
        icon: const _MaterialIcon(Icons.block_rounded),
        title: 'Blocked people',
        subtitle: 'People whose messages you’ve hidden',
        onTap: () => showBlockedPeopleSheet(context),
      ),
      ProfileRow(
        icon: const _MaterialIcon(Icons.delete_outline_rounded),
        iconBackground: ProfileStyles.sosTint,
        title: 'Delete account',
        titleColor: ProfileStyles.sos,
        subtitle: 'Permanently delete your account and data',
        onTap: actions.deleteAccount,
      ),
      ProfileRow(
        icon: const AppIcon(ProfileAssets.logout, size: 22),
        iconBackground: ProfileStyles.sosTint,
        title: 'Log out',
        titleColor: ProfileStyles.sos,
        showChevron: false,
        onTap: actions.signOut,
      ),
    ];
  }
}

/// A school or activity row: its name and which kids go there.
typedef _KidPlace = ({String id, String name, bool isSchool, String kids});

/// Schools (from the kids) first, then activities saved for them.
List<_KidPlace> _kidPlaces(ProfileOverview overview) {
  final names = {
    for (final k in overview.kids)
      if (k.firstName.isNotEmpty) k.id: k.displayName,
  };
  String kidsOf(Iterable<String> ids) =>
      [for (final id in ids) ?names[id]].join(' & ');

  final schools = <String, ({String name, List<String> kidIds})>{};
  for (final k in overview.kids) {
    final name = k.schoolName;
    if (name == null || name.isEmpty) continue;
    final key = k.schoolId ?? name;
    schools.putIfAbsent(key, () => (name: name, kidIds: [])).kidIds.add(k.id);
  }
  final activities = sl.isRegistered<KidActivitiesStore>()
      ? sl<KidActivitiesStore>().read()
      : const <KidActivity>[];
  return [
    for (final MapEntry(key: id, value: s) in schools.entries)
      (id: id, name: s.name, isSchool: true, kids: kidsOf(s.kidIds)),
    for (final a in activities)
      if (kidsOf(a.childIds) case final kids when kids.isNotEmpty)
        (id: a.place.id, name: a.place.name, isSchool: false, kids: kids),
  ];
}

/// Navigation and confirmations triggered from the profile.
class _ProfileActions {
  const _ProfileActions(this.context, this.provider);

  final BuildContext context;
  final ProfileProvider provider;

  Future<void> _push(String route, {Object? arguments}) async {
    await Navigator.pushNamed(context, route, arguments: arguments);
    await provider.load();
  }

  void _report(String? error) {
    if (error != null && context.mounted) showAppSnack(context, error);
  }

  void editDetails() => _push(
    AppRoutes.aboutYou,
    arguments: const AboutYouArgs(fromProfile: true),
  );

  void scanLicense() => _push(
    AppRoutes.scanPhotoId,
    arguments: const ScanIdArgs(allowSkip: false),
  );

  void editKid(String id) =>
      _push(AppRoutes.addChild, arguments: AddChildArgs(childId: id));

  void addKid() =>
      _push(AppRoutes.addChild, arguments: const AddChildArgs(askSchool: true));

  /// "Where do your kids go?"; Save comes back here (not to "All set").
  void addPlace() => _push(
    AppRoutes.whereKidsGo,
    arguments: const WhereKidsGoArgs(returnOnSave: true),
  );

  /// Remove a member (not "You"): asks first.
  Future<void> removeKid(Child kid) async {
    final ok = await showProfileConfirm(
      context,
      title: 'Remove ${kid.firstName}?',
      message:
          '${kid.firstName} and their places are removed from your members. '
          'Past rides stay in your history. You can add them again any time.',
      confirmLabel: 'Remove',
    );
    if (!ok || !context.mounted) return;
    final kids = sl<KidsProvider>();
    await kids.load();
    final error = await kids.removeChild(kid.id);
    if (!context.mounted) return;
    showAppSnack(context, error ?? '${kid.firstName} was removed.');
    await provider.load();
  }

  /// A location row: change who goes there, or delete it.
  Future<void> locationActions(_KidPlace place) async {
    final action = await showLocationActionsSheet(
      context,
      name: place.name,
      detail: place.kids,
    );
    if (action == null || !context.mounted) return;
    switch (action) {
      case LocationAction.edit:
        addPlace();
      case LocationAction.delete:
        final ok = await showProfileConfirm(
          context,
          title: 'Delete ${place.name}?',
          message:
              'It’s removed for ${place.kids}. Rides already asked for keep '
              'their drop-off.',
          confirmLabel: 'Delete',
        );
        if (!ok || !context.mounted) return;
        final kids = sl<KidsProvider>();
        await kids.load();
        final error = await kids.deleteLocation(
          place.id,
          isMain: place.isSchool,
        );
        if (!context.mounted) return;
        showAppSnack(context, error ?? '${place.name} was deleted.');
        await provider.load();
    }
  }

  Future<void> changeRideMode(RideMode current) async {
    final mode = await showRideModeSheet(context, current);
    if (mode == null) return;
    _report(await provider.setRideMode(mode));
  }

  Future<void> changeGender(Gender? current) async {
    final picked = await showGenderSheet(context, current);
    if (picked == null) return;
    _report(await provider.setGender(picked.gender));
  }

  Future<void> addAddress(bool isFirst) async {
    final picked = await MapAddressPickerScreen.open(
      context,
      title: 'Add an address',
      confirmLabel: 'Save this address',
    );
    if (picked == null || !context.mounted) return;
    final label = await showAddressLabelDialog(
      context,
      initial: isFirst ? 'Home' : '',
    );
    if (label == null) return;
    _report(await provider.addAddress(picked, label));
  }

  Future<void> addressActions(SavedAddress address) async {
    final action = await showAddressActionsSheet(context, address);
    if (action == null || !context.mounted) return;
    switch (action) {
      case AddressAction.makeDefault:
        _report(await provider.makeDefault(address));
      case AddressAction.delete:
        final ok = await showProfileConfirm(
          context,
          title: 'Delete this address?',
          message: address.isDefault
              ? 'Your newest other address becomes the default.'
              : 'You can add it again any time.',
          confirmLabel: 'Delete',
        );
        if (ok) _report(await provider.deleteAddress(address));
    }
  }

  void openGroup(RideGroup group) => _push(
    AppRoutes.groupChat,
    arguments: GroupChatArgs(groupId: group.id, name: group.name),
  );

  void openRideGroups() => _push(AppRoutes.rideGroups);

  void openWeb(String title, String url) => Navigator.pushNamed(
    context,
    AppRoutes.webPage,
    arguments: WebPageArgs(title: title, url: url),
  );

  /// Deletes the account on the server, then signs out on this device.
  Future<void> deleteAccount() async {
    if (!await confirmAndDeleteAccount(context)) return;
    await provider.signOut();
    if (!context.mounted) return;
    resetSessionState();
    Navigator.of(
      context,
    ).pushNamedAndRemoveUntil(AppRoutes.phoneNumber, (_) => false);
    showAppSnack(context, 'Your account was deleted.');
  }

  Future<void> signOut() async {
    final ok = await showProfileConfirm(
      context,
      title: 'Log out?',
      message: 'You’ll need your phone number to sign in again.',
      confirmLabel: 'Log out',
    );
    if (!ok) return;
    final error = await provider.signOut();
    if (!context.mounted) return;
    if (error != null) return _report(error);
    resetSessionState();
    Navigator.of(
      context,
    ).pushNamedAndRemoveUntil(AppRoutes.phoneNumber, (_) => false);
  }
}

/// Figma "Row · License": ID review state from `get_my_status`.
class _LicenseRow extends StatelessWidget {
  const _LicenseRow({required this.status, required this.onScan});

  final MyStatus status;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    // The license's own review, not the account's (riders are approved
    // without one).
    final (subtitle, pill, canScan) = switch (status.licenseStatus) {
      OnboardingStatus.approved => ('Verified', 'Verified', false),
      OnboardingStatus.pendingReview => (
        'We’re checking your license',
        'In review',
        false,
      ),
      OnboardingStatus.rejected => (
        status.licenseRejectionReason ?? 'Not accepted · scan it again',
        null,
        true,
      ),
      OnboardingStatus.notStarted => ('Scan it to offer rides', null, true),
    };
    return ProfileRow(
      icon: const AppIcon(ProfileAssets.license, size: 22),
      title: 'Driver’s license',
      subtitle: subtitle,
      trailing: pill == null
          ? null
          : ProfilePill(
              label: pill,
              background: status.isApproved
                  ? AppColors.lime
                  : AppColors.surfaceStrong,
            ),
      onTap: canScan ? onScan : null,
    );
  }
}

/// 22px Material icon in the row tile (for rows without a Figma SVG here).
class _MaterialIcon extends StatelessWidget {
  const _MaterialIcon(this.icon);

  final IconData icon;

  @override
  Widget build(BuildContext context) =>
      Icon(icon, size: 22, color: AppColors.ink);
}
