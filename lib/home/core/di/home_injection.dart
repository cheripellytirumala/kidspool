import 'package:get_it/get_it.dart';

import '../../domain/entities/upcoming_ride.dart';
import '../../../notifications/core/services/ride_notifications.dart';
import '../../data/data_sources/local/home_local_data_source.dart';
import '../../data/data_sources/remote/home_remote_data_source.dart';
import '../../data/repositories/home_repository_impl.dart';
import '../../domain/repositories/home_repository.dart';
import '../../domain/usecases/get_families_near_me.dart';
import '../../domain/usecases/set_driver_available.dart';
import '../../domain/usecases/get_driver_available.dart';
import '../../domain/repositories/driver_availability_repository.dart';
import '../../data/repositories/driver_availability_repository_impl.dart';
import '../../presentation/providers/driver_availability_provider.dart';
import '../../presentation/providers/families_near_you_provider.dart';
import '../../presentation/providers/home_provider.dart';
import '../../../ask_ride/domain/entities/ride_schedule.dart';
import '../../../ask_ride/presentation/providers/ask_ride_provider.dart';
import '../../../ask_ride/domain/entities/saved_place.dart';
import '../../domain/entities/family.dart';
import '../../domain/entities/ride_summary.dart';
import '../../domain/entities/kid_place.dart';
import '../../../add_kids/data/data_sources/local/kid_activities_store.dart';
import '../../../safety/presentation/blocked_users.dart';
import '../../data/data_sources/remote/ride_invites.dart';

/// Registers everything owned by the Home feature group.
/// Called from `lib/core/di/injection_container.dart`.
void registerHomeDependencies(GetIt sl) {
  // Data sources
  sl
    ..registerLazySingleton<HomeRemoteDataSource>(
      () => HomeRemoteDataSourceImpl(sl()),
    )
    ..registerLazySingleton<HomeLocalDataSource>(
      () => HomeLocalDataSourceImpl(sl()),
    )
    // Repository
    ..registerLazySingleton<HomeRepository>(
      () => HomeRepositoryImpl(remoteDataSource: sl(), localDataSource: sl()),
    )
    // Use cases
    ..registerLazySingleton<GetFamiliesNearMe>(() => GetFamiliesNearMe(sl()))
    // Ride Partner "Available" switch: one per app launch (starts off).
    ..registerLazySingleton<DriverAvailabilityRepository>(
      () => DriverAvailabilityRepositoryImpl(sl()),
    )
    ..registerLazySingleton<SetDriverAvailable>(() => SetDriverAvailable(sl()))
    ..registerLazySingleton<DriverAvailabilityProvider>(
      () => DriverAvailabilityProvider(
        setDriverAvailable: sl(),
        getDriverAvailable: GetDriverAvailable(sl()),
      ),
      dispose: (p) => p.dispose(),
    )
    // Providers
    // Shared across screens (role survives navigation).
    ..registerLazySingleton<HomeProvider>(
      () => HomeProvider(
        repository: sl(),
        account: sl(),
        preferences: sl(),
        getFamiliesNearMe: sl(),
        getMyRideGroups: sl(),
        isBlocked: sl<BlockedUsers>().isBlocked,
        blockChanges: sl<BlockedUsers>(),
        // "You have a ride in 30 min" for booked drives not started yet.
        onDrivesLoaded: (drives) => sl<RideNotifications>().syncDriveReminders([
          for (final d in drives)
            if (d.status == RideStatus.confirmed)
              DriveReminder(
                requestId: d.id,
                pickupAt: d.pickupAt,
                kids: d.kidsLabel,
                destination: d.destinationName,
              ),
        ]),
      ),
    )
    // Per-screen state: fresh for every "Members near you" visit.
    ..registerFactory<FamiliesNearYouProvider>(
      () => FamiliesNearYouProvider(
        getFamiliesNearMe: sl(),
        account: sl(),
        rideSummary: () => _askRideSummary(sl<AskRideProvider>()),
        requestIds: () => sl<AskRideProvider>().createdRequestIds,
        sendRideMessage: sl(),
        inviteToRide: (requestIds, parentIds) =>
            inviteToRideRequest(sl(), requestIds, parentIds),
        createRideGroup: sl(),
        sendGroupMessage: sl(),
        createRide: () => sl<AskRideProvider>().submit(),
        ridePickup: () => _ridePickup(sl<AskRideProvider>()),
        rideMessage: () => sl<AskRideProvider>().chatMessage,
        askInGroup: (groupId) => sl<AskRideProvider>().askInGroup(groupId),
        getMyRideGroups: sl(),
        isBlocked: sl<BlockedUsers>().isBlocked,
        blockChanges: sl<BlockedUsers>(),
        myPlaces: () => [
          for (final a in sl<KidActivitiesStore>().read())
            KidPlace(
              // Same id as the server's `activities[].id`.
              id: 'activity:${a.place.googlePlaceId ?? a.place.id}',
              name: a.place.name,
              kind: KidPlaceKind.activity,
            ),
        ],
      ),
    );
}

/// The ride being asked for on "Ask for a ride", for the select-mode card;
/// `null` when no kid is chosen yet.
RideSummary? _askRideSummary(AskRideProvider askRide) {
  final draft = askRide.draft;
  final kids = [
    for (final kid in askRide.kids)
      if (draft.kidIds.contains(kid.id)) kid,
  ];
  if (kids.isEmpty) return null;
  String short(String? name) => (name ?? '').split(' · ').first.trim();
  final names = kids.map((k) => k.name).toList();
  final childName = names.length == 1
      ? names.first
      : '${names.sublist(0, names.length - 1).join(', ')} & ${names.last}';
  final schedule = [
    switch (draft.schedule) {
      OnceSchedule() => askRide.onceSummary.replaceAll(' | ', ' '),
      CustomSchedule() => askRide.customSummary.replaceAll(' | ', ' '),
      _ => draft.pickupTime?.format() ?? '',
    },
    if (draft.returnTrip && draft.returnTime != null)
      'return ${draft.returnTime!.format()}',
  ].where((p) => p.isNotEmpty).join(' · ');
  return RideSummary(
    childName: childName,
    childPhoto: kids.first.photo,
    from: short(draft.pickup?.name).isEmpty
        ? 'Pick-up'
        : short(draft.pickup?.name),
    to: short(draft.dropOff?.name).isEmpty
        ? 'Drop-off'
        : short(draft.dropOff?.name),
    schedule: schedule,
  );
}

/// The pick-up of the ride being asked for: its coordinates, else the saved
/// home address (the server looks it up); null when not chosen yet.
RidePickup? _ridePickup(AskRideProvider ask) {
  final place = ask.draft.pickup;
  if (place == null) return null;
  if (place.hasCoordinates) {
    return (
      latitude: place.latitude,
      longitude: place.longitude,
      addressId: null,
    );
  }
  final isAddress =
      place.kind == PlaceKind.home &&
      RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(place.id);
  return isAddress
      ? (latitude: null, longitude: null, addressId: place.id)
      : null;
}
