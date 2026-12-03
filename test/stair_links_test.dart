import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:um_ar_admin/core/utils/stair_links.dart';
import 'package:um_ar_admin/data/repositories/floor_plan_repository.dart';
import 'package:um_ar_admin/data/repositories/repository_exception.dart';
import 'package:um_ar_admin/domain/models/floor_plan_model.dart';
import 'package:um_ar_admin/domain/models/indoor_node_model.dart';
import 'package:um_ar_admin/presentation/screens/floor_plans/floor_plan_editor_screen.dart';

import 'support/fake_postgrest.dart';

IndoorNodeModel stairs(
  String id,
  int planId, {
  String? dir,
  String? link,
  String? group,
  String? name,
  String label = kStairsLabel,
}) =>
    IndoorNodeModel(
      id: id,
      floorPlanId: planId,
      label: label,
      name: name,
      stairDirection: dir,
      stairLinkNodeId: link,
      stairGroup: group,
    );

Map<String, dynamic> row(IndoorNodeModel n) => {
      ...n.toJson(),
      'stair_link_node_id': n.stairLinkNodeId,
      'stair_direction': n.stairDirection,
    };

// Building 1: floor plans 10 (floor 1), 20 (floor 2), 40 (floor 4: no 3).
const plans = [
  FloorPlanModel(id: 10, buildingId: 1, floorNumber: 1),
  FloorPlanModel(id: 20, buildingId: 1, floorNumber: 2),
  FloorPlanModel(id: 40, buildingId: 1, floorNumber: 4),
];

