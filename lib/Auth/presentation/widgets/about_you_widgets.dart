import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../common/presentation/theme/app_assets.dart';
import '../../../common/presentation/theme/app_colors.dart';
import '../../../common/presentation/theme/app_text_styles.dart';
import '../../../common/presentation/widgets/app_icon.dart';

/// Page background behind the About you cards (a soft grey so the white
/// cards and fields stand out).
const Color aboutPageBackground = Color(0xFFF4F5F0);

/// A white card grouping one part of About you: an icon disc, a title, an
/// optional helper line, then [children].
class AboutSection extends StatelessWidget {
  const AboutSection({
    super.key,
    required this.icon,
    required this.title,
    required this.children,
    this.subtitle,
  });

  final Widget icon;
  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
      decoration: BoxDecoration(
        color: AppColors.screen,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0F000000),
            blurRadius: 18,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: AppColors.limeTint,
                  shape: BoxShape.circle,
                ),
                child: icon,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(title, style: AppTextStyles.title),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(subtitle!, style: AppTextStyles.caption),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 14),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// A form field with its label above the box (never inside it, where it
/// reads like a placeholder), a white box with a clear border, an example
/// [hint], and the error under it.
class AboutTextField extends StatelessWidget {
  const AboutTextField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.optional = false,
    this.onChanged,
    this.keyboardType,
    this.textInputAction = TextInputAction.next,
    this.textCapitalization = TextCapitalization.none,
    this.errorText,
    this.leading,
    this.inputFormatters,
    this.autofillHints,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;

  /// Adds a quiet "Optional" next to the label.
  final bool optional;
  final ValueChanged<String>? onChanged;
  final TextInputType? keyboardType;
  final TextInputAction textInputAction;
  final TextCapitalization textCapitalization;
  final String? errorText;
  final Widget? leading;
  final List<TextInputFormatter>? inputFormatters;
  final Iterable<String>? autofillHints;

  static OutlineInputBorder _border(Color color, double width) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: color, width: width),
      );

  @override
  Widget build(BuildContext context) {
    final valueStyle = AppTextStyles.bodyL.copyWith(
      color: AppColors.textPrimary,
      fontWeight: FontWeight.w500,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 6),
          child: Text.rich(
            TextSpan(
              text: label,
              style: AppTextStyles.label.copyWith(
                fontSize: 14,
                color: AppColors.textPrimary,
              ),
              children: [
                if (optional)
                  TextSpan(
                    text: '  Optional',
                    style: AppTextStyles.caption.copyWith(fontSize: 12),
                  ),
              ],
            ),
          ),
        ),
        TextField(
          controller: controller,
          onChanged: onChanged,
          keyboardType: keyboardType,
          textInputAction: textInputAction,
          textCapitalization: textCapitalization,
          inputFormatters: inputFormatters,
          autofillHints: autofillHints,
          style: valueStyle,
          cursorColor: AppColors.ink,
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: AppColors.screen,
            hintText: hint,
            hintStyle: valueStyle.copyWith(
              color: const Color(0xFFA3A3A3),
              fontWeight: FontWeight.w400,
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 16,
            ),
            prefixIcon: leading == null
                ? null
                : Padding(
                    padding: const EdgeInsets.only(left: 14, right: 10),
                    child: leading,
                  ),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 0,
              minHeight: 0,
            ),
            errorText: errorText,
            errorStyle: AppTextStyles.caption.copyWith(
              color: AppColors.danger,
            ),
            errorMaxLines: 2,
            enabledBorder: _border(const Color(0xFFDADADA), 1.2),
            focusedBorder: _border(AppColors.ink, 1.8),
            errorBorder: _border(AppColors.danger, 1.2),
            focusedErrorBorder: _border(AppColors.danger, 1.8),
          ),
        ),
      ],
    );
  }
}

/// Round profile photo at the top of About you, with a lime camera badge.
/// The photo doubles as the selfie checked against the ID.
class AboutPhotoPicker extends StatelessWidget {
  const AboutPhotoPicker({super.key, required this.onTap, this.imagePath});

  final VoidCallback onTap;
  final String? imagePath;

  @override
  Widget build(BuildContext context) {
    final path = imagePath;
    return Semantics(
      button: true,
      label: path == null ? 'Add a photo of yourself' : 'Change your photo',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: Column(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    color: AppColors.limeTint,
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.screen, width: 4),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x14000000),
                        blurRadius: 14,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: path == null
                      ? const Center(
                          child: AppIcon(AppAssets.iconUser, size: 38),
                        )
                      : Image.file(File(path), fit: BoxFit.cover),
                ),
                Positioned(
                  right: -2,
                  bottom: -2,
                  child: Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppColors.lime,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.screen, width: 3),
                    ),
                    child: const AppIcon(AppAssets.iconCamera, size: 16),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              path == null ? 'Add a photo' : 'Change photo',
              style: AppTextStyles.label.copyWith(
                fontSize: 14,
                color: AppColors.textPrimary,
              ),
            ),
            if (path == null)
              Text(
                'Helps families recognise you',
                style: AppTextStyles.caption,
              ),
          ],
        ),
      ),
    );
  }
}
