import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidspool/add_kids/domain/entities/child.dart';
import 'package:kidspool/add_kids/presentation/widgets/kid_summary_card.dart';
import 'package:kidspool/ask_ride/domain/entities/ask_ride_kid.dart';

/// The account holder is a member too ("You", `kids.is_self`).
void main() {
  const me = Child(id: 'me', firstName: 'Sai', lastName: 'Kumar', isSelf: true);
  const emma = Child(id: 'emma', firstName: 'Emma', lastName: 'Ray');

  test('"You" is labelled as you; other members by name', () {
    expect(me.displayName, 'You');
    expect(me.fullName, 'Sai Kumar (You)');
    expect(emma.displayName, 'Emma');
    expect(emma.fullName, 'Emma Ray');
  });

  test('ride chips say "You", messages keep the first name', () {
    const kid = AskRideKid(id: 'me', name: 'Sai', isSelf: true);
    expect(kid.label, 'You');
    expect(kid.name, 'Sai');
    expect(const AskRideKid(id: 'e', name: 'Emma').label, 'Emma');
  });

  Future<void> pumpCard(WidgetTester tester, Child child) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: KidSummaryCard(child: child, onEdit: () {}),
      ),
    ),
  );

  testWidgets('"You" card has no Edit and says it comes from the profile', (
    tester,
  ) async {
    await pumpCard(tester, me);
    expect(find.text('Sai Kumar (You)'), findsOneWidget);
    expect(find.text('From your profile'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
  });

  testWidgets('other members keep Edit', (tester) async {
    await pumpCard(tester, emma);
    expect(find.text('Emma Ray'), findsOneWidget);
    expect(find.text('Edit'), findsOneWidget);
  });
}