void main() {
  group('stairLinkCandidates', () {
    List<String> ids(String dir, int floor, List<IndoorNodeModel> nodes) => [
          for (final n in stairLinkCandidates(
            nodeId: 'me',
            direction: dir,
            floorNumber: floor,
            buildingPlans: plans,
            buildingNodes: nodes,
          ))
            n.id,
        ];

    test('Up lists free Down stairs on the floor above only', () {
      final nodes = [
        stairs('down2', 20, dir: kStairDown),
        stairs('up2', 20, dir: kStairUp),
        stairs('nodir2', 20),
        stairs('elev2', 20, dir: kStairDown, label: 'elevator'),
        stairs('taken2', 20, dir: kStairDown, link: 'someone-else'),
        stairs('mine2', 20, dir: kStairDown, link: 'me'),
        stairs('down4', 40, dir: kStairDown),
        stairs('down1', 10, dir: kStairDown),
      ];
      expect(ids(kStairUp, 1, nodes), ['down2', 'mine2']);
    });

    test('Down lists Up stairs on the floor below; floors may skip', () {
      final nodes = [
        stairs('up2', 20, dir: kStairUp),
        stairs('up1', 10, dir: kStairUp),
      ];
      expect(ids(kStairDown, 4, nodes), ['up2'], reason: 'no floor 3');
      expect(ids(kStairDown, 2, nodes), ['up1']);
    });

    test('nothing is listed when there is no such floor', () {
      final nodes = [stairs('down2', 20, dir: kStairDown)];
      expect(ids(kStairUp, 4, nodes), isEmpty, reason: 'top floor');
      expect(ids(kStairDown, 1, nodes), isEmpty, reason: 'bottom floor');
      expect(
          stairLinkCandidates(
            nodeId: 'me',
            direction: null,
            floorNumber: 1,
            buildingPlans: plans,
            buildingNodes: nodes,
          ),
          isEmpty);
    });
  });

  group('stairLinkProblem', () {
    String? problem(IndoorNodeModel node, int nodeFloor,
            IndoorNodeModel partner, int partnerFloor) =>
        stairLinkProblem(
          node: node,
          nodeFloor: nodeFloor,
          partner: partner,
          partnerFloor: partnerFloor,
        );

    test('Up on floor 1 to a free Down on floor 2 is fine', () {
      expect(
          problem(stairs('a', 10, dir: kStairUp), 1,
              stairs('b', 20, dir: kStairDown), 2),
          isNull);
    });

    test('refuses a node on the same floor', () {
      expect(
          problem(stairs('a', 10, dir: kStairUp), 1,
              stairs('b', 11, dir: kStairDown), 1),
          contains('same floor'));
    });

    test('refuses a node with the same direction', () {
      expect(
          problem(stairs('a', 10, dir: kStairUp), 1,
              stairs('b', 20, dir: kStairUp), 2),
          contains('also goes Up'));
    });

    test('refuses a node already linked to a different node', () {
      final p = problem(stairs('a', 10, dir: kStairUp), 1,
          stairs('b', 20, dir: kStairDown, link: 'c'), 2);
      expect(p, contains('already linked to c'));
      expect(
          problem(stairs('a', 10, dir: kStairUp), 1,
              stairs('b', 20, dir: kStairDown, link: 'a'), 2),
          isNull,
          reason: 'already linked to this node is fine');
    });

    test('refuses the wrong way, no direction, and non-stairs', () {
      expect(
          problem(stairs('a', 20, dir: kStairUp), 2,
              stairs('b', 10, dir: kStairDown), 1),
          contains('floor above'));
      expect(
          problem(stairs('a', 10), 1, stairs('b', 20, dir: kStairDown), 2),
          contains('direction'));
      expect(
          problem(stairs('a', 10, dir: kStairUp), 1,
              stairs('b', 20), 2),
          contains('no direction'));
      expect(
          problem(stairs('a', 10, dir: kStairUp), 1,
              stairs('b', 20, dir: kStairDown, label: 'elevator'), 2),
          contains('Only stairs'));
    });
  });

  group('sharedStairGroup', () {
    final up = stairs('n-1', 10, dir: kStairUp);
    final down = stairs('n2', 20, dir: kStairDown);

    test('reuses the group of either node', () {
      expect(sharedStairGroup(up.copyWith(stairGroup: 'BE_A'), down).group,
          'BE_A');
      expect(sharedStairGroup(up, down.copyWith(stairGroup: 'BE_B')).group,
          'BE_B');
      expect(
          sharedStairGroup(up.copyWith(stairGroup: 'be_a'),
                  down.copyWith(stairGroup: 'BE_A'))
              .problem,
          isNull,
          reason: 'the user app ignores case');
    });

    test('makes one from the Up node when neither has one', () {
      expect(sharedStairGroup(up, down).group, 'STAIRS_N_1');
      expect(sharedStairGroup(down, up).group, 'STAIRS_N_1');
    });

    test('refuses two different groups', () {
      final r = sharedStairGroup(
          up.copyWith(stairGroup: 'BE_A'), down.copyWith(stairGroup: 'BE_B'));
      expect(r.group, isNull);
      expect(r.problem, allOf(contains('BE_A'), contains('BE_B')));
    });
  });

  group('FloorPlanRepository stairs links', () {
    late FakePostgrest db;

    setUp(() {
      db = FakePostgrest()..install();
      db.tables['building_floors'] = [
        for (final p in plans) p.toJson()..['id'] = p.id,
        {'id': 11, 'building_id': 1, 'floor_number': 1},
      ];
      db.tables['indoor_nodes'] = [
        row(stairs('up1', 10, dir: kStairUp)),
        row(stairs('down2', 20, dir: kStairDown)),
        row(stairs('down2b', 20, dir: kStairDown)),
        row(stairs('up2', 20, dir: kStairUp)),
        row(stairs('down1', 11, dir: kStairDown)),
      ];
    });
    tearDown(FakePostgrest.uninstall);

    Map<String, dynamic> stored(String id) =>
        db.tables['indoor_nodes']!.singleWhere((r) => r['id'] == id);

    Future<void> refused(Future<void> call, Matcher message) async {
      final before = [
        for (final r in db.tables['indoor_nodes']!) Map.of(r),
      ];
      await expectLater(
          call,
          throwsA(isA<RepositoryException>()
              .having((e) => e.message, 'message', message)));
      expect(db.requestCount('PATCH indoor_nodes'), 0);
      expect(db.tables['indoor_nodes'], before);
    }

    test('links both nodes to each other with one new group', () async {
      await FloorPlanRepository().linkStairs('up1', 'down2');

      expect(stored('up1')['stair_link_node_id'], 'down2');
      expect(stored('down2')['stair_link_node_id'], 'up1');
      expect(stored('up1')['stair_group'], 'STAIRS_UP1');
      expect(stored('down2')['stair_group'], 'STAIRS_UP1');
    });

    test('reuses the group the partner already has', () async {
      stored('down2')['stair_group'] = 'BE_STAIRS_A';
      await FloorPlanRepository().linkStairs('up1', 'down2');
      expect(stored('up1')['stair_group'], 'BE_STAIRS_A');
      expect(stored('down2')['stair_group'], 'BE_STAIRS_A');
    });

    test('reuses the group of the node being edited', () async {
      stored('up1')['stair_group'] = 'BE_STAIRS_A';
      await FloorPlanRepository().linkStairs('up1', 'down2');
      expect(stored('down2')['stair_group'], 'BE_STAIRS_A');
    });

    test('refuses the same floor, the same direction and a taken node',
        () async {
      await refused(FloorPlanRepository().linkStairs('up1', 'down1'),
          contains('same floor'));
      await refused(FloorPlanRepository().linkStairs('up1', 'up2'),
          contains('also goes Up'));

      stored('down2')['stair_link_node_id'] = 'someone';
      await refused(FloorPlanRepository().linkStairs('up1', 'down2'),
          contains('already linked to someone'));
    });

    test('refuses two different groups', () async {
      stored('up1')['stair_group'] = 'BE_A';
      stored('down2')['stair_group'] = 'BE_B';
      await refused(FloorPlanRepository().linkStairs('up1', 'down2'),
          allOf(contains('BE_A'), contains('BE_B')));
    });

    test('relinking clears the old partner', () async {
      await FloorPlanRepository().linkStairs('up1', 'down2');
      await FloorPlanRepository().linkStairs('up1', 'down2b');

      expect(stored('up1')['stair_link_node_id'], 'down2b');
      expect(stored('down2b')['stair_link_node_id'], 'up1');
      expect(stored('down2')['stair_link_node_id'], isNull);
    });

    test('a failed write puts the earlier ones back', () async {
      // Only the second write (the partner) fails; the undo after it works.
      db.onRequest = (key) {
        if (key != 'PATCH indoor_nodes') return;
        if (db.requestCount(key) == 2) {
          db.failing.add(key);
        } else {
          db.failing.remove(key);
        }
      };
      await expectLater(
          FloorPlanRepository().linkStairs('up1', 'down2'),
          throwsA(isA<RepositoryException>().having(
              (e) => e.message, 'message', contains('put back'))));
      expect(db.requestCount('PATCH indoor_nodes'), 3, reason: '2 + undo');
      expect(stored('up1')['stair_link_node_id'], isNull);
      expect(stored('up1')['stair_group'], isNull);
      expect(stored('down2')['stair_link_node_id'], isNull);
    });

    test('unlinking clears both sides and keeps the group', () async {
      await FloorPlanRepository().linkStairs('up1', 'down2');
      await FloorPlanRepository().unlinkStairs('down2');

      expect(stored('up1')['stair_link_node_id'], isNull);
      expect(stored('down2')['stair_link_node_id'], isNull);
      expect(stored('up1')['stair_group'], 'STAIRS_UP1');
      expect(stored('down2')['stair_direction'], kStairDown);

      await FloorPlanRepository().unlinkStairs('down2', clearDirection: true);
      expect(stored('down2')['stair_direction'], isNull);
    });

    test('a node save never writes the link itself', () {
      final json = stairs('a', 10, dir: kStairUp, link: 'b').toJson();
      expect(json.containsKey('stair_link_node_id'), isFalse);
      expect(json['stair_direction'], kStairUp);
      expect(stairs('a', 10).toJson().containsKey('stair_direction'), isFalse,
          reason: 'saves work before the SQL has run');
    });
  });

  group('the node dialog', () {
    late FakePostgrest db;

    setUp(() {
      db = FakePostgrest()..install();
      db.tables['building_floors'] = [
        {'id': 10, 'building_id': 1, 'floor_number': 1, 'image_url': 'p.png',
          'meters_per_pixel': 0.05},
        {'id': 20, 'building_id': 1, 'floor_number': 2, 'image_url': 'p.png',
          'meters_per_pixel': 0.05},
      ];
      db.tables['indoor_nodes'] = [
        {...row(stairs('down2', 20, dir: kStairDown, name: 'Stairs A')),
          'building_id': 1},
        {...row(stairs('up2', 20, dir: kStairUp, name: 'Stairs B')),
          'building_id': 1},
      ];
    });
    tearDown(FakePostgrest.uninstall);

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 25; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }
    }

    Future<void> pick(WidgetTester tester, Finder field, String item) async {
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(find.text(item).last);
      await tester.pumpAndSettle();
    }

    testWidgets('a new Up stairs node on floor 1 links to Down on floor 2',
        (tester) async {
      tester.view.physicalSize = const Size(1600, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: FloorPlanEditorScreen(
              floorPlanId: 10, testImageSize: Size(900, 700)),
        ),
      ));
      await settle(tester);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Add Node'));
      await settle(tester);
      await tester.tapAt(
          tester.getTopLeft(find.byType(InteractiveViewer)) +
              const Offset(300, 300));
      await settle(tester);

      await pick(tester, find.byKey(const Key('node_label')), kStairsLabel);
      expect(find.text('Connects to'), findsOneWidget);
      await tester.enterText(
          find.widgetWithText(TextField, 'Node ID'), 'up1');
      await pick(tester, find.byKey(const Key('stair_direction')), 'Up');
      expect(find.text('Stairs B · up2'), findsNothing,
          reason: 'same direction is not listed');
      await pick(tester, find.text('None'), 'Stairs A · down2');

      await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(ElevatedButton, 'Save')));
      await settle(tester);

      Map<String, dynamic> stored(String id) =>
          db.tables['indoor_nodes']!.singleWhere((r) => r['id'] == id);
      expect(stored('up1')['stair_direction'], kStairUp);
      expect(stored('up1')['floor'], 1);
      expect(stored('up1')['stair_link_node_id'], 'down2');
      expect(stored('down2')['stair_link_node_id'], 'up1');
      expect(stored('up1')['stair_group'], 'STAIRS_UP1');
      expect(stored('down2')['stair_group'], 'STAIRS_UP1');
    });
  });
}
