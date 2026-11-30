import 'package:flutter/material.dart';

import '../../../common/presentation/theme/app_colors.dart';
import '../../../common/presentation/theme/app_dimens.dart';
import '../../../common/presentation/theme/app_text_styles.dart';
import '../../domain/entities/phone_country.dart';

/// The phone field's country switch: the flag and a ▾. Tapping opens a
/// sheet with [countries] (from `public.phone_countries`). [onChanged] null shows
/// it read-only (the frozen field behind the code sheet).
class PhoneCountryButton extends StatelessWidget {
  const PhoneCountryButton({
    super.key,
    required this.country,
    this.countries = const [],
    this.onChanged,
  });

  final PhoneCountry country;

  /// Countries to choose from; with only one there's nothing to pick.
  final List<PhoneCountry> countries;
  final ValueChanged<PhoneCountry>? onChanged;

  Future<void> _pick(BuildContext context) async {
    final picked = await showModalBottomSheet<PhoneCountry>(
      context: context,
      backgroundColor: AppColors.screen,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text('Country', style: AppTextStyles.headingH3),
              ),
              for (final c in countries)
                ListTile(
                  leading: Text(
                    c.flag.isEmpty ? c.iso : c.flag,
                    style: const TextStyle(fontSize: 24),
                  ),
                  title: Text(c.name, style: AppTextStyles.title),
                  trailing: Text(c.dialCode, style: AppTextStyles.caption),
                  selected: c == country,
                  selectedTileColor: AppColors.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppDimens.radiusField),
                  ),
                  onTap: () => Navigator.pop(context, c),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null) onChanged?.call(picked);
  }

  @override
  Widget build(BuildContext context) {
    final interactive = onChanged != null && countries.length > 1;
    return Semantics(
      button: interactive,
      label: 'Country: ${country.name}',
      child: InkWell(
        onTap: interactive ? () => _pick(context) : null,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                country.flag.isEmpty ? country.iso : country.flag,
                style: const TextStyle(fontSize: 22),
              ),
              if (interactive)
                const Icon(
                  Icons.arrow_drop_down,
                  size: 20,
                  color: AppColors.textSecondary,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
