import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_colors.dart';
import '../theme/app_dimens.dart';
import '../theme/app_text_styles.dart';

/// Rounded field with a small caption label above the value
/// (Figma "Input · Name", "Input · Phone"). White with a light border;
/// a 2px ink border while focused, as in the S03 phone field.
class AppLabeledField extends StatefulWidget {
  const AppLabeledField({
    super.key,
    required this.label,
    this.controller,
    this.hint,
    this.leading,
    this.trailing,
    this.keyboardType,
    this.textInputAction,
    this.onChanged,
    this.autofocus = false,
    this.large = false,
    this.readOnly = false,
    this.inputFormatters,
    this.errorText,
    this.textCapitalization = TextCapitalization.none,
  });

  final String label;
  final TextEditingController? controller;
  final String? hint;
  final Widget? leading;
  final Widget? trailing;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final bool autofocus;
  final bool readOnly;

  /// Uses Heading/H3 (20px) for the value, as on the phone-number screen.
  final bool large;
  final List<TextInputFormatter>? inputFormatters;

  /// Shown in red under the field (and as a red border) when set.
  final String? errorText;
  final TextCapitalization textCapitalization;

  @override
  State<AppLabeledField> createState() => _AppLabeledFieldState();
}

class _AppLabeledFieldState extends State<AppLabeledField> {
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final valueStyle = widget.large
        ? AppTextStyles.headingH3
        : AppTextStyles.title;
    final focused = _focusNode.hasFocus;

    final error = widget.errorText;
    final field = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _focusNode.requestFocus,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        // The border eats into the padding so the field never changes size.
        padding: EdgeInsets.symmetric(
          horizontal: focused ? 12 : 12.5,
          vertical: focused ? 8 : 8.5,
        ),
        // White field with a light outline (no grey fill); ink while
        // focused, red on error.
        decoration: BoxDecoration(
          color: AppColors.screen,
          borderRadius: BorderRadius.circular(AppDimens.radiusField),
          border: focused
              ? Border.all(color: AppColors.ink, width: 2)
              : Border.all(
                  color: error != null
                      ? AppColors.danger
                      : AppColors.surfaceStrong,
                  width: 1.5,
                ),
        ),
        child: Row(
          children: [
            if (widget.leading != null) ...[
              widget.leading!,
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(widget.label, style: AppTextStyles.caption),
                  TextField(
                    controller: widget.controller,
                    focusNode: _focusNode,
                    autofocus: widget.autofocus,
                    readOnly: widget.readOnly,
                    onChanged: widget.onChanged,
                    keyboardType: widget.keyboardType,
                    textInputAction: widget.textInputAction,
                    inputFormatters: widget.inputFormatters,
                    textCapitalization: widget.textCapitalization,
                    style: valueStyle,
                    decoration: InputDecoration(
                      isCollapsed: true,
                      border: InputBorder.none,
                      hintText: widget.hint,
                      // Regular weight so an example never looks typed in.
                      hintStyle: valueStyle.copyWith(
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (widget.trailing != null) ...[
              const SizedBox(width: 12),
              widget.trailing!,
            ],
          ],
        ),
      ),
    );
    if (error == null) return field;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        field,
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
          child: Text(
            error,
            style: AppTextStyles.caption.copyWith(color: AppColors.danger),
          ),
        ),
      ],
    );
  }
}
