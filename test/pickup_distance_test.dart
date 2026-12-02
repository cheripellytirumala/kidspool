import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidspool/home/data/models/family_model.dart';
import 'package:kidspool/home/domain/entities/family.dart';
import 'package:kidspool/home/presentation/widgets/family_list_card.dart';

void main() {
  Family parse(Map<String, dynamic> extra) => FamilyModel.fromJson({
    'id': 'p1',
    'firstName': 'Jen',
    'lastInitial': 'P',
    'available': true,
    'kids': [
      {'firstName': 'Mia', 'schoolId': 's1', 'schoolName': 'Lincoln'},
    ],
    'distanceMiles': 0.4,
    ...extra,
  })!;

  test('pickupMiles is read and labelled; home distance moves out', () {
    final f = parse({'pickupMiles': 2.35});
    expect(f.pickupMiles, 2.35);
    expect(f.pickupLabel, '2.4 mi from pickup');
    expect(f.detailLabel, 'Mia · Lincoln');
  });

  test('without a pick-up: home distance as before, no pickup label', () {
    final f = parse({});
    expect(f.pickupMiles, isNull);
    expect(f.pickupLabel, isNull);
    expect(f.detailLabel, 'Mia · Lincoln · 0.4 mi');
  });

  testWidgets('row shows "from pickup" while asking for a ride', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FamilyListCard(
            family: parse({'pickupMiles': 1.0}),
            onTap: () {},
            selectable: true,
          ),
        ),
      ),
    );
    expect(find.text('1.0 mi from pickup'), findsOneWidget);
    expect(find.byIcon(Icons.location_on_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
