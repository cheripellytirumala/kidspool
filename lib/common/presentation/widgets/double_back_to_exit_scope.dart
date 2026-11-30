import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_colors.dart';

/// On the dashboard (the first page on the stack), the first Back shows
/// "Press back again to exit"; a second Back within [window] closes the app.
/// With pages below (not the root), Back pops as usual.
class DoubleBackToExitScope extends StatefulWidget {
  const DoubleBackToExitScope({
    super.key,
    required this.child,
    this.window = const Duration(seconds: 2),
  });

  final Widget child;
  final Duration window;

  static const String message = 'Press back again to exit';

  @override
  State<DoubleBackToExitScope> createState() => _DoubleBackToExitScopeState();
}

class _DoubleBackToExitScopeState extends State<DoubleBackToExitScope> {
  DateTime? _lastBack;

  void _onBack() {
    final now = DateTime.now();
    final last = _lastBack;
    if (last != null && now.difference(last) <= widget.window) {
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
      SystemNavigator.pop();
      return;
    }
    _lastBack = now;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text(DoubleBackToExitScope.message),
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.ink,
          duration: widget.window,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final isRoot = ModalRoute.of(context)?.isFirst ?? false;
    return PopScope(
      canPop: !isRoot,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: widget.child,
    );
  }
}
