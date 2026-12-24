import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sr_tool/features/studio/session_state.dart';
import 'package:sr_tool/main.dart';

void main() {
  testWidgets('The studio starts idle', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: FrameCastApp()));
    expect(find.text('FrameCast'), findsOneWidget);
    expect(find.text('Session · Idle'), findsOneWidget);
  });

  testWidgets('The shell displays the session supplied by Riverpod', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionStateProvider.overrideWithValue(SessionState.editing),
        ],
        child: const FrameCastApp(),
      ),
    );
    expect(find.text('Session · Editing'), findsOneWidget);
  });
}
