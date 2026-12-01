import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../ask_ride/presentation/screens/ask_ride_details_screen.dart'
    show AskRideArgs;
import '../../../common/core/di/injection_container.dart';
import '../../../common/core/router/app_routes.dart';
import '../../../common/presentation/state/view_state.dart';
import '../../../common/presentation/theme/app_colors.dart';
import '../../../common/presentation/widgets/app_loader.dart';
import '../../../common/presentation/widgets/app_snack.dart';
import '../../core/constants/messages_api_constants.dart';
import '../../core/constants/messages_styles.dart';
import '../../core/utils/messages_format.dart';
import '../../domain/usecases/leave_ride_group.dart';
import '../providers/group_chat_provider.dart';
import '../providers/group_info_provider.dart';
import '../widgets/far_pickup_check.dart';
import '../widgets/group_info_widgets.dart';
import '../widgets/chat_widgets.dart';
import '../../domain/entities/ride_ask.dart';
import '../../domain/entities/ride_group.dart';
import '../widgets/group_chat_widgets.dart';
import '../widgets/messages_common.dart';
import '../../../safety/domain/safety_entities.dart';
import '../../../safety/presentation/blocked_users.dart';
import '../../../safety/presentation/widgets/report_block_sheet.dart';

/// A ride group's chat. Reads [GroupChatArgs] from the route.
///
/// Pops with `true` when the user left the group from its info screen.
class GroupChatScreen extends StatelessWidget {
  const GroupChatScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.settingsOf(context)?.arguments;
    return ChangeNotifierProvider<GroupChatProvider>(
      create: (_) =>
          sl<GroupChatProvider>()..open(args is GroupChatArgs ? args : null),
      child: const _GroupChatView(),
    );
  }
}

class _GroupChatView extends StatefulWidget {
  const _GroupChatView();

  @override
  State<_GroupChatView> createState() => _GroupChatViewState();
}

