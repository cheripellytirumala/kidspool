import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidspool/messages/data/models/ride_request_model.dart';
import 'package:kidspool/messages/presentation/widgets/request_route_card.dart';

Map<String, dynamic> _row({bool invited = true}) => {
  'id': 'r1',
  'status': 'open',
  'pickupAt': '2026-12-03T08:00:00Z',
  'parent': {'firstName': 'Peter', 'lastName': 'Henry'},
  'kids': [
    {'firstName': 'Om'},
  ],
  'pickupAddress': invited
      ? {
          'label': 'Home',
          'addressLine1': 'Road Number 36',
          'city': 'Hyderabad',
          'latitude': 17.437,
          'longitude': 78.400,
        }
      : {'city': 'Hyderabad', 'state': 'TS'},
  'dropoff': {
    'label': 'NFC Solutions India',
    'addressLine1': '6 BP Raju Marg',
    'city': 'Hyderabad',
    'latitude': 17.454,
    'longitude': 78.365,
  },
  'yourHome': {'latitude': 17.44, 'longitude': 78.36},
  'distanceFromYouMiles': 3.9,
  'dropoffFromYouMiles': 1.6,
  'tripMiles': 2.6,
};

void main() {
  test('invited: both addresses, points, home and distances', () {
    final r = RideRequestModel.incoming(_row())!;
    final route = r.route!;
    expect(route.pickupAddress, 'Road Number 36, Hyderabad');
    expect(route.pickup!.latitude, 17.437);
    expect(route.dropoffAddress, '6 BP Raju Marg, Hyderabad');
    expect(route.home, isNotNull);
    expect(route.dropoffFromYouMiles, 1.6);
    expect(route.tripMiles, 2.6);
    expect(route.hasMap, isTrue);
  });

  test('not invited: no pickup address or point, so no map', () {
    final route = RideRequestModel.incoming(_row(invited: false))!.route!;
    expect(route.pickupAddress, isNull);
    expect(route.pickup, isNull);
    expect(route.hasMap, isFalse);
  });

  for (final width in const [390.0, 320.0]) {
    testWidgets('card: stops, addresses and distances at ${width.toInt()}', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final r = RideRequestModel.incoming(_row())!;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: RequestRouteCard(
                route: r.route!,
                pickupLabel: r.pickupLabel,
                dropoffLabel: r.destinationName,
                toPickupMiles: r.distanceMiles,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Pickup · Home'), findsOneWidget);
      expect(find.text('Road Number 36, Hyderabad'), findsOneWidget);
      expect(find.text('Drop-off · NFC Solutions India'), findsOneWidget);
      expect(find.text('3.9 mi'), findsOneWidget);
      expect(find.text('2.6 mi'), findsOneWidget);
      expect(find.text('1.6 mi'), findsOneWidget);
      expect(find.text('Open route in Maps'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  test('own request: pickup + school point, trip from distanceMiles', () {
    final r = RideRequestModel.mine({
      'id': 'r9',
      'status': 'open',
      'pickupAt': '2026-12-03T08:00:00Z',
      'pickupAddress': {
        'label': 'Home',
        'addressLine1': 'Road Number 36',
        'city': 'Hyderabad',
        'latitude': 17.437,
        'longitude': 78.400,
      },
      'school': {
        'id': 's1',
        'name': 'Oakridge',
        'addressLine1': 'Gachibowli',
        'city': 'Hyderabad',
        'latitude': 17.44,
        'longitude': 78.35,
      },
      'distanceMiles': 3.1,
    })!;
    final route = r.route!;
    expect(r.destinationName, 'Oakridge');
    expect(route.hasMap, isTrue);
    expect(route.dropoffAddress, 'Gachibowli, Hyderabad');
    expect(route.tripMiles, 3.1);
    expect(route.home, isNull);
    expect(route.dropoffFromYouMiles, isNull);
  });
}
