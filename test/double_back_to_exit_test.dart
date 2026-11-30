import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidspool/common/presentation/widgets/double_back_to_exit_scope.dart';

void main() {
  testWidgets('first Back warns, second Back within 2s exits', (tester) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: DoubleBackToExitScope(child: Scaffold(body: Text('Home'))),
      ),
    );

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text(DoubleBackToExitScope.message), findsOneWidget);
    expect(calls.where((c) => c.method == 'SystemNavigator.pop'), isEmpty);

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(calls.where((c) => c.method == 'SystemNavigator.pop'), hasLength(1));
  });

  testWidgets('a slow second Back only warns again', (tester) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: DoubleBackToExitScope(
          window: Duration(milliseconds: 1),
          child: Scaffold(body: Text('Home')),
        ),
      ),
    );
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(calls.where((c) => c.method == 'SystemNavigator.pop'), isEmpty);
  });
}
