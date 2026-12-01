import '../../../ask_ride/presentation/providers/ask_ride_provider.dart';
import '../../../common/core/router/open_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../common/core/di/injection_container.dart';
import '../../../common/core/router/app_routes.dart';
import '../../../common/presentation/theme/app_colors.dart';
import '../../../common/presentation/theme/app_dimens.dart';
import '../../../common/presentation/theme/app_text_styles.dart';
import '../../../common/presentation/widgets/app_button.dart';
import '../../../common/presentation/widgets/app_loader.dart';
import '../../../common/presentation/widgets/app_snack.dart';
import '../../../messages/domain/entities/ride_group.dart';
import '../../../messages/presentation/widgets/group_chat_widgets.dart'
    show GroupAvatar;
import '../../../messages/presentation/widgets/group_name_dialog.dart';
import '../../core/constants/home_assets.dart';
import '../../core/constants/home_text_styles.dart';
import '../../domain/entities/family.dart';
import '../../domain/entities/kid_place.dart';
import '../providers/families_near_you_provider.dart';
import '../widgets/circle_icon_button.dart';
import '../widgets/family_list_card.dart';
import '../widgets/home_pill_chip.dart';
import '../widgets/ride_summary_card.dart';
import '../widgets/select_box.dart';
import '../widgets/send_message_sheet.dart';
import '../../../safety/domain/safety_entities.dart';
import '../../../safety/presentation/widgets/report_block_sheet.dart';
import '../../../common/presentation/theme/app_system_ui.dart';

/// F14 · Families near you.
///
/// * Browse (Figma 1018:11305): place switch + family list. Tapping a family
///   opens the "Send Message" sheet for that family only.
/// * After asking for a ride ([selectArgument]): ride summary and the
///   user's chats on top; tapping a family sends them the request.
/// * Picking a group ([groupArgument], from Ride groups): "Select All",
///   checkable rows, Cancel / "Start a group" (1–7 families) names a ride
///   group and opens its chat. The only mode with checkboxes.
///
/// Families come from `get_families_near_me`; the place switch has one chip
/// per school in the results. Pull to refresh.
class FamiliesNearYouScreen extends StatelessWidget {
  const FamiliesNearYouScreen({super.key, this.startInSelectMode});

  /// Overrides the route argument when set.
  final bool? startInSelectMode;

  static const String selectArgument = 'select';
  static const String groupArgument = 'group';

  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.settingsOf(context)?.arguments;
    final select =
        startInSelectMode ?? (args == selectArgument || args == true);
    final pickGroup = args == groupArgument;

    return ChangeNotifierProvider<FamiliesNearYouProvider>(
      create: (_) {
        final provider = sl<FamiliesNearYouProvider>();
        if (pickGroup) {
          provider.startPickingGroup();
        } else if (select) {
          provider.startInSelectMode();
        }
        Future.microtask(provider.load);
        return provider;
      },
      child: const _FamiliesView(),
    );
  }
}

