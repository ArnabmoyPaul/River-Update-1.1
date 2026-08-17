import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:cmms_river/app.dart';
import 'package:cmms_river/config/routes.dart';
import 'package:cmms_river/data/local/database/app_database.dart';
import 'package:cmms_river/presentation/report_draft.dart';
import 'package:cmms_river/services/auth_service.dart';

import 'auth_service_test.dart' show FakeTokenStore;

/// Pump until [condition] holds — needed because DAO calls are real async
/// (FFI isolate), which pumpAndSettle alone doesn't wait for.
Future<void> pumpUntil(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 40; i++) {
    if (condition()) return;
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 25)); // advance animations
  }
  fail('Timed out waiting for condition');
}

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    AppDatabase.overridePath = inMemoryDatabasePath;

    // The wizard writes AuthService.instance.userId into the local draft —
    // simulate an already-logged-in app the same way main.dart's
    // AuthService.instance.load() does, without a real network call.
    final store = FakeTokenStore();
    await store.write('access_token', 'test-access');
    await store.write('refresh_token', 'test-refresh');
    await store.write(
        'profile',
        jsonEncode({
          'user_id': 'mis.river',
          'full_name': 'Arnob Moy Paul',
          'role_code': 'FIELD_SUPERVISOR',
          'permissions': ['REPORT_CREATE', 'FEED_VIEW'],
          'force_password_change': false,
          'has_pin': true,
        }));
    AuthService.instance = AuthService(storage: store);
    await AuthService.instance.load();
  });

  setUp(() {
    ReportDraft.instance.reset();
    return AppDatabase.instance.close();
  });

  testWidgets('wizard: pick a shelter, then navigate to the end',
      (tester) async {
    await tester.pumpWidget(const CmmsRiverApp(initialRoute: Routes.home));
    expect(find.text('CMMS RIVER'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Send Reports'), 200,
        scrollable: find.byType(Scrollable));
    await tester.tap(find.text('Send Reports'));
    await tester.pumpAndSettle();
    expect(find.text('Enter Shelter Code'), findsOneWidget);

    // >> is disabled until a shelter is selected.
    final nextButton = find.widgetWithIcon(FilledButton, Icons.arrow_forward);
    expect(tester.widget<FilledButton>(nextButton).enabled, isFalse);

    // Open the picker, filter, select.
    await tester.tap(find.byType(InputDecorator));
    await tester.pump();
    await pumpUntil(
        tester, () => tester.any(find.text('GOP-002'))); // unfiltered list
    await tester.enterText(find.byType(TextField), 'FEP');
    await pumpUntil(
        tester,
        () =>
            tester.any(find.text('FEP292')) &&
            !tester.any(find.text('GOP-002'))); // filter applied
    await tester.pumpAndSettle(); // finish the sheet entrance animation
    await tester.tap(find.text('FEP292'));
    await tester.pumpAndSettle();

    expect(find.text('FEP292'), findsOneWidget); // shown in the field
    expect(tester.widget<FilledButton>(nextButton).enabled, isTrue);
    expect(ReportDraft.instance.shelterCode, 'FEP292');

    Future<void> next() async {
      await tester.tap(find.byIcon(Icons.arrow_forward));
      await tester.pumpAndSettle();
    }

    // TasksPage shows a spinner while the cubit loads, so pumpAndSettle
    // would spin forever — pump until the list arrives instead.
    await tester.tap(find.byIcon(Icons.arrow_forward));
    await pumpUntil(
        tester, () => tester.any(find.text('Preparation of Building Works')));
    await tester.pumpAndSettle();
    expect(find.text('Major & Sub Tasks'), findsOneWidget);
    expect(tester.widget<FilledButton>(nextButton).enabled, isFalse);

    // Pick a major task; its sub-task dialog gates the selection.
    await tester.tap(find.text('Preparation of Building Works'));
    await pumpUntil(
        tester, () => tester.any(find.text('Existing Site Scenario.')));

    // OK stays disabled until at least 2 sub-tasks are checked.
    final okButton = find.widgetWithText(TextButton, 'OK');
    expect(tester.widget<TextButton>(okButton).enabled, isFalse);
    await tester.tap(find.text('Existing Site Scenario.'));
    await tester.pump();
    expect(find.text('1 selected'), findsOneWidget);
    expect(tester.widget<TextButton>(okButton).enabled, isFalse);
    await tester.tap(find.text('Site of Proposed Flood Shelter.'));
    await tester.pump();
    expect(tester.widget<TextButton>(okButton).enabled, isTrue);
    await tester.tap(okButton);
    await tester.pumpAndSettle();

    // Picked sub-tasks show as removable chips; draft is written by >>.
    expect(find.byType(InputChip), findsNWidgets(2));
    expect(tester.widget<FilledButton>(nextButton).enabled, isTrue);

    await next();
    expect(ReportDraft.instance.majorTaskId, 1);
    expect(ReportDraft.instance.subTaskIds, hasLength(2));
    expect(find.text('Task Related Comments'), findsWidgets);
    expect(find.text('0/250'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Rain delayed casting');
    await tester.pump();
    expect(find.text('20/250'), findsOneWidget);
    expect(ReportDraft.instance.comments, 'Rain delayed casting');

    await next();
    expect(find.text('Upload Photos'), findsOneWidget);

    // The add-image source sheet offers Camera and Gallery.
    await tester.tap(find.text('Add Images'));
    await tester.pumpAndSettle();
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Gallery'), findsOneWidget);
    await tester.tapAt(const Offset(400, 50)); // dismiss via barrier
    await tester.pumpAndSettle();

    // >> on photos persists the draft and lands on the sync queue.
    await tester.tap(find.byIcon(Icons.arrow_forward));
    await pumpUntil(
        tester,
        () =>
            tester.any(find.text('Send Reports to Server')) &&
            tester.any(find.text('FEP292')));
    expect(find.text('Preparation of Building Works'), findsOneWidget);
    expect(find.text('Send'), findsOneWidget);
    expect(find.text('Send All'), findsOneWidget);
    expect(find.text('No pending reports'), findsNothing);
    expect(ReportDraft.instance.shelterCode, isNull); // draft reset

    // Back leads straight home (wizard stack was cleared).
    await tester.pumpAndSettle(); // finish the route transition
    await tester.tap(find.widgetWithIcon(OutlinedButton, Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('CMMS RIVER'), findsOneWidget);
  });
}
