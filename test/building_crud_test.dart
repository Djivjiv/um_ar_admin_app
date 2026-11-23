import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:um_ar_admin/data/repositories/building_delete.dart';
import 'package:um_ar_admin/data/repositories/building_repository.dart';
import 'package:um_ar_admin/data/repositories/repository_exception.dart';
import 'package:um_ar_admin/domain/models/building_model.dart';
import 'package:um_ar_admin/presentation/screens/buildings/building_delete_dialog.dart';
import 'package:um_ar_admin/presentation/screens/buildings/building_form.dart';
import 'package:um_ar_admin/presentation/screens/buildings/buildings_screen.dart';
import 'package:um_ar_admin/presentation/screens/campus_map/campus_map_editor_screen.dart';
import 'package:um_ar_admin/presentation/widgets/form_input.dart';
import 'package:um_ar_admin/presentation/widgets/tag_input.dart';

import 'support/fake_postgrest.dart';

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 25; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
}

/// Building 1 ("Main Hall") with something in every table that points at
/// it, and building 2 ("Library") holding links into building 1.
void seedBuildingWithDependents(FakePostgrest db) {
  db.tables['buildings'] = [
    {'id': 1, 'name': 'Main Hall', 'lat': 7.06, 'lng': 125.59, 'is_active': true},
    {'id': 2, 'name': 'Library', 'lat': 7.07, 'lng': 125.6, 'is_active': true},
  ];
  db.tables['building_floors'] = [
    {'id': 10, 'building_id': 1, 'floor_number': 1},
    {'id': 11, 'building_id': 1, 'floor_number': 2},
    {'id': 20, 'building_id': 2, 'floor_number': 1},
  ];
  db.tables['indoor_nodes'] = [
    {'id': 'n1', 'building_id': 1, 'floor_plan_id': 10, 'outdoor_node_id': 'p1'},
    {'id': 'n2', 'building_id': 1, 'floor_plan_id': 10},
    // Only its floor plan says which building it is in.
    {'id': 'n3', 'building_id': null, 'floor_plan_id': 11},
    // Library nodes: one linked to a Main Hall room, one paired with a
    // Main Hall entrance, one untouched.
    {'id': 'lib-room-link', 'building_id': 2, 'floor_plan_id': 20,
      'linked_room_id': 100, 'linked_table': 'rooms'},
    {'id': 'lib-paired', 'building_id': 2, 'floor_plan_id': 20,
      'outdoor_node_id': 'p2'},
    {'id': 'lib-other', 'building_id': 2, 'floor_plan_id': 20},
  ];
  db.tables['indoor_edges'] = [
    {'id': 'e1', 'from_node': 'n1', 'to_node': 'n2'},
    {'id': 'e2', 'from_node': 'n2', 'to_node': 'n3'},
    {'id': 'lib-edge', 'from_node': 'lib-other', 'to_node': 'lib-paired'},
  ];
  db.tables['floor_plan_distances'] = [
    {'id': 'd1', 'floor_plan_id': 10, 'node_a_id': 'n1', 'node_b_id': 'n2'},
  ];
  db.tables['rooms'] = [
    {'id': 100, 'building_id': 1, 'roomname': 'Lab'},
    {'id': 101, 'building_id': 1, 'roomname': 'Office'},
    {'id': 200, 'building_id': 2, 'roomname': 'Stacks'},
  ];
  db.tables['facilities'] = [
    {'id': 300, 'building_id': 1, 'roomname': 'Clinic'},
  ];
  db.tables['facility_details'] = [
    {'id': 'fd1', 'facility_id': 300},
  ];
  db.tables['facility_content'] = [
    {'id': 'c1', 'building_id': 1, 'room_id': null},
    {'id': 'c2', 'building_id': null, 'room_id': 101},
    {'id': 'c3', 'building_id': 2, 'room_id': 200},
  ];
  db.tables['outdoor_nodes'] = [
    {'id': 'p1', 'building_id': '1', 'is_entrance': true, 'indoor_node_id': 'n1'},
    // A Main Hall entrance paired with a Library node.
    {'id': 'p2', 'building_id': '1', 'is_entrance': true,
      'indoor_node_id': 'lib-paired'},
    {'id': 'p3', 'building_id': '1', 'is_entrance': true},
    // A Library entrance wrongly paired with a Main Hall node.
    {'id': 'lib-door', 'building_id': '2', 'is_entrance': true,
      'indoor_node_id': 'n2'},
    {'id': 'path', 'building_id': null},
  ];
  db.tables['outdoor_edges'] = [
    {'id': 'oe1', 'from_node': 'path', 'to_node': 'p1'},
    {'id': 'oe2', 'from_node': 'p3', 'to_node': 'path'},
    {'id': 'oe-keep', 'from_node': 'path', 'to_node': 'lib-door'},
  ];
  db.tables['outdoor_ar_nodes'] = [
    {'id': 'ar1', 'building_id': 1},
    {'id': 'ar2', 'building_id': 2},
  ];
}

