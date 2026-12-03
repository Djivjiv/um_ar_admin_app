import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:um_ar_admin/core/utils/pillar_nodes.dart';
import 'package:um_ar_admin/data/repositories/floor_plan_repository.dart';
import 'package:um_ar_admin/domain/models/indoor_node_model.dart';
import 'package:um_ar_admin/presentation/screens/floor_plans/floor_distance_panel.dart';
import 'package:um_ar_admin/presentation/screens/floor_plans/floor_plan_editor_screen.dart';

import 'support/fake_postgrest.dart';

IndoorNodeModel node(String id, {String? label, String? name, bool nav = true}) =>
    IndoorNodeModel(id: id, label: label, name: name, isNavigable: nav);

void main() {
  group('pillar helpers', () {
    test('the first pillar on a floor is P1', () {
      expect(nextPillarName(const []), 'Pillar P1');
      expect(nextPillarName([node('a', label: 'pathway', name: 'Pillar P9')]),
          'Pillar P1', reason: 'only pillars count');
    });

    test('the next number follows the highest, gaps and case aside', () {
      expect(
          nextPillarName([
            node('p1', label: kPillarLabel, name: 'Pillar P1'),
            node('p3', label: kPillarLabel, name: 'pillar p3'),
            node('px', label: kPillarLabel, name: 'North column'),
          ]),
          'Pillar P4');
    });

    test('the map tag is short', () {
      expect(pillarMarkerText(node('p', label: kPillarLabel, name: 'Pillar P12')),
          'P12');
      expect(pillarMarkerText(node('p', label: kPillarLabel, name: 'Col 4')),
          'Col 4');
      expect(pillarMarkerText(node('p7', label: kPillarLabel)), 'p7');
    });

    test('a pillar is never a route node, even marked navigable', () {
      expect(isRouteNode(node('a', label: 'pathway')), isTrue);
      expect(isRouteNode(node('p', label: kPillarLabel)), isFalse);
      expect(isRouteNode(node('p', label: kPillarLabel, nav: false)), isFalse);
      expect(isRouteNode(node('i', label: 'room', nav: false)), isFalse);
    });
  });

  group('floor graph stats', () {
    late FakePostgrest db;
    setUp(() {
      db = FakePostgrest()..install();
      db.tables['indoor_nodes'] = [
        {'id': 'a', 'floor_plan_id': 1, 'label': 'pathway', 'is_navigable': true},
        {'id': 'b', 'floor_plan_id': 1, 'label': 'pathway', 'is_navigable': true},
        // No edges. One is even marked navigable by mistake.
        {'id': 'p1', 'floor_plan_id': 1, 'label': 'pillar', 'is_navigable': false},
        {'id': 'p2', 'floor_plan_id': 1, 'label': 'pillar', 'is_navigable': true},
      ];
      db.tables['indoor_edges'] = [
        {'id': 'e1', 'floor_plan_id': 1, 'from_node': 'a', 'to_node': 'b'},
      ];
    });
    tearDown(FakePostgrest.uninstall);

    test('pillars with no edges are not unconnected', () async {
      final stats = (await FloorPlanRepository().getGraphStats())[1]!;
      expect(stats.nodeCount, 4);
      expect(stats.navigableCount, 2);
      expect(stats.disconnectedCount, 0);
      expect(stats.status, RoutingStatus.ready);
    });
  });

  group('the editor', () {
    late FakePostgrest db;

    // a-b 200 px, b-c ~447 px, a-c 400 px. Pillar p1 sits halfway between a
    // and c; pillar p2 is well away from everything.
    setUp(() {
      db = FakePostgrest()..install();
      db.generatedIds.add('floor_plan_distances');
      db.tables['building_floors'] = [
        {'id': 1, 'image_url': 'plan.png', 'meters_per_pixel': 0.05,
          'floor_number': 2},
      ];
      db.tables['indoor_nodes'] = [
        {'id': 'a', 'floor_plan_id': 1, 'x': 100.0, 'y': 100.0, 'name': 'A',
          'label': 'pathway'},
        {'id': 'b', 'floor_plan_id': 1, 'x': 300.0, 'y': 100.0, 'name': 'B',
          'label': 'pathway'},
        {'id': 'c', 'floor_plan_id': 1, 'x': 100.0, 'y': 500.0, 'name': 'C',
          'label': 'pathway'},
        {'id': 'p1', 'floor_plan_id': 1, 'x': 100.0, 'y': 300.0,
          'name': 'Pillar P1', 'label': 'pillar', 'is_navigable': false},
        {'id': 'p2', 'floor_plan_id': 1, 'x': 600.0, 'y': 300.0,
          'name': 'Pillar P2', 'label': 'pillar', 'is_navigable': false},
      ];
      db.tables['indoor_edges'] = [
        {'id': 'e1', 'floor_plan_id': 1, 'from_node': 'a', 'to_node': 'b',
          'weight': 200.0, 'is_two_way': true},
        {'id': 'e2', 'floor_plan_id': 1, 'from_node': 'b', 'to_node': 'c',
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

    Offset onPlan(WidgetTester tester, double x, double y) =>
        tester.getTopLeft(find.byType(InteractiveViewer)) + Offset(x, y);

    Future<void> tapPlan(WidgetTester tester, double x, double y) async {
      await tester.tapAt(onPlan(tester, x, y));
      await settle(tester);
    }

    Future<void> tapButton(WidgetTester tester, String label) async {
      await tester.tap(find.widgetWithText(ElevatedButton, label));
      await settle(tester);
    }

    testWidgets('pillars are drawn as squares, apart from path dots',
        (tester) async {
      await pumpEditor(tester);
      expect(find.byKey(const ValueKey('pillar-marker-p1')), findsOneWidget);
      expect(find.byKey(const ValueKey('pillar-marker-p2')), findsOneWidget);
      expect(find.text('P1'), findsOneWidget);
      expect(find.text('Pillar (scale reference)'), findsOneWidget);
    });

    testWidgets('a new pillar gets the next name and is saved with no edges',
        (tester) async {
      await pumpEditor(tester);
      await tapButton(tester, 'Add Node');
      await tapPlan(tester, 700, 600);
      expect(find.text('New node'), findsOneWidget);

      await tester.tap(find.byKey(const Key('node_label')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(kPillarLabel).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(kPillarLabel).last);
      await tester.pumpAndSettle();

      final name = tester.widget<TextField>(
          find.widgetWithText(TextField, 'Node Name'));
      expect(name.controller!.text, 'Pillar P3');
      expect(find.byKey(const Key('pillar_note')), findsOneWidget);
      expect(find.text('Navigable (used in pathfinding)'), findsNothing);
      expect(find.text('Room Number'), findsNothing);

      await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(ElevatedButton, 'Save')));
      await settle(tester);

      final saved = db.tables['indoor_nodes']!
          .firstWhere((n) => n['name'] == 'Pillar P3');
      expect(saved['label'], 'pillar');
      expect(saved['is_navigable'], false);
      expect(saved['is_entrance'], false);
      expect(saved['x'], 700);
      expect(saved['y'], 600);
      expect(saved['floor'], 2, reason: 'the floor plan is floor 2');
      expect(db.requestCount('GET building_floors'), 1,
          reason: 'the editor passes the floor it loaded; no extra lookup');
      expect(db.tables['indoor_edges'], hasLength(2), reason: 'no edge added');
      expect(find.byKey(ValueKey('pillar-marker-${saved['id']}')),
          findsOneWidget);
    });

    testWidgets('Add Edge does not take a pillar as either end',
        (tester) async {
      await pumpEditor(tester);
      await tester.tap(find.text('Edges'));
      await tester.pump();
      await tapButton(tester, 'Add Edge');

      await tapPlan(tester, 600, 300); // pillar first
      expect(find.text(kPillarEdgeMessage), findsOneWidget);
      expect(find.text('Tap FROM node then tap TO node on the floor plan'),
          findsOneWidget, reason: 'still waiting for a FROM node');

      await tapPlan(tester, 300, 100); // b
      await tapPlan(tester, 600, 300); // pillar second
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Now tap the TO node'), findsOneWidget);
      expect(db.tables['indoor_edges'], hasLength(2));
    });

    testWidgets('Test Route neither offers nor goes through a pillar',
        (tester) async {
      // Bad data: p1 marked navigable with edges making a 20 m shortcut.
      final p1 = db.tables['indoor_nodes']!.firstWhere((n) => n['id'] == 'p1');
      p1['is_navigable'] = true;
      db.tables['indoor_edges']!.addAll([
        {'id': 'e3', 'floor_plan_id': 1, 'from_node': 'a', 'to_node': 'p1',
          'weight': 200.0, 'is_two_way': true},
        {'id': 'e4', 'floor_plan_id': 1, 'from_node': 'p1', 'to_node': 'c',
          'weight': 200.0, 'is_two_way': true},
      ]);
      await pumpEditor(tester);
      await tester.tap(find.text('Test Route'));
      await tester.pump();
      await tester.tap(find.text('Node').last);
      await tester.pump();

      await tester.tap(find.byType(DropdownButton<String>).first);
      await tester.pumpAndSettle();
      expect(find.text('p1 · Pillar P1'), findsNothing);
      expect(find.text('p2 · Pillar P2'), findsNothing);
      await tester.tap(find.text('a · A').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButton<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('c · C').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Find Route'));
      await tester.pump();

      // a-b 10 m + b-c ~22.4 m, not the 20 m through the pillar.
      expect(find.text('Distance: 32.4 m'), findsOneWidget);
      expect(find.text('Waypoints: 3 nodes'), findsOneWidget);
    });

    testWidgets('a pillar can be measured in Add distance and is named',
        (tester) async {
      await pumpEditor(tester);
      await tapButton(tester, 'Add distance');
      await tapPlan(tester, 600, 300); // p2
      await tapPlan(tester, 100, 300); // p1, 500 px away
      expect(find.text('Pillar P2 ↔ Pillar P1'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField), '25');
      await tester.tap(find.descendant(
          of: find.byType(MeasurementDialog), matching: find.text('Save')));
      await settle(tester);

      final saved = db.tables['floor_plan_distances']!.single;
      expect(saved['node_a_id'], 'p2');
      expect(saved['node_b_id'], 'p1');
      expect(saved['real_meters'], 25);

      await tapButton(tester, 'Check distance');
      expect(
          find.descendant(
              of: find.byType(FloorDistancePanel),
              matching: find.text('Pillar P2 ↔ Pillar P1')),
          findsOneWidget);
    });
  });
}
