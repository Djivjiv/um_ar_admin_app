import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:um_ar_admin/core/utils/floor_scale.dart';
import 'package:um_ar_admin/data/repositories/floor_plan_repository.dart';
import 'package:um_ar_admin/data/repositories/repository_exception.dart';
import 'package:um_ar_admin/domain/models/indoor_edge_model.dart';
import 'package:um_ar_admin/presentation/screens/floor_plans/floor_plan_editor_screen.dart';

import 'support/fake_postgrest.dart';

void main() {
  group('IndoorEdgeModel real_length_m', () {
    test('round trips through JSON', () {
      final edge = IndoorEdgeModel.fromJson({
        'id': 'e1',
        'from_node': 'a',
        'to_node': 'b',
        'floor_plan_id': 1,
        'weight': 200.0,
        'is_two_way': false,
        'real_length_m': 12.5,
      });
      expect(edge.realLengthM, 12.5);
      expect(edge.hasRealLength, isTrue);
      final json = edge.toJson();
      expect(json['real_length_m'], 12.5);
      expect(IndoorEdgeModel.fromJson(json).realLengthM, 12.5);
    });

    test('reads numeric sent as a string or an int', () {
      expect(
          IndoorEdgeModel.fromJson({'real_length_m': '7.25'}).realLengthM, 7.25);
      expect(IndoorEdgeModel.fromJson({'real_length_m': 8}).realLengthM, 8.0);
    });

    test('missing, null, zero or negative means not measured', () {
      for (final v in [null, 0, -3, 'abc']) {
        final e = IndoorEdgeModel.fromJson({'real_length_m': v});
        expect(e.realLengthM, isNull, reason: '$v');
        expect(e.hasRealLength, isFalse);
      }
      expect(IndoorEdgeModel.fromJson({}).realLengthM, isNull);
    });

    test('toJson leaves the column out when it is null', () {
      const edge = IndoorEdgeModel(fromNode: 'a', toNode: 'b');
      expect(edge.toJson().containsKey('real_length_m'), isFalse);
    });

    test('withRealLength sets and clears it, keeping the rest', () {
      const edge = IndoorEdgeModel(
          id: 'e1', fromNode: 'a', toNode: 'b', weight: 9, isTwoWay: false);
      final set = edge.withRealLength(4);
      expect(set.realLengthM, 4);
      expect(set.id, 'e1');
      expect(set.weight, 9);
      expect(set.isTwoWay, isFalse);
      expect(set.withRealLength(null).realLengthM, isNull);
    });
  });

  group('validateRealLength', () {
    test('empty is allowed', () {
      expect(validateRealLength(null), isNull);
      expect(validateRealLength(''), isNull);
      expect(validateRealLength('   '), isNull);
    });

    test('rejects 0, negatives and non-numbers', () {
      expect(validateRealLength('0'), 'Enter a length greater than 0');
      expect(validateRealLength('-2'), 'Enter a length greater than 0');
      expect(validateRealLength('abc'), isNotNull);
      expect(validateRealLength('Infinity'), isNotNull);
    });

    test('accepts positive numbers', () {
      expect(validateRealLength('0.4'), isNull);
      expect(validateRealLength(' 12 '), isNull);
    });

    test('parseRealLength gives null for empty and the value otherwise', () {
      expect(parseRealLength(''), isNull);
      expect(parseRealLength(' 3.5 '), 3.5);
      expect(parseRealLength('0'), isNull);
    });
  });

  group('realLengthWarning', () {
    test('quiet within 25%', () {
      expect(realLengthWarning(12.5, 10), isNull);
      expect(realLengthWarning(7.5, 10), isNull);
    });

    test('warns past 25% either way', () {
      expect(realLengthWarning(12.6, 10), contains('26% longer'));
      expect(realLengthWarning(5, 10), contains('50% shorter'));
    });

    test('quiet with no real or no map length', () {
      expect(realLengthWarning(null, 10), isNull);
      expect(realLengthWarning(10, null), isNull);
      expect(realLengthWarning(10, 0), isNull);
    });
  });

  group('edgeLengthMeters', () {
    test('uses the real length when set', () {
      const e = IndoorEdgeModel(fromNode: 'a', toNode: 'b', realLengthM: 7);
      expect(edgeLengthMeters(e, 200, 0.05), 7);
    });

    test('falls back to pixels times the scale', () {
      const e = IndoorEdgeModel(fromNode: 'a', toNode: 'b');
      expect(edgeLengthMeters(e, 200, 0.05), closeTo(10, 1e-9));
    });
  });

  group('updateIndoorEdgeRealLength', () {
    late FakePostgrest db;

    setUp(() {
      db = FakePostgrest()..install();
      db.tables['indoor_edges'] = [
        {'id': 'e1', 'from_node': 'a', 'to_node': 'b', 'weight': 100.0},
      ];
    });
    tearDown(FakePostgrest.uninstall);

    test('writes and clears only real_length_m', () async {
      await FloorPlanRepository().updateIndoorEdgeRealLength('e1', 8.5);
      expect(db.tables['indoor_edges']!.single['real_length_m'], 8.5);
      expect(db.tables['indoor_edges']!.single['weight'], 100.0);
      await FloorPlanRepository().updateIndoorEdgeRealLength('e1', null);
      expect(db.tables['indoor_edges']!.single['real_length_m'], isNull);
    });

    test('a blocked write is an error', () async {
      db.rlsBlockedWrites.add('indoor_edges');
      await expectLater(
        FloorPlanRepository().updateIndoorEdgeRealLength('e1', 3),
        throwsA(isA<RepositoryException>()),
      );
    });
  });

  test('db/indoor_edge_real_length.sql is idempotent with the check', () {
    final sql = File('db/indoor_edge_real_length.sql').readAsStringSync();
    expect(sql, contains('add column if not exists real_length_m numeric'));
    expect(sql, contains('check (real_length_m is null or real_length_m > 0)'));
  });

  group('the editor', () {
    late FakePostgrest db;

    // a-b 200 px (10 m), a-c 400 px (20 m), b-c ~447 px (~22.4 m).
    setUp(() {
      db = FakePostgrest()..install();
      db.tables['building_floors'] = [
        {'id': 1, 'image_url': 'plan.png', 'meters_per_pixel': 0.05},
      ];
      db.tables['indoor_nodes'] = [
        {'id': 'a', 'floor_plan_id': 1, 'x': 100.0, 'y': 100.0, 'name': 'A'},
        {'id': 'b', 'floor_plan_id': 1, 'x': 300.0, 'y': 100.0, 'name': 'B'},
        {'id': 'c', 'floor_plan_id': 1, 'x': 100.0, 'y': 500.0, 'name': 'C'},
      ];
      db.tables['indoor_edges'] = [
        {'id': 'e1', 'floor_plan_id': 1, 'from_node': 'a', 'to_node': 'b',
          'weight': 200.0, 'is_two_way': true},
        {'id': 'e2', 'floor_plan_id': 1, 'from_node': 'a', 'to_node': 'c',
          'weight': 400.0, 'is_two_way': true},
        {'id': 'e3', 'floor_plan_id': 1, 'from_node': 'b', 'to_node': 'c',
          'weight': 447.0, 'is_two_way': true},
      ];
    });
    tearDown(FakePostgrest.uninstall);

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 25; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }
    }

    Future<void> pumpEditor(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1600, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: FloorPlanEditorScreen(
              floorPlanId: 1, testImageSize: Size(900, 700)),
        ),
      ));
      await settle(tester);
    }

    Map<String, dynamic> edgeRow(String id) =>
        db.tables['indoor_edges']!.firstWhere((e) => e['id'] == id);

    Future<void> openEdge(WidgetTester tester, String title) async {
      await tester.tap(find.text('Edges'));
      await tester.pump();
      await tester.tap(find.descendant(
          of: find.widgetWithText(ListTile, title),
          matching: find.byTooltip('Edit real length')));
      await settle(tester);
    }

    Finder realLengthField() => find.byKey(const Key('edge_real_length'));

    Future<void> tapSave(WidgetTester tester) async {
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(ElevatedButton, 'Save')));
      await settle(tester);
    }

    testWidgets('edit shows the map length, warns past 25% and saves',
        (tester) async {
      await pumpEditor(tester);
      await openEdge(tester, 'a  →  b');
      expect(find.text('Edit edge'), findsOneWidget);
      // 0.05 m/px is the uncalibrated default, so the hint is an estimate.
      expect(find.textContaining('Map length: ~10.0 m (scale not calibrated)'),
          findsOneWidget);

      await tester.enterText(realLengthField(), '12');
      await tester.pump();
      expect(find.byKey(const Key('edge_real_length_warning')), findsNothing);

      await tester.enterText(realLengthField(), '15');
      await tester.pump();
      expect(find.byKey(const Key('edge_real_length_warning')), findsOneWidget);

      await tapSave(tester);
      await settle(tester);
      expect(edgeRow('e1')['real_length_m'], 15);
      expect(find.text('Measured'), findsOneWidget);
    });

    testWidgets('0 is refused and nothing is saved', (tester) async {
      await pumpEditor(tester);
      await openEdge(tester, 'a  →  b');
      await tester.enterText(realLengthField(), '0');
      await tapSave(tester);
      await settle(tester);
      expect(find.text('Enter a length greater than 0'), findsOneWidget);
      expect(edgeRow('e1').containsKey('real_length_m'), isFalse);
    });

    testWidgets('emptying the field clears the real length', (tester) async {
      edgeRow('e1')['real_length_m'] = 9.0;
      await pumpEditor(tester);
      await openEdge(tester, 'a  →  b');
      expect(find.text('Measured'), findsOneWidget, reason: 'list behind');
      expect(tester.widget<TextField>(find.descendant(
              of: realLengthField(), matching: find.byType(TextField)))
          .controller!
          .text, '9');
      await tester.enterText(realLengthField(), '');
      await tapSave(tester);
      await settle(tester);
      expect(edgeRow('e1')['real_length_m'], isNull);
      expect(find.text('Measured'), findsNothing);
    });

    Future<void> findRoute(WidgetTester tester) async {
      await tester.tap(find.text('Test Route'));
      await tester.pump();
      // "To" starts on Room/Facility; switch it to Node.
      await tester.tap(find.text('Node').last);
      await tester.pump();
      await tester.tap(find.byType(DropdownButton<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('a · A').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButton<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('c · C').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Find Route'));
      await tester.pump();
    }

    testWidgets('Test Route without real lengths uses map lengths',
        (tester) async {
      await pumpEditor(tester);
      await findRoute(tester);
      expect(find.text('Distance: 20.0 m'), findsOneWidget);
      expect(find.text('Waypoints: 2 nodes'), findsOneWidget);
      expect(find.text('Map lengths at 0.05 m/px'), findsOneWidget);
    });

    testWidgets('Test Route uses a real length on the direct edge',
        (tester) async {
      edgeRow('e2')['real_length_m'] = 15.0;
      await pumpEditor(tester);
      await findRoute(tester);
      expect(find.text('Distance: 15.0 m'), findsOneWidget);
      expect(find.text('1 of 1 edges measured; no map lengths used'),
          findsOneWidget);
    });

    testWidgets('a long real length makes Test Route go around',
        (tester) async {
      edgeRow('e2')['real_length_m'] = 50.0;
      await pumpEditor(tester);
      await findRoute(tester);
      // a-b 10 m + b-c ~22.4 m, both from the map.
      expect(find.text('Distance: 32.4 m'), findsOneWidget);
      expect(find.text('Waypoints: 3 nodes'), findsOneWidget);
    });
  });
}