/// Fails a DELETE the way a foreign key with no cascade does, if a row
/// would be left pointing at a row that goes. It checks only the rows of
/// building 1 that the test seeds, so the order of the steps is what is
/// tested.
void enforceForeignKeys(FakePostgrest db) {
  bool any(String table, bool Function(Map<String, dynamic>) test) =>
      (db.tables[table] ?? const []).any(test);
  const floors = {10, 11};
  const nodes = {'n1', 'n2', 'n3'};
  const outdoor = {'p1', 'p2', 'p3'};
  const rooms = {100, 101};

  final checks = <String, bool Function()>{
    'DELETE buildings': () =>
        any('building_floors', (r) => r['building_id'] == 1) ||
        any('indoor_nodes', (r) => r['building_id'] == 1) ||
        any('rooms', (r) => r['building_id'] == 1) ||
        any('facilities', (r) => r['building_id'] == 1) ||
        any('facility_content', (r) => r['building_id'] == 1) ||
        any('outdoor_nodes', (r) => r['building_id'] == '1'),
    'DELETE building_floors': () =>
        any('indoor_nodes', (r) => floors.contains(r['floor_plan_id'])) ||
        any('floor_plan_distances', (r) => floors.contains(r['floor_plan_id'])),
    'DELETE indoor_nodes': () =>
        any('indoor_edges', (r) =>
            nodes.contains(r['from_node']) || nodes.contains(r['to_node'])) ||
        any('floor_plan_distances', (r) => nodes.contains(r['node_a_id'])) ||
        any('outdoor_nodes', (r) => nodes.contains(r['indoor_node_id'])),
    'DELETE outdoor_nodes': () =>
        any('outdoor_edges', (r) =>
            outdoor.contains(r['from_node']) || outdoor.contains(r['to_node'])) ||
        any('indoor_nodes', (r) => outdoor.contains(r['outdoor_node_id'])),
    'DELETE rooms': () =>
        any('facility_content', (r) => rooms.contains(r['room_id'])),
    'DELETE facilities': () =>
        any('facility_details', (r) => r['facility_id'] == 300),
  };
  db.onRequest = (key) {
    final violated = checks[key]?.call() ?? false;
    if (violated) {
      db.failureCode = '23503';
      db.failureMessage = 'update or delete on table violates foreign key '
          'constraint (${key.split(' ').last})';
      db.failing.add(key);
    } else if (db.failureCode == '23503') {
      db.failing.remove(key);
    }
  };
}

