import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidspool/add_kids/domain/entities/child.dart';
import 'package:kidspool/common/core/network/api_error_messages.dart';
import 'package:kidspool/profile/presentation/widgets/kid_profile_card.dart';
import 'package:kidspool/profile/presentation/widgets/profile_sheets.dart';

/// Deleting members, locations and addresses from Profile.
void main() {
  Future<void> pumpCard(
    WidgetTester tester,
    Child kid,
    VoidCallback onRemove,
  ) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: KidProfileCard(
            kid: kid,
            expanded: true,
            onToggle: () {},
            onEdit: () {},
            onRemove: kid.isSelf ? null : onRemove,
          ),
        ),
      ),
    ),
  );

  testWidgets('a member card has Remove', (tester) async {
    var removed = false;
    await pumpCard(
      tester,
      const Child(id: 'k1', firstName: 'Emma'),
      () => removed = true,
    );
    await tester.tap(find.text('Remove'));
    expect(removed, isTrue);
  });

  testWidgets('"You" has no Remove', (tester) async {
    await pumpCard(
      tester,
      const Child(id: 'me', firstName: 'Sai', isSelf: true),
      () {},
    );
    expect(find.text('Remove'), findsNothing);
    expect(find.text('Edit'), findsNothing);
  });

  testWidgets('location sheet: change or delete', (tester) async {
    LocationAction? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => picked = await showLocationActionsSheet(
              context,
              name: 'Lincoln Elementary',
              detail: 'Emma & Noah',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Lincoln Elementary'), findsOneWidget);
    expect(find.text('Change who goes there'), findsOneWidget);
    await tester.tap(find.text('Delete location'));
    await tester.pumpAndSettle();
    expect(picked, LocationAction.delete);
  });

  test('server refusals read clearly', () {
    expect(
      ApiErrorMessages.forCode('kid_has_active_ride'),
      contains('upcoming ride'),
    );
    expect(ApiErrorMessages.forCode('last_address'), contains('home address'));
    expect(ApiErrorMessages.forCode('cannot_remove_self'), isNotNull);
  });
}
