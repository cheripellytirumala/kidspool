import 'package:flutter/material.dart';

import '../../../common/presentation/widgets/app_button.dart';
import '../../domain/entities/ask_ride_kid.dart';
import '../../domain/entities/saved_place.dart';
import 'ask_ride_sheet.dart';
import 'ask_ride_text_styles.dart';

/// "Add Lincoln Elementary?" — a saved place picked as the drop-off isn't
/// one of the riders' places yet (e.g. "You", or a member added without
/// one). Adding it here saves going to Profile › Locations. Pops `true` to
/// add it, `false` / `null` to leave it.
class AddPlaceSheet extends StatelessWidget {
  const AddPlaceSheet({super.key, required this.place, required this.riders});

  final SavedPlace place;
  final List<AskRideKid> riders;

  /// "you", "Emma", "you and Emma".
  String get _who => riders.map((k) => k.isSelf ? 'you' : k.name).join(' and ');

  @override
  Widget build(BuildContext context) {
    return AskRideSheet(
      title: 'Add ${place.name}?',
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          AppButton(
            label: 'Add and drop off here',
            onPressed: () => Navigator.of(context).pop(true),
          ),
          AppButton(
            label: 'Not now',
            variant: AppButtonVariant.outline,
            onPressed: () => Navigator.of(context).pop(false),
          ),
        ],
      ),
      children: [
        Text(
          '${place.name} isn’t saved as a place for $_who yet. Add it so the '
          'ride can go there. You can change it later in Profile.',
          style: AskRideTextStyles.fieldCaption,
        ),
      ],
    );
  }
}