class _FamiliesView extends StatelessWidget {
  const _FamiliesView();

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<FamiliesNearYouProvider>();
    final picking = provider.isPickingGroup;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppSystemUi.dark,
      child: Scaffold(
        backgroundColor: AppColors.screen,
        body: AppLoadingOverlay(
          isLoading: provider.isLoading || provider.isCreatingGroup,
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: CircleIconButton(
                    asset: HomeAssets.iconArrowLeft,
                    tooltip: 'Back',
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: provider.load,
                    color: AppColors.ink,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      children: [
                        Text(
                          'Families near you',
                          style: AppTextStyles.displayL,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          picking
                              ? 'Pick the families for your group'
                              : 'Going to the same places as your members',
                          style: HomeTextStyles.bodyM,
                        ),
                        const SizedBox(height: 12),
                        if (picking && provider.families.isNotEmpty) ...[
                          const _PlaceSwitch(),
                          const SizedBox(height: 12),
                          _SelectAllRow(
                            checked: provider.allVisibleSelected,
                            onTap: provider.toggleAllVisible,
                          ),
                        ] else if (provider.startedInSelectMode) ...[
                          if (provider.ride case final ride?)
                            RideSummaryCard(
                              ride: ride,
                              onEdit: () => _editRide(context, provider),
                            ),
                          // Already chatting: send the ride straight there.
                          if (provider.groups.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'SEND TO A CHAT YOU HAVE',
                                    style: HomeTextStyles.labelM.copyWith(
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                                if (provider.hiddenGroupCount > 0)
                                  _ExpandGroupsButton(
                                    expanded: provider.groupsExpanded,
                                    hidden: provider.hiddenGroupCount,
                                    onTap: provider.toggleGroups,
                                  ),
                              ],
                            ),
                            for (final g in provider.visibleGroups) ...[
                              const SizedBox(height: 8),
                              _GroupSendRow(
                                group: g,
                                sending: provider.sendingToGroupId == g.id,
                                onSend: () =>
                                    _sendRideToGroup(context, provider, g),
                              ),
                            ],
                            const SizedBox(height: 16),
                            Text(
                              'OR SAY HI TO A FAMILY',
                              style: HomeTextStyles.labelM.copyWith(
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                          if (provider.families.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            // F14: All and each school / activity.
                            const _PlaceSwitch(),
                          ],
                        ] else if (provider.families.isNotEmpty)
                          const _PlaceSwitch(),
                        if (provider.emptyMessage case final message?) ...[
                          const SizedBox(height: 12),
                          _EmptyCard(
                            message: message,
                            actionLabel:
                                provider.emptyState ==
                                    FamiliesEmptyState.noSchool
                                ? 'Add your members’ place'
                                : null,
                            onAction: () => Navigator.pushNamed(
                              context,
                              AppRoutes.whereKidsGo,
                            ).then((_) => provider.load()),
                          ),
                        ],
                        if (provider.placeEmptyMessage case final message?) ...[
                          const SizedBox(height: 12),
                          Text(
                            message,
                            style: HomeTextStyles.labelM.copyWith(
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                        for (final family in provider.visibleFamilies) ...[
                          const SizedBox(height: 12),
                          // Long-press: report or block this parent.
                          GestureDetector(
                            onLongPress: () => showSafetyActions(
                              context,
                              SafetyTarget(
                                userId: family.id,
                                name: family.parentName,
                                initials: family.initials,
                                context: ReportContext.family,
                              ),
                            ),
                            child: FamilyListCard(
                              family: family,
                              selectable: picking,
                              selected: picking && provider.isSelected(family),
                              onTap: () => picking
                                  ? provider.toggle(family)
                                  : _sayHi(context, provider, family),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (picking)
                  _GroupActions(
                    onCancel: () => Navigator.of(context).maybePop(),
                    onStartGroup: provider.canStartGroup
                        ? () => _startGroup(context, provider)
                        : null,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Tapping a family: the Send Message sheet, for that family only.
  void _sayHi(
    BuildContext context,
    FamiliesNearYouProvider provider,
    Family family,
  ) {
    provider.selectOnly(family);
    SendMessageSheet.show(
      context,
      provider: provider,
      title: 'Say hi to ${family.parentName}',
      onSend: () => _send(context, provider),
    );
  }

  /// "Send ride" on a chat the parent already has: posts the ride card
  /// there and opens it (Back → Messages).
  Future<void> _sendRideToGroup(
    BuildContext context,
    FamiliesNearYouProvider provider,
    RideGroup group,
  ) async {
    final error = await provider.sendRideToGroup(group);
    if (!context.mounted) return;
    if (error != null) return showAppSnack(context, error);
    _openGroup(context, provider, group.id, group.name);
  }

  /// Names the group, creates it with the selected parents and opens its
  /// chat.
  Future<void> _startGroup(
    BuildContext context,
    FamiliesNearYouProvider provider,
  ) async {
    final count = provider.selectedCount;
    final name = await showGroupNameDialog(
      context,
      title: 'Start a group',
      message: count == 1
          ? 'You and 1 family will share a group chat.'
          : 'You and $count families will share a group chat.',
      confirm: 'Start group',
      initial: provider.suggestedGroupName,
    );
    if (name == null || !context.mounted) return;
    final (groupId, error) = await provider.startGroupWithRide(name);
    if (!context.mounted) return;
    if (groupId == null) {
      if (error != null) showAppSnack(context, error);
      return;
    }
    if (provider.isPickingGroup) {
      // Back from the new chat returns to Ride groups.
      Navigator.of(context).pushReplacementNamed(
        AppRoutes.groupChat,
        arguments: GroupChatArgs(groupId: groupId, name: name),
      );
      return;
    }
    if (!provider.startedInSelectMode) provider.cancelSelection();
    _openGroup(context, provider, groupId, name);
  }

  /// After asking for a ride, the chat opens over the Messages tab (Back →
  /// Messages); browsing families, it just opens on top.
  void _openGroup(
    BuildContext context,
    FamiliesNearYouProvider provider,
    String groupId,
    String name,
  ) {
    final args = GroupChatArgs(groupId: groupId, name: name);
    final navigator = Navigator.of(context);
    if (provider.startedInSelectMode) {
      // The ask-for-a-ride flow ends here: start the next one fresh.
      sl<AskRideProvider>().reset();
      openChatOverMessages(navigator, AppRoutes.groupChat, arguments: args);
    } else {
      navigator.pushNamed(AppRoutes.groupChat, arguments: args);
    }
  }

  void _editRide(BuildContext context, FamiliesNearYouProvider provider) {
    if (provider.startedInSelectMode) {
      Navigator.of(context).maybePop();
    } else {
      Navigator.pushNamed(context, AppRoutes.askRide);
    }
  }

  /// Delivers the picked / typed message, then opens F20 "Message sent".
  Future<void> _send(
    BuildContext context,
    FamiliesNearYouProvider provider,
  ) async {
    final navigator = Navigator.of(context);
    // No ride request yet: the Hi starts a group with these families.
    if (provider.saysHiInGroup) {
      final (groupId, name, error) = await provider.sayHiInGroup();
      if (!context.mounted) return;
      navigator.pop(); // close the sheet
      if (groupId == null) {
        if (error != null) showAppSnack(context, error);
        return;
      }
      if (error != null) showAppSnack(context, error);
      if (!provider.startedInSelectMode) provider.cancelSelection();
      _openGroup(context, provider, groupId, name);
      return;
    }
    final (sent, error) = await provider.sendMessage();
    if (!context.mounted) return;
    if (error != null) {
      navigator.pop(); // close the sheet so the snack is visible
      return showAppSnack(context, error);
    }
    if (sent == 0) return; // already sending
    navigator.pop(); // close the sheet
    if (provider.startedInSelectMode) {
      // The Hi and the ride are in the chat(s): open the chat (one parent)
      // or Messages (several), with Messages underneath.
      final to = provider.deliveredTo;
      final requestId = provider.rideRequestId;
      sl<AskRideProvider>().reset();
      if (to.length == 1 && requestId != null) {
        final family = provider.familyById(to.single);
        openChatOverMessages(
          navigator,
          AppRoutes.rideChat,
          arguments: RideChatArgs(
            requestId: requestId,
            driverId: to.single,
            iAmDriver: false,
            otherName: family?.parentName,
            otherInitials: family?.initials,
          ),
        );
      } else {
        goToMessages(navigator);
      }
      return;
    }
    // F20 reads the number of parents messaged from the route arguments.
    navigator.pushNamed(AppRoutes.messageSent, arguments: sent);
  }
}

class _PlaceSwitch extends StatelessWidget {
  const _PlaceSwitch();

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<FamiliesNearYouProvider>();
    return _ChipScroller(
      children: [
        HomePillChip.place(
          label: 'All · ${provider.totalCount}',
          selected: provider.placeId == null,
          onTap: () => provider.selectPlace(null),
        ),
        if (provider.availableCount > 0)
          HomePillChip.place(
            label: 'Available now · ${provider.availableCount}',
            selected:
                provider.placeId == FamiliesNearYouProvider.availableChipId,
            onTap: () =>
                provider.selectPlace(FamiliesNearYouProvider.availableChipId),
          ),
        for (final place in provider.places)
          HomePillChip.place(
            label: '${place.name} · ${provider.countFor(place)}',
            icon: switch (place.kind) {
              KidPlaceKind.school => HomeAssets.iconSchool,
              KidPlaceKind.activity => HomeAssets.iconMusic,
            },
            selected: provider.placeId == place.id,
            onTap: () => provider.selectPlace(place.id),
          ),
      ],
    );
  }
}

/// Empty / error state: a surface card with the reason and, when the user
/// can fix it, a button.
class _EmptyCard extends StatelessWidget {
  const _EmptyCard({
    required this.message,
    required this.onAction,
    this.actionLabel,
  });

  final String message;
  final String? actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final label = actionLabel;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppDimens.radiusRow),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(message, style: HomeTextStyles.bodyM),
          if (label != null) ...[
            const SizedBox(height: 12),
            AppButton(label: label, onPressed: onAction),
          ],
        ],
      ),
    );
  }
}

/// Horizontally scrolling chip row that bleeds to the screen edge.
class _ChipScroller extends StatelessWidget {
  const _ChipScroller({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(
        children: [
          for (final (i, chip) in children.indexed) ...[
            if (i > 0) const SizedBox(width: 6),
            chip,
          ],
        ],
      ),
    );
  }
}

class _SelectAllRow extends StatelessWidget {
  const _SelectAllRow({required this.checked, required this.onTap});

  final bool checked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      checked: checked,
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Row(
          children: [
            SelectBox(checked: checked),
            const SizedBox(width: 10),
            Text('Select All', style: HomeTextStyles.selectAll),
          ],
        ),
      ),
    );
  }
}

/// Picking a group: Cancel / "Start a group" (disabled until 1–7 families
/// are ticked).
class _GroupActions extends StatelessWidget {
  const _GroupActions({required this.onCancel, this.onStartGroup});

  final VoidCallback onCancel;
  final VoidCallback? onStartGroup;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: _PillAction(
              color: AppColors.surface,
              onTap: onCancel,
              child: Text('Cancel', style: AppTextStyles.label),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Semantics(
              button: true,
              label: 'Start a group',
              excludeSemantics: true,
              child: _PillAction(
                color: AppColors.lime,
                onTap: onStartGroup,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.groups_outlined,
                      size: 22,
                      color: AppColors.ink,
                    ),
                    const SizedBox(width: 10),
                    Text('Start a group', style: HomeTextStyles.buttonL),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 48px pill button used in the F14 action bar.
class _PillAction extends StatelessWidget {
  const _PillAction({
    required this.color,
    required this.onTap,
    required this.child,
  });

  final Color color;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 150),
      opacity: onTap == null ? 0.4 : 1,
      child: Material(
        color: color,
        borderRadius: BorderRadius.circular(AppDimens.radiusPill),
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: SizedBox(
            height: 48,
            child: Center(
              child: FittedBox(fit: BoxFit.scaleDown, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// A ride group the parent is already in, with "Send ride".
class _GroupSendRow extends StatelessWidget {
  const _GroupSendRow({
    required this.group,
    required this.sending,
    required this.onSend,
  });

  final RideGroup group;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppDimens.radiusRow),
      ),
      child: Row(
        children: [
          const GroupAvatar(size: 44),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  group.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HomeTextStyles.labelL,
                ),
                Text(group.membersLabel, style: HomeTextStyles.bodyM),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: sending ? null : onSend,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.ink,
              foregroundColor: AppColors.lime,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 16),
            ),
            child: sending
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    'Send ride',
                    style: HomeTextStyles.labelM.copyWith(
                      color: AppColors.lime,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Arrow pill next to "Send to a chat you have": shows the other groups
/// ("3 more" + down arrow) or folds them back ("Less" + up arrow).
class _ExpandGroupsButton extends StatelessWidget {
  const _ExpandGroupsButton({
    required this.expanded,
    required this.hidden,
    required this.onTap,
  });

  final bool expanded;
  final int hidden;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      expanded: expanded,
      label: expanded ? 'Show fewer chats' : 'Show $hidden more chats',
      excludeSemantics: true,
      child: Material(
        color: AppColors.surface,
        shape: const StadiumBorder(),
        child: InkWell(
          key: const ValueKey('expand-groups'),
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 2,
              children: [
                Text(
                  expanded ? 'Less' : '$hidden more',
                  style: HomeTextStyles.labelM,
                ),
                AnimatedRotation(
                  turns: expanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    color: AppColors.ink,
                    size: 22,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
