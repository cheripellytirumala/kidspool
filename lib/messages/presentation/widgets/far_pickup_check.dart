import 'package:flutter/material.dart';

import '../../../common/core/di/injection_container.dart';
import '../../../common/core/services/location_service.dart';
import '../../core/constants/messages_api_constants.dart';
import '../../domain/repositories/messages_repository.dart';

/// Before a Ride Partner accepts a rider: when the rider's pick-up is more
/// than [MessagesApiConstants.farPickupMiles] from where the driver is now
/// (not on the way), asks "Still want to accept?" with the distance.
///
/// Returns true to go ahead. Without a location or a distance (no
/// permission, offline, server not updated) it doesn't ask.
Future<bool> confirmFarPickup(
  BuildContext context, {
  String? requestId,
  String? askId,
  required String riderName,
}) async {
  if (!sl.isRegistered<LocationService>() ||
      !sl.isRegistered<MessagesRepository>()) {
    return true;
  }
  final double? miles;
  try {
    final here = await sl<LocationService>().currentPoint();
    if (here == null) return true;
    final result = await sl<MessagesRepository>().pickupDistanceFromMe(
      requestId: requestId,
      askId: askId,
      latitude: here.latitude,
      longitude: here.longitude,
    );
    miles = result.getRight().toNullable();
  } catch (_) {
    // Never block an offer on the distance check.
    return true;
  }
  if (miles == null || miles <= MessagesApiConstants.farPickupMiles) {
    return true;
  }
  if (!context.mounted) return false;
  final distance = miles.toStringAsFixed(miles >= 10 ? 0 : 1);
  final accept = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('$riderName is $distance mi away'),
      content: Text(
        '$riderName’s pick-up is $distance miles from where you are now, '
        'so it may not be on your way. Still want to accept?',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Accept'),
        ),
      ],
    ),
  );
  return accept ?? false;
}
