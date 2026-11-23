import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:um_ar_admin/data/repositories/kiosk_repository.dart';
import 'package:um_ar_admin/domain/models/kiosk_session_model.dart';
import 'package:um_ar_admin/presentation/screens/kiosk/kiosk_management_screen.dart';
import 'package:um_ar_admin/presentation/screens/users/users_screen.dart';

import 'support/fake_postgrest.dart';

/// Three hours ago, so it is inside the screens' default 7-day range.
final _start = DateTime.now().toUtc().subtract(const Duration(hours: 3));

/// A `kiosk_sessions` row that ran [seconds], with [extra] columns.
Map<String, dynamic> _session(
  String id,
  int seconds, [
  Map<String, dynamic> extra = const {},
]) =>
    {
      'id': id,
      'started_at': _start.toIso8601String(),
      'ended_at':
          _start.add(Duration(seconds: seconds)).toIso8601String(),
      ...extra,
    };

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 25; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
}

Future<void> pumpScreen(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(1800, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: screen)));
  await settle(tester);
}

Future<void> openKioskTab(WidgetTester tester, String tab) async {
  await pumpScreen(tester, const KioskManagementScreen());
  await tester.tap(find.text(tab));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await settle(tester);
}

void main() {
  late FakePostgrest db;

  setUp(() => db = FakePostgrest()..install());
  tearDown(FakePostgrest.uninstall);

  group('KioskSessionModel', () {
    test('reads end_reason and device_code', () {
      final s = KioskSessionModel.fromJson({
        'id': 'k',
        'end_reason': 'stale_restart',
        'device_code': ' abcdef123456 ',
      });
      expect(s.endReason, 'stale_restart');
      expect(s.isStaleRestart, isTrue);
      expect(s.deviceCode, 'abcdef123456');
      expect(s.hasDeviceCodeColumn, isTrue);
    });

    test('missing columns read as null, and say so', () {
      final s = KioskSessionModel.fromJson({'id': 'k'});
      expect(s.endReason, isNull);
      expect(s.isStaleRestart, isFalse);
      expect(s.deviceCode, isNull);
      expect(s.hasDeviceCodeColumn, isFalse);
    });

    test('a null device_code still means the column exists', () {
      final s = KioskSessionModel.fromJson({'id': 'k', 'device_code': null});
      expect(s.deviceCode, isNull);
      expect(s.hasDeviceCodeColumn, isTrue);
    });

    test('only stale_restart is a stale restart', () {
      for (final reason in ['timeout', 'home', 'restart', '']) {
        expect(
            KioskSessionModel.fromJson({'id': 'k', 'end_reason': reason})
                .isStaleRestart,
            isFalse,
            reason: reason);
      }
    });
  });

  group('average session duration', () {
    Future<KioskAnalytics> analytics() => KioskRepository().getSessionAnalytics(
          from: _start.subtract(const Duration(days: 1)),
          to: _start.add(const Duration(days: 1)),
        );

    test('leaves out stale_restart sessions', () async {
      db.tables['kiosk_sessions'] = [
        _session('a', 60, {'end_reason': 'timeout'}),
        _session('b', 120, {'end_reason': 'home'}),
        _session('stale', 36000, {'end_reason': 'stale_restart'}),
        {'id': 'running', 'started_at': _start.toIso8601String()},
      ];
      final a = await analytics();
      expect(a.averageDuration, const Duration(seconds: 90));
      expect(a.sessionsWithDuration, 2);
      expect(a.staleRestarts, 1);
      expect(a.totalSessions, 4, reason: 'still counted as sessions');
    });

    test('works on a table without end_reason', () async {
      db.tables['kiosk_sessions'] = [_session('a', 60), _session('b', 180)];
      final a = await analytics();
      expect(a.averageDuration, const Duration(seconds: 120));
      expect(a.staleRestarts, 0);
    });

    test('is empty when only stale restarts ended', () async {
      db.tables['kiosk_sessions'] = [
        _session('stale', 600, {'end_reason': 'stale_restart'}),
      ];
      final a = await analytics();
      expect(a.averageDuration, isNull);
      expect(a.staleRestarts, 1);
    });

    testWidgets('the card says how many were left out', (tester) async {
      db.tables['kiosk_sessions'] = [
        _session('a', 60, {'end_reason': 'timeout'}),
        _session('stale', 36000, {'end_reason': 'stale_restart'}),
      ];
      await openKioskTab(tester, 'Analytics');
      expect(find.text('1m 0s'), findsOneWidget);
      expect(
          find.text('From 1 ended sessions. 1 closed after a restart left out'),
          findsOneWidget);
    });

    testWidgets('and says nothing extra when none were', (tester) async {
      db.tables['kiosk_sessions'] = [_session('a', 60)];
      await openKioskTab(tester, 'Analytics');
      expect(find.text('From 1 ended sessions'), findsOneWidget);
      expect(find.textContaining('after a restart'), findsNothing);
    });
  });

  group('device_code on kiosk session lists', () {
    void seed({required bool withColumn}) {
      db.tables['kiosk_sessions'] = [
        _session('kiosk-session-1', 60,
            withColumn ? {'device_code': 'tablet-abcdef-1'} : const {}),
        _session('kiosk-session-2', 60,
            withColumn ? {'device_code': null} : const {}),
      ];
    }

    testWidgets('Kiosk Management lists it when the column exists',
        (tester) async {
      seed(withColumn: true);
      await openKioskTab(tester, 'Sessions');
      expect(find.text('Device Code'), findsOneWidget);
      expect(find.text('tablet-a…'), findsOneWidget);
      expect(find.text('—'), findsWidgets, reason: 'the row without one');
    });

    testWidgets('Kiosk Management works without the column', (tester) async {
      seed(withColumn: false);
      await openKioskTab(tester, 'Sessions');
      expect(find.text('Sessions (2)'), findsOneWidget);
      expect(find.text('Device Code'), findsNothing);
    });

    Future<void> pumpUsers(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: UsersScreen())));
      await settle(tester);
    }

    /// The Kiosk Sessions box on the Users screen.
    Finder kioskBox() => find.ancestor(
        of: find.text('Kiosk Sessions (2)'),
        matching: find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'DataTableCard'));

    testWidgets('Users screen lists it when the column exists',
        (tester) async {
      seed(withColumn: true);
      await pumpUsers(tester);
      expect(
          find.descendant(of: kioskBox(), matching: find.text('Device Code')),
          findsOneWidget);
      expect(
          find.descendant(of: kioskBox(), matching: find.text('tablet-a…')),
          findsOneWidget);
    });

    testWidgets('Users screen works without the column', (tester) async {
      seed(withColumn: false);
      await pumpUsers(tester);
      expect(kioskBox(), findsOneWidget);
      expect(
          find.descendant(of: kioskBox(), matching: find.text('Device Code')),
          findsNothing);
    });

    test('the export adds it only when the column exists', () {
      List<List<Object?>> rows(List<Map<String, dynamic>> json) =>
          kioskSessionExportRows(json.map(KioskSessionModel.fromJson).toList());

      final withCode = rows([
        _session('a', 60, {'device_code': 'tablet-abcdef-1'}),
        _session('b', 60, {'device_code': null}),
      ]);
      expect(withCode.first[1], 'Device Code');
      expect(withCode[1][1], 'tablet-a…');
      expect(withCode[2][1], '');

      final without = rows([_session('a', 60)]);
      expect(without.first, isNot(contains('Device Code')));
      expect(without.first, hasLength(8));
      expect(without[1], hasLength(8));
    });
  });
}
