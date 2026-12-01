import 'package:fpdart/fpdart.dart';

import '../../../common/core/error/failures.dart';
import '../entities/ride_tracking.dart';
import '../repositories/ride_tracking_repository.dart';

/// Ride Partner: every rider on the trip of [requestId] (`get_my_trip`), in
/// pick-up order, in one call.
class GetRideTrip {
  const GetRideTrip(this._repository);

  final RideTrackingRepository _repository;

  Future<Either<Failure, List<RideTracking>>> call(String requestId) =>
      _repository.getTrip(requestId);
}