void main() {
  late FakePostgrest db;

  setUp(() => db = FakePostgrest()..install());
  tearDown(FakePostgrest.uninstall);

  // ---- ADD ---------------------------------------------------------------

  group('db/buildings_lat_lng_optional.sql', () {
    final sql = File('db/buildings_lat_lng_optional.sql').readAsStringSync();
    final runnable = [
      for (final line in sql.split('\n'))
        if (!line.trimLeft().startsWith('--') && line.trim().isNotEmpty)
          line.trim(),
    ];

    test('only drops the two not-null rules and reloads PostgREST', () {
      expect(runnable, [
        'alter table public.buildings alter column lat drop not null;',
        'alter table public.buildings alter column lng drop not null;',
        "notify pgrst, 'reload schema';",
      ]);
    });

    test('has a commented-out undo', () {
      final undo = sql.split('\n').where((l) => l.contains('set not null'));
      expect(undo, hasLength(2));
      expect(undo, everyElement(startsWith('--')));
    });
  });

  group('position fields', () {
    test('empty is allowed, as a pair', () {
      expect(coordinateProblem('', '', isLatitude: true), isNull);
      expect(coordinateProblem(' ', '', isLatitude: false), isNull);
      expect(parseOptionalNumber(''), isNull);
      expect(parseOptionalNumber('  '), isNull);
    });

    test('one without the other is refused', () {
      expect(coordinateProblem('7.06', '', isLatitude: true), isNull,
          reason: 'the latitude itself is fine');
      expect(coordinateProblem('', '7.06', isLatitude: false),
          contains('Longitude too'));
    });

    test('not a number, or out of range, is refused', () {
      expect(coordinateProblem('abc', '1', isLatitude: true),
          contains('number'));
      expect(coordinateProblem('95', '1', isLatitude: true),
          contains('between -90 and 90'));
      expect(coordinateProblem('181', '1', isLatitude: false),
          contains('between -180 and 180'));
      expect(coordinateProblem('7.0673', '125.5951', isLatitude: true), isNull);
    });

    test('a floor count must be a whole number', () {
      expect(floorCountProblem(''), isNull);
      expect(floorCountProblem('3'), isNull);
      expect(floorCountProblem('3 floors'), isNotNull);
      expect(floorCountProblem('-1'), isNotNull);
    });

    test('the model reads a missing position as none, and can clear it', () {
      final b = BuildingModel.fromJson(
          {'id': 1, 'name': 'Gate', 'lat': null, 'display_name': 'G1'});
      expect(b.hasPosition, isFalse);
      expect(b.toJson()['lat'], isNull);
      final placed = b.withPosition(7.1, 125.6);
      expect(placed.hasPosition, isTrue);
      expect(placed.displayName, 'G1', reason: 'other fields are kept');
      final cleared = placed.withPosition(null, null);
      expect(cleared.lat, isNull);
      expect(cleared.lng, isNull);
      expect(cleared.toJson().containsKey('lat'), isTrue,
          reason: 'null is sent, so the column is cleared');
    });
  });

  group('Building form', () {
    Future<void> pumpForm(WidgetTester tester, [BuildingModel? b]) async {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(child: BuildingForm(building: b))),
      ));
      await settle(tester);
    }

    /// The text field of the FormInput or TagInput labelled [label].
    Finder field(String label) => find.descendant(
        of: find.byWidgetPredicate((w) =>
            (w is FormInput && w.label == label) ||
            (w is TagInput && w.label == label)),
        matching: find.byType(TextField));

    Future<void> save(WidgetTester tester, String button) async {
      await tester.tap(find.text(button));
      await settle(tester);
    }

    testWidgets('creates a building with only a name, position null',
        (tester) async {
      db.tables['buildings'] = [];
      await pumpForm(tester);
      await tester.enterText(field('Name'), 'Gate 3');
      await save(tester, 'Create Building');
      final row = db.tables['buildings']!.single;
      expect(row['name'], 'Gate 3');
      expect(row.containsKey('lat'), isTrue);
      expect(row['lat'], isNull, reason: 'null, not 0');
      expect(row['lng'], isNull);
      expect(find.text('Building created'), findsOneWidget);
    });

    testWidgets('shows the database message, with what to run',
        (tester) async {
      db.failing.add('POST buildings');
      db.failureCode = '23502';
      db.failureMessage = 'null value in column "lat" of relation "buildings" '
          'violates not-null constraint';
      await pumpForm(tester);
      await tester.enterText(field('Name'), 'Gate 3');
      await save(tester, 'Create Building');
      expect(find.textContaining('null value in column "lat"'), findsOneWidget);
      expect(find.textContaining('buildings_lat_lng_optional.sql'),
          findsOneWidget);
    });

    testWidgets('refuses half a position', (tester) async {
      db.tables['buildings'] = [];
      await pumpForm(tester);
      await tester.enterText(field('Name'), 'Gate 3');
      await tester.enterText(field('Latitude'), '7.06');
      await save(tester, 'Create Building');
      expect(find.textContaining('Longitude too'), findsOneWidget);
      expect(db.requestCount('POST buildings'), 0);
    });

    group('editing', () {
      setUp(() {
        db.tables['buildings'] = [
          {
            'id': 7,
            'name': 'Main',
            'short_name': 'MN',
            'lat': 7.06,
            'lng': 125.59,
            'floor_count': 2,
            'description': ['Old'],
            'display_name': 'MAIN',
            'label_lat': 7.1,
            'label_lng': 125.6,
            'is_active': true,
            'has_indoor_map': true,
          },
        ];
      });
      Map<String, dynamic> row() => db.tables['buildings']!.single;
      BuildingModel existing() => BuildingModel.fromJson(Map.of(row()));

      testWidgets('saves every field, and can clear the position',
          (tester) async {
        await pumpForm(tester, existing());
        await tester.enterText(field('Name'), 'Main Building');
        await tester.enterText(field('Short Name'), 'MB');
        await tester.enterText(field('Latitude'), '');
        await tester.enterText(field('Longitude'), '');
        await tester.enterText(field('Floor Count'), '4');
        await tester.tap(
            find.widgetWithText(SwitchListTile, 'Has an indoor map'));
        await tester.pump();
        // Typed into Description without pressing Enter.
        await tester.enterText(field('Description'), 'New wing');
        await save(tester, 'Save Changes');

        expect(row()['name'], 'Main Building');
        expect(row()['short_name'], 'MB');
        expect(row()['lat'], isNull);
        expect(row()['lng'], isNull);
        expect(row()['floor_count'], 4);
        expect(row()['has_indoor_map'], isFalse);
        expect(row()['description'], ['Old', 'New wing']);
        expect(row()['display_name'], 'MAIN', reason: 'kept, not cleared');
        expect(row()['label_lat'], 7.1);
        expect(find.text('Building updated'), findsOneWidget);
      });

      testWidgets('refuses a floor count that is not a number',
          (tester) async {
        await pumpForm(tester, existing());
        await tester.enterText(field('Floor Count'), 'three');
        await save(tester, 'Save Changes');
        expect(find.textContaining('whole number'), findsOneWidget);
        expect(row()['floor_count'], 2, reason: 'not saved as null');
      });

      testWidgets('shows the real database error', (tester) async {
        db.failing.add('PATCH buildings');
        db.failureCode = '42501';
        db.failureMessage = 'permission denied for table buildings';
        await pumpForm(tester, existing());
        await save(tester, 'Save Changes');
        expect(
            find.text('Failed to update building: permission denied for '
                'table buildings'),
            findsOneWidget);
      });
    });
  });

  group('buildings with no position', () {
    setUp(() {
      db.tables['buildings'] = [
        {'id': 1, 'name': 'Placed', 'lat': 7.06, 'lng': 125.59},
        {'id': 2, 'name': 'Gate 3', 'lat': null, 'lng': null},
      ];
      db.tables['outdoor_nodes'] = [];
      db.tables['outdoor_edges'] = [];
    });

    testWidgets('are listed with a note on the Buildings screen',
        (tester) async {
      tester.view.physicalSize = const Size(1600, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: BuildingsScreen())));
      await settle(tester);
      expect(find.text('Gate 3'), findsOneWidget);
      expect(find.text(kNoLocationYet), findsOneWidget);
    });

    testWidgets('can be placed by tapping the Campus Map', (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: CampusMapEditorScreen())));
      await settle(tester);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Edges'));
      await settle(tester);
      if (find.text('Gate 3').evaluate().isEmpty) {
        await tester.tap(find.text('Buildings (2)'));
        await settle(tester);
      }
      expect(find.text(kNoLocationYet), findsOneWidget);
      expect(find.byTooltip('Place on map'), findsOneWidget,
          reason: 'only the building with no position');

      // Pressed directly: in the test window the narrow side panel puts a
      // neighbouring tile over the button's centre.
      tester
          .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.add_location_alt))
          .onPressed!();
      await settle(tester);
      expect(find.textContaining('Click the map where Gate 3 is'),
          findsOneWidget);

      await tester.tapAt(tester.getCenter(find.byType(FlutterMap)));
      // A single tap counts once the double-tap window has passed.
      await tester.pump(const Duration(milliseconds: 500));
      await settle(tester);
      final gate = db.tables['buildings']!.firstWhere((r) => r['id'] == 2);
      expect(gate['lat'], isA<double>());
      expect(gate['lng'], isA<double>());
      expect(find.text(kNoLocationYet), findsNothing);
    });
  });

  // ---- DELETE ------------------------------------------------------------

  group('delete plan', () {
    setUp(() => seedBuildingWithDependents(db));

    test('counts everything that points at the building', () async {
      final p = await BuildingRepository().planDelete(1);
      expect(p.floorIds, unorderedEquals([10, 11]));
      expect(p.indoorNodeIds, unorderedEquals(['n1', 'n2', 'n3']));
      expect(p.indoorEdgeIds, unorderedEquals(['e1', 'e2']));
      expect(p.distanceIds, ['d1']);
      expect(p.roomIds, unorderedEquals([100, 101]));
      expect(p.facilityIds, [300]);
      expect(p.facilityDetailIds, ['fd1']);
      expect(p.contentIds, unorderedEquals(['c1', 'c2']));
      expect(p.outdoorNodeIds, unorderedEquals(['p1', 'p2', 'p3']));
      expect(p.outdoorEdgeIds, unorderedEquals(['oe1', 'oe2']));
      expect(p.arNodeIds, ['ar1']);
      expect(p.otherLinkedNodeIds, ['lib-room-link']);
      expect(p.outsideOutdoorLinks, ['lib-door']);
      expect(p.outsideIndoorLinks, ['lib-paired']);
      expect(p.summary, containsAll([
        '2 floors (with their floor plans)',
        '3 indoor nodes',
        '2 rooms',
        '3 outdoor entrance nodes',
      ]));
    });

    test('tables not created yet count as empty', () async {
      db.failing.add('GET floor_plan_distances');
      db.failureCode = 'PGRST205';
      final p = await BuildingRepository().planDelete(1);
      expect(p.distanceIds, isEmpty);
      expect(p.indoorNodeIds, hasLength(3));
    });
  });

  group('delete', () {
    setUp(() {
      seedBuildingWithDependents(db);
      enforceForeignKeys(db);
    });

    List<String> ids(String table) =>
        [for (final r in db.tables[table]!) r['id'].toString()];

    test('removes the building and its dependents, in a safe order',
        () async {
      await BuildingRepository().delete(1);
      expect(ids('buildings'), ['2']);
      expect(ids('building_floors'), ['20']);
      expect(ids('indoor_nodes'),
          unorderedEquals(['lib-room-link', 'lib-paired', 'lib-other']));
      expect(ids('indoor_edges'), ['lib-edge']);
      expect(ids('floor_plan_distances'), isEmpty);
      expect(ids('rooms'), ['200']);
      expect(ids('facilities'), isEmpty);
      expect(ids('facility_details'), isEmpty);
      expect(ids('facility_content'), ['c3']);
      expect(ids('outdoor_nodes'), unorderedEquals(['lib-door', 'path']));
      expect(ids('outdoor_edges'), ['oe-keep']);

      final deletes = [
        for (final r in db.requests)
          if (r.startsWith('DELETE ')) r.substring(7),
      ];
      expect(deletes.last, 'buildings');
      int at(String t) => deletes.indexOf(t);
      expect(at('indoor_edges'), lessThan(at('indoor_nodes')));
      expect(at('indoor_nodes'), lessThan(at('building_floors')));
      expect(at('facility_details'), lessThan(at('facilities')));
      expect(at('facility_content'), lessThan(at('rooms')));
      expect(at('outdoor_edges'), lessThan(at('outdoor_nodes')));
    });

    test('clears pairing links on both sides, and keeps other rows',
        () async {
      await BuildingRepository().delete(1);
      Map<String, dynamic> node(String table, String id) =>
          db.tables[table]!.firstWhere((r) => r['id'] == id);
      expect(node('indoor_nodes', 'lib-paired')['outdoor_node_id'], isNull);
      expect(node('outdoor_nodes', 'lib-door')['indoor_node_id'], isNull);
      expect(node('indoor_nodes', 'lib-room-link')['linked_room_id'], isNull);
      expect(node('outdoor_ar_nodes', 'ar1')['building_id'], isNull);
      expect(node('outdoor_ar_nodes', 'ar2')['building_id'], 2);
      for (final r in db.tables['outdoor_nodes']!) {
        expect(['n1', 'n2', 'n3'], isNot(contains(r['indoor_node_id'])));
      }
      for (final r in db.tables['indoor_nodes']!) {
        expect(['p1', 'p2', 'p3'], isNot(contains(r['outdoor_node_id'])));
      }
    });

    test('a failed step stops, names it and says what was done', () async {
      db.onRequest = null;
      db.failing.add('DELETE rooms');
      db.failureCode = 'XX000';
      db.failureMessage = 'disk full';
      final error = await BuildingRepository()
          .delete(1)
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect(error, isA<BuildingDeleteException>());
      final e = error! as BuildingDeleteException;
      expect(e.step, 'delete rooms');
      expect(e.reason, 'disk full');
      expect(e.removed, containsAll(['3 indoor nodes', '2 floors', '1 facility']));
      expect(e.removed, isNot(contains('2 rooms')));
      expect(e.message, contains('The building itself was not deleted'));
      expect(ids('buildings'), contains('1'));
      expect(ids('rooms'), containsAll(['100', '101']));
      expect(ids('outdoor_nodes'), containsAll(['p1', 'p2', 'p3']),
          reason: 'later steps did not run');
    });

    test('a write Row Level Security blocks stops the delete', () async {
      db.rlsBlockedWrites.add('facilities');
      await expectLater(
        BuildingRepository().delete(1),
        throwsA(isA<BuildingDeleteException>()
            .having((e) => e.step, 'step', 'delete facilities')
            .having((e) => e.reason, 'reason', contains('changed nothing'))),
      );
      expect(ids('buildings'), contains('1'));
    });

    test('a building with nothing attached deletes on its own', () async {
      db.onRequest = null; // The key check above is about building 1.
      db.tables['buildings']!.add({'id': 3, 'name': 'Empty'});
      await BuildingRepository().delete(3);
      expect(ids('buildings'), isNot(contains('3')));
      expect(ids('rooms'), hasLength(3));
    });

    test('a failed plan is a RepositoryException, and nothing changes',
        () async {
      db.onRequest = null;
      db.failing.add('GET rooms');
      await expectLater(BuildingRepository().delete(1),
          throwsA(isA<RepositoryException>()));
      expect(db.requests.where((r) => !r.startsWith('GET ')), isEmpty);
    });
  });

  group('delete confirmation', () {
    setUp(() => seedBuildingWithDependents(db));

    Future<bool?> openDialog(WidgetTester tester) async {
      bool? result;
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await BuildingDeleteDialog.show(
                context,
                building: const BuildingModel(id: 1, name: 'Main Hall'),
                repo: BuildingRepository(),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await settle(tester);
      return result;
    }

    ElevatedButton deleteButton(WidgetTester tester) =>
        tester.widget(find.widgetWithText(ElevatedButton, 'Delete'));

    testWidgets('lists what goes, with counts', (tester) async {
      await openDialog(tester);
      for (final line in [
        '•  2 floors (with their floor plans)',
        '•  3 indoor nodes',
        '•  2 rooms',
        '•  1 facility',
        '•  3 outdoor entrance nodes',
      ]) {
        expect(find.text(line), findsOneWidget, reason: line);
      }
      expect(find.textContaining('AR network node is kept'), findsOneWidget);
    });

    testWidgets('Delete stays off until the exact name is typed',
        (tester) async {
      await openDialog(tester);
      expect(deleteButton(tester).onPressed, isNull);
      await tester.enterText(
          find.byKey(const ValueKey('confirm-building-name')), 'main hall');
      await tester.pump();
      expect(deleteButton(tester).onPressed, isNull);
      await tester.enterText(
          find.byKey(const ValueKey('confirm-building-name')), 'Main Hall');
      await tester.pump();
      expect(deleteButton(tester).onPressed, isNotNull);
    });

    testWidgets('the Buildings screen deletes after confirming',
        (tester) async {
      enforceForeignKeys(db);
      tester.view.physicalSize = const Size(1600, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: BuildingsScreen())));
      await settle(tester);
      // Cards are alphabetical: Library, then Main Hall.
      await tester.tap(find.byTooltip('Delete').last);
      await settle(tester);
      await tester.enterText(
          find.byKey(const ValueKey('confirm-building-name')), 'Main Hall');
      await tester.pump();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Delete'));
      await settle(tester);
      expect(find.text('Building deleted'), findsOneWidget);
      expect([for (final b in db.tables['buildings']!) b['name']], ['Library']);
    });

    testWidgets('a failure says which step, and what was removed',
        (tester) async {
      db.failing.add('DELETE rooms');
      db.failureMessage = 'disk full';
      tester.view.physicalSize = const Size(1600, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: BuildingsScreen())));
      await settle(tester);
      // Cards are alphabetical: Library, then Main Hall.
      await tester.tap(find.byTooltip('Delete').last);
      await settle(tester);
      await tester.enterText(
          find.byKey(const ValueKey('confirm-building-name')), 'Main Hall');
      await tester.pump();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Delete'));
      await settle(tester);
      expect(find.text('Delete stopped'), findsOneWidget);
      expect(find.text('Step: delete rooms'), findsOneWidget);
      expect(find.text('Why: disk full'), findsOneWidget);
      expect(find.text('•  3 indoor nodes'), findsOneWidget);
    });
  });
}