class _GroupChatViewState extends State<_GroupChatView>
    with WidgetsBindingObserver {
  final _controller = TextEditingController();
  late final GroupChatProvider _provider = context.read<GroupChatProvider>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _provider.startPolling();
    _blocked.addListener(_onBlockedChanged);
  }

  /// People the user blocked: their messages are hidden.
  final BlockedUsers _blocked = sl<BlockedUsers>();
  void _onBlockedChanged() => setState(() {});

  /// Long-press on someone else's message: report it, or block them.
  void _messageActions(GroupMessage m) {
    final sender = m.sender;
    if (sender == null || m.isSystem) return;
    showSafetyActions(
      context,
      SafetyTarget(
        userId: sender.id,
        name: sender.firstName,
        initials: sender.initials,
        context: ReportContext.groupChat,
        contextId: _provider.args?.groupId,
        messageId: m.id,
        messageText: m.body,
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _provider
        ..startPolling()
        ..refreshMessages();
    } else {
      _provider.stopPolling();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _blocked.removeListener(_onBlockedChanged);
    _provider.stopPolling();
    _controller.dispose();
    super.dispose();
  }

  /// Opens the group info; polling pauses while it covers the thread.
  Future<void> _openInfo() async {
    final args = _provider.args;
    if (args == null) return;
    _provider.stopPolling();
    final left = await Navigator.of(context).pushNamed(
      AppRoutes.groupInfo,
      arguments: GroupChatArgs(groupId: args.groupId, name: _provider.title),
    );
    if (!mounted) return;
    if (left == true) {
      Navigator.of(context).pop(true);
      return;
    }
    _provider.startPolling();
    await Future.wait([_provider.loadGroup(), _provider.refreshMessages()]);
  }

  /// "+ Ride": shares one of the user's open ride requests in the group;
  /// with none, opens Ask for a ride and offers to share the new one.
  Future<void> _addRide() async {
    if (_busyAddingRide) return;
    _busyAddingRide = true;
    try {
      // Never leave the tap without a response: a slow or failed load
      // goes straight to asking for a new ride.
      final rides = await _provider.myOpenRides().timeout(
        const Duration(seconds: 6),
        onTimeout: () => const [],
      );
      if (!mounted) return;
      if (rides.isEmpty) return _askForRide();
      const shown = 6;
      final picked = await showChatActionsSheet(context, [
        for (final r in rides.take(shown))
          ChatAction(
            label: 'Share: ${GroupChatProvider.rideSummary(r)}',
            icon: Icons.directions_car_rounded,
          ),
        const ChatAction(label: 'Ask for a new ride', icon: Icons.add_rounded),
      ]);
      if (!mounted || picked == null) return;
      final count = rides.length < shown ? rides.length : shown;
      if (picked == count) return _askForRide();
      final error = await _provider.shareRide(rides[picked]);
      if (!mounted) return;
      showAppSnack(context, error ?? 'Ride shared with the group.');
    } finally {
      _busyAddingRide = false;
    }
  }

  bool _busyAddingRide = false;

  /// "I can help" on a ride card (first come, first served).
  /// The offer then waits for [parentName] to accept.
  Future<void> _help(
    GroupChatProvider provider,
    RideAsk ask,
    String? parentName,
  ) async {
    final go = await confirmFarPickup(
      context,
      askId: ask.id,
      riderName: parentName ?? 'This member',
    );
    if (!go || !mounted) return;
    final (:error, :taken) = await provider.help(ask);
    if (!mounted) return;
    if (taken) {
      // The card was stale: another parent got there first.
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('This ride is already taken'),
          content: const Text(
            'Another member offered to drive it first. Thanks for helping!',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    showAppSnack(
      context,
      error ??
          'Offer sent — waiting for ${parentName ?? 'them'} to '
              'accept. We’ll let you know.',
    );
  }

  /// Ask for a ride, then back here with it posted as a card: the request
  /// is created when a driver taps "I can help".
  Future<void> _askForRide() async {
    final groupId = _provider.groupId;
    if (groupId == null) {
      showAppSnack(
        context,
        'This chat is still loading. Try “+ Ride” again in a moment.',
      );
      return;
    }
    _provider.stopPolling();
    final posted = await Navigator.of(
      context,
    ).pushNamed(AppRoutes.askRide, arguments: AskRideArgs(groupId: groupId));
    if (!mounted) return;
    _provider.startPolling();
    await _provider.refreshMessages();
    if (posted == true && mounted) {
      showAppSnack(context, 'Ride posted. A member can tap “I can help”.');
    }
  }

  /// "Add members": the same picker as Group info → Add parents (parents
  /// from the members' places, up to the group's size), right from the
  /// chat.
  Future<void> _addMembers() async {
    final args = _provider.args;
    if (args == null) return;
    final info = sl<GroupInfoProvider>();
    await info.open(
      GroupChatArgs(groupId: args.groupId, name: _provider.title),
    );
    if (!mounted) return info.dispose();
    final group = info.group;
    if (group == null) {
      showAppSnack(
        context,
        info.errorMessage ?? 'We couldn’t load this group. Try again.',
      );
      return info.dispose();
    }
    if (group.isFull) {
      showAppSnack(
        context,
        'Groups can have up to ${group.maxMembers} families.',
      );
      return info.dispose();
    }
    final ids = await AddParentsSheet.show(context, provider: info);
    if (ids == null || ids.isEmpty || !mounted) return info.dispose();
    final (added, error) = await info.addMembers(ids);
    info.dispose();
    if (!mounted) return;
    showAppSnack(
      context,
      error ?? (added == 1 ? '1 member added.' : '$added members added.'),
    );
    await Future.wait([_provider.loadGroup(), _provider.refreshMessages()]);
  }

  /// ⋮: add members, group info, or leave the group.
  Future<void> _more() async {
    final picked = await showChatActionsSheet(context, const [
      ChatAction(label: 'Add members', icon: Icons.person_add_alt_1_rounded),
      ChatAction(label: 'Group info', icon: Icons.info_outline_rounded),
      ChatAction(
        label: 'Leave group',
        icon: Icons.logout_rounded,
        destructive: true,
      ),
    ]);
    if (!mounted || picked == null) return;
    if (picked == 0) return _addMembers();
    if (picked == 1) return _openInfo();
    await _leave();
  }

  /// Leaves the group on the server: its messages stop and it disappears
  /// from Messages, Profile and Home.
  Future<void> _leave() async {
    final args = _provider.args;
    if (args == null) return;
    final name = _provider.title;
    final ok = await confirmMessagesAction(
      context,
      title: 'Leave $name?',
      message:
          'You’ll stop getting this group’s messages. A member can add you '
          'back later.',
      confirm: 'Leave group',
    );
    if (!ok || !mounted) return;
    _provider.stopPolling();
    final result = await sl<LeaveRideGroup>()(args.groupId);
    if (!mounted) return;
    final error = result.getLeft().toNullable()?.message;
    if (error != null) {
      _provider.startPolling();
      return showAppSnack(context, error);
    }
    showAppSnack(context, 'You left $name.');
    Navigator.of(context).pop(true);
  }

  Future<void> _send() async {
    final text = _controller.text;
    if (text.trim().isEmpty) return;
    final error = await _provider.send(text);
    if (!mounted) return;
    if (error == null) {
      _controller.clear();
    } else {
      showAppSnack(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<GroupChatProvider>();
    if (!provider.hasGroup) {
      return const MessagesStateScreen(
        title: 'No group to show',
        message: 'We couldn’t find this group. Open it from Messages.',
      );
    }
    if (provider.unavailable) {
      return const MessagesStateScreen(
        title: 'Ride groups',
        message: MessagesApiConstants.groupsMissingMessage,
      );
    }
    if (provider.group == null && provider.groupStatus.isFailure) {
      return MessagesStateScreen(
        title: 'We couldn’t open this group',
        message: provider.groupError ?? 'Please try again.',
        onRetry: provider.loadGroup,
      );
    }
    final items = _items(provider);
    return Scaffold(
      backgroundColor: AppColors.screen,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            GroupChatHeader(
              title: provider.title,
              subtitle: provider.subtitle,
              onInfo: _openInfo,
              onAdd: _addMembers,
              onMore: _more,
            ),
            Expanded(
              child: ColoredBox(
                color: MessagesStyles.threadBackground,
                child: ListView.separated(
                  reverse: true,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  // Reversed so the newest message sits above the composer.
                  itemBuilder: (_, i) => items[items.length - 1 - i],
                ),
              ),
            ),
            // Way out for members, right above the message box. The admin
            // doesn't get it (shown once the members are loaded).
            if (provider.group case final group? when !group.iAmOwner)
              LeaveGroupBar(onLeave: _leave),
            ChatComposer(
              controller: _controller,
              enabled: true,
              sending: provider.sending,
              onSend: _send,
              onAddRide: _addRide,
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _items(GroupChatProvider provider) {
    final items = <Widget>[const SafetyTip()];
    if (provider.messagesStatus.isLoading && provider.messages.isEmpty) {
      items.add(const Center(child: AppLoader(size: 48)));
    }
    if (provider.messagesStatus.isFailure) {
      items.add(
        Center(
          child: TextButton(
            onPressed: provider.refreshMessages,
            child: Text(
              '${provider.messagesError ?? 'We couldn’t load the messages.'}'
              ' Tap to retry.',
              textAlign: TextAlign.center,
              style: MessagesStyles.labelS,
            ),
          ),
        ),
      );
    }
    DateTime? lastDay;
    for (final m in provider.messages) {
      // Someone else took this ride: it's gone for everyone else.
      if (provider.isHidden(m)) continue;
      // Blocked people's messages aren't shown.
      if (_blocked.isBlocked(m.sender?.id)) continue;
      if (lastDay == null || !MessagesFormat.sameDay(lastDay, m.createdAt)) {
        items.add(ChatPill(MessagesFormat.dayLabel(m.createdAt)));
        lastDay = m.createdAt;
      }
      final mine = provider.isMine(m);
      final ask = provider.askFor(m);
      items.add(
        ask == null
            ? GestureDetector(
                onLongPress: mine ? null : () => _messageActions(m),
                child: GroupMessageView(message: m, mine: mine),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GroupMessageView(message: m, mine: mine),
                  RideAskFooter(
                    ask: ask,
                    mine: mine,
                    busy: provider.helpingId == ask.id,
                    onHelp: () => _help(provider, ask, m.sender?.firstName),
                    onTrack: ask.requestIds.isEmpty
                        ? null
                        : () => Navigator.of(context).pushNamed(
                            AppRoutes.liveTracking,
                            arguments: RideArgs(ask.requestIds.first),
                          ),
                  ),
                ],
              ),
      );
    }
    if (provider.messagesStatus.isSuccess &&
        !provider.messages.any((m) => !m.isSystem)) {
      items.add(const ChatPill('Say hi to the group', system: true));
    }
    return items;
  }
}
