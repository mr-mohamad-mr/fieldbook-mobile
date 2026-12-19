import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

/// Material's accessibility guidelines, checked on every main screen: touch
/// targets of at least 48x48 dp (Android) and 44x44 pt (iOS), and a label on
/// everything that can be tapped.
Future<void> expectAccessibleScreen(WidgetTester tester) async {
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
}

Future<TestEnv> openSeeded(WidgetTester tester) async {
  final env = TestEnv();
  env.seedBasics();
  env.seedJobToday();
  await tester.pumpWidget(env.app());
  await tester.pumpAndSettle();
  return env;
}

void main() {
  group('guidelines', () {
    testWidgets('calendar with a job', (tester) async {
      final handle = tester.ensureSemantics();
      await openSeeded(tester);
      await expectAccessibleScreen(tester);
      handle.dispose();
    });

    testWidgets('empty calendar', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(TestEnv().app());
      await tester.pumpAndSettle();
      await expectAccessibleScreen(tester);
      handle.dispose();
    });

    testWidgets('customers list and customer detail', (tester) async {
      final handle = tester.ensureSemantics();
      await openSeeded(tester);
      await tester.tap(find.text('Customers'));
      await tester.pumpAndSettle();
      await expectAccessibleScreen(tester);
      await tester.tap(find.text('Ann Lee'));
      await tester.pumpAndSettle();
      await expectAccessibleScreen(tester);
      handle.dispose();
    });

    testWidgets('services list', (tester) async {
      final handle = tester.ensureSemantics();
      await openSeeded(tester);
      await tester.tap(find.text('Services'));
      await tester.pumpAndSettle();
      await expectAccessibleScreen(tester);
      handle.dispose();
    });

    testWidgets('sign-in screen', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(loginApp(TestEnv(token: null)));
      await tester.pumpAndSettle();
      await expectAccessibleScreen(tester);
      handle.dispose();
    });
  });

  group('screen reader labels', () {
    testWidgets('icon-only buttons say what they do', (tester) async {
      await openSeeded(tester);
      expect(find.byTooltip('Previous day'), findsOneWidget);
      expect(find.byTooltip('Next day'), findsOneWidget);
      expect(find.byTooltip('Today'), findsOneWidget);
      await tester.tap(find.text('Customers'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ann Lee'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Edit customer'), findsOneWidget);
      expect(find.byTooltip('Delete customer'), findsOneWidget);
    });

    testWidgets('a job reads its time span as one phrase', (tester) async {
      final handle = tester.ensureSemantics();
      await openSeeded(tester);
      expect(find.bySemanticsLabel(RegExp('09:00 to 10:30')), findsWidgets);
      handle.dispose();
    });

    testWidgets('the date button says it picks a day', (tester) async {
      final handle = tester.ensureSemantics();
      await openSeeded(tester);
      expect(find.bySemanticsLabel(RegExp(r', choose a day$')), findsOneWidget);
      handle.dispose();
    });

    testWidgets('sync banner is a button and a live region', (tester) async {
      final handle = tester.ensureSemantics();
      await openSeeded(tester);
      expect(
        tester.getSemantics(
          find.byKey(const ValueKey('sync-banner-semantics')),
        ),
        containsSemantics(
          isButton: true,
          isLiveRegion: true,
          hint: 'Sync now',
          hasTapAction: true,
        ),
      );
      handle.dispose();
    });

    testWidgets('offline sync state is spoken, not only shown in orange', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final env = TestEnv()..api.offline = true;
      await tester.pumpWidget(env.app());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sync-banner')));
      await tester.pumpAndSettle();
      final node = tester.getSemantics(
        find.byKey(const ValueKey('sync-banner-semantics')),
      );
      expect(node.label, startsWith('Offline.'));
      handle.dispose();
    });

    testWidgets('empty-state illustrations are hidden from screen readers', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(TestEnv().app());
      await tester.pumpAndSettle();
      expect(
        find.ancestor(
          of: find.byIcon(Icons.event_available),
          matching: find.byType(ExcludeSemantics),
        ),
        findsWidgets,
      );
      expect(find.bySemanticsLabel('Nothing booked'), findsOneWidget);
      handle.dispose();
    });
  });

  group('alternatives to gestures', () {
    testWidgets('a service can be deleted without swiping', (tester) async {
      final handle = tester.ensureSemantics();
      final env = await openSeeded(tester);
      await tester.tap(find.text('Services'));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('service-actions-s1'));
      final semantics = tester.widget<Semantics>(row);
      final actions = semantics.properties.customSemanticsActions!;
      expect(actions.keys.map((a) => a.label), ['Delete Deep clean']);
      // The action is exposed to assistive technology on the row's node.
      final node = tester.getSemantics(row);
      expect(
        node.getSemanticsData().customSemanticsActionIds,
        contains(CustomSemanticsAction.getIdentifier(actions.keys.single)),
      );
      actions.values.single();
      await tester.pumpAndSettle();
      expect(env.db.service('s1'), isNull);
      expect(find.text('Deep clean'), findsNothing);
      handle.dispose();
    });
  });
}
