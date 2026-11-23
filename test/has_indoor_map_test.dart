import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:um_ar_admin/core/utils/entrance_links.dart';
import 'package:um_ar_admin/data/repositories/building_repository.dart';
import 'package:um_ar_admin/data/repositories/entrance_link_repository.dart';
import 'package:um_ar_admin/data/repositories/repository_exception.dart';
import 'package:um_ar_admin/domain/models/building_model.dart';
import 'package:um_ar_admin/domain/models/outdoor_node_model.dart';
import 'package:um_ar_admin/presentation/screens/buildings/building_form.dart';
import 'package:um_ar_admin/presentation/screens/campus_map/campus_map_editor_screen.dart';
import 'package:um_ar_admin/presentation/screens/outdoor_ar/entrance_status_section.dart';

import 'support/fake_postgrest.dart';

const _sqlFile = 'db/buildings_has_indoor_map.sql';

OutdoorNodeModel _entrance(String id, {String building = '1', String? target}) =>
    OutdoorNodeModel(
      id: id,
      buildingId: building,
      indoorNodeId: target,
      isEntrance: true,
      isActive: true,
    );

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
}

/// Makes the next writes to `buildings` fail as PostgREST does when
/// `has_indoor_map` doesn't exist, as long as they still send it.
void _withoutIndoorMapColumn(FakePostgrest db) {
  db.failureCode = 'PGRST204';
  db.failureMessage =
      "Could not find the 'has_indoor_map' column of 'buildings' in the "
      'schema cache';
  var writes = 0;
  db.onRequest = (key) {
    if (key != 'PATCH buildings' && key != 'POST buildings') return;
    // The repository's first try sends the column, its retry doesn't.
    if (writes++ == 0) {
      db.failing.add(key);
    } else {
      db.failing.remove(key);
    }
  };
}

void main() {
  group('db/buildings_has_indoor_map.sql', () {
    final sql = File(_sqlFile).readAsStringSync();
    final runnable = [
      for (final line in sql.split('\n'))
        if (!line.trimLeft().startsWith('--') && line.trim().isNotEmpty)
          line.trim(),
    ].join(' ');

    test('only adds the column, true by default, and reloads PostgREST', () {
      expect(
        runnable,
        'alter table public.buildings '
        'add column if not exists has_indoor_map boolean not null default true; '
        "notify pgrst, 'reload schema';",
      );
    });

    test('says how to undo it', () {
      expect(sql, contains('Undo'));
      final undo = sql
          .split('\n')
          .firstWhere((l) => l.contains('drop column if exists has_indoor_map'));
      expect(undo, startsWith('--'), reason: 'the undo stays commented out');
    });
  });

  group('BuildingModel.hasIndoorMap', () {
    test('a missing or null column reads as true', () {
      expect(BuildingModel.fromJson({'id': 1, 'name': 'A'}).hasIndoorMap,
          isTrue);
      expect(
          BuildingModel.fromJson(
              {'id': 1, 'name': 'A', 'has_indoor_map': null}).hasIndoorMap,
          isTrue);
      expect(const BuildingModel(name: 'A').hasIndoorMap, isTrue);
    });

    test('false reads as false and is written back', () {
      final b = BuildingModel.fromJson(
          {'id': 1, 'name': 'Gate', 'has_indoor_map': false});
      expect(b.hasIndoorMap, isFalse);
      expect(b.toJson()['has_indoor_map'], isFalse);
    });

    test('copyWith and clearDisplayName keep it', () {
      const gate = BuildingModel(name: 'Gate', hasIndoorMap: false);
      expect(gate.copyWith(name: 'Gate 1').hasIndoorMap, isFalse);
      expect(gate.clearDisplayName().hasIndoorMap, isFalse);
    });
  });

  group('saving a building', () {
    late FakePostgrest db;
    Map<String, dynamic> row() => db.tables['buildings']!.single;

    setUp(() {
      db = FakePostgrest()..install();
      db.tables['buildings'] = [
        {'id': 7, 'name': 'Field', 'is_active': true},
      ];
    });
    tearDown(FakePostgrest.uninstall);

    test('writes has_indoor_map', () async {
      await BuildingRepository().update(
          const BuildingModel(id: 7, name: 'Field', hasIndoorMap: false));
      expect(row()['has_indoor_map'], isFalse);
    });

    test('still saves when the column is missing', () async {
      _withoutIndoorMapColumn(db);
      final saved = await BuildingRepository().update(
          const BuildingModel(id: 7, name: 'Renamed', hasIndoorMap: false));
      expect(row()['name'], 'Renamed');
      expect(row().containsKey('has_indoor_map'), isFalse);
      expect(saved.hasIndoorMap, isTrue, reason: 'what the database holds');
      expect(db.requestCount('PATCH buildings'), 2);
    });

    test('a new building still saves when the column is missing', () async {
      _withoutIndoorMapColumn(db);
      await BuildingRepository().create(const BuildingModel(name: 'Court'));
      expect(db.tables['buildings']!.last['name'], 'Court');
      expect(db.requestCount('POST buildings'), 2);
    });

    test('other failures are not retried', () async {
      db.failing.add('PATCH buildings');
      await expectLater(
          BuildingRepository().update(const BuildingModel(id: 7, name: 'X')),
          throwsA(isA<RepositoryException>()));
      expect(db.requestCount('PATCH buildings'), 1);
    });
  });

  group('Building form switch', () {
    late FakePostgrest db;
    Map<String, dynamic> row() => db.tables['buildings']!.single;

    setUp(() {
      db = FakePostgrest()..install();
      db.tables['buildings'] = [
        {'id': 7, 'name': 'Field', 'is_active': true},
      ];
    });
    tearDown(FakePostgrest.uninstall);

    Future<void> pumpForm(WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
              child: BuildingForm(building: BuildingModel.fromJson(row()))),
        ),
      ));
      await settle(tester);
    }

    SwitchListTile tile(WidgetTester tester) => tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Has an indoor map'));

    Future<void> switchOffAndSave(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(SwitchListTile, 'Has an indoor map'));
      await tester.pump();
      await tester.tap(find.text('Save Changes'));
      await settle(tester);
    }

    testWidgets('is on by default and saves off', (tester) async {
      await pumpForm(tester);
      expect(tile(tester).value, isTrue);
      await switchOffAndSave(tester);
      expect(row()['has_indoor_map'], isFalse);
      expect(find.text('Building updated'), findsOneWidget);
    });

    testWidgets('saves without the column, and says the switch stayed on',
        (tester) async {
      _withoutIndoorMapColumn(db);
      await pumpForm(tester);
      await switchOffAndSave(tester);
      expect(row().containsKey('has_indoor_map'), isFalse);
      expect(find.textContaining('"Has an indoor map" is still on'),
          findsOneWidget);
    });
  });

  group('entrance rules', () {
    test('an entrance of a building with no indoor map needs no node', () {
      expect(
        entranceFormError(
            isEntrance: true,
            buildingId: '1',
            indoorNodeId: null,
            hasIndoorMap: false),
        isNull,
      );
      expect(
        entranceFormError(
            isEntrance: true,
            buildingId: null,
            indoorNodeId: null,
            hasIndoorMap: false),
        contains('building'),
        reason: 'it still needs a building',
      );
    });

    test('the status list leaves those entrances out', () {
      final rows = entranceStatusList(
        entrances: [
          _entrance('a1'),
          _entrance('gate1', building: '2'),
          _entrance('gate2', building: '2'),
        ],
        indoorNodes: const [],
        plans: const {},
        noIndoorMapBuildingIds: {2},
      );
      expect(rows.map((r) => r.entrance.id), ['a1']);
      expect(unlinkedByBuilding(rows).keys, [1]);
    });
  });

  group('entrance link repository', () {
    late FakePostgrest db;

    setUp(() {
      db = FakePostgrest()..install();
      db.tables['buildings'] = [
        {'id': 1, 'name': 'Main', 'is_active': true},
        {'id': 2, 'name': 'Gate', 'is_active': true, 'has_indoor_map': false},
        {'id': 3, 'name': 'Old', 'is_active': true, 'has_indoor_map': null},
      ];
      db.tables['building_floors'] = [];
      db.tables['indoor_nodes'] = [
        {
          'id': 'n9',
          'building_id': 2,
          'label': 'entrance',
          'is_navigable': true,
          'is_active': true,
          'outdoor_node_id': 'g1',
        },
      ];
      db.tables['outdoor_nodes'] = [
        {
          'id': 'g1',
          'building_id': '2',
          'is_entrance': true,
          'is_active': true,
          'indoor_node_id': 'n9',
        },
        {
          'id': 'm1',
          'building_id': '1',
          'is_entrance': true,
          'is_active': true,
        },
      ];
      db.tables['outdoor_edges'] = [];
    });
    tearDown(FakePostgrest.uninstall);

    test('saves an entrance with no indoor node for such a building',
        () async {
      await EntranceLinkRepository().save(_entrance('g2', building: '2'));
      expect(db.tables['outdoor_nodes']!.any((r) => r['id'] == 'g2'), isTrue);
    });

    test('saving without a node clears an old link on both sides', () async {
      await EntranceLinkRepository().save(_entrance('g1', building: '2'),
          previous: _entrance('g1', building: '2', target: 'n9'));
      expect(db.tables['indoor_nodes']!.single['outdoor_node_id'], isNull);
      expect(
          db.tables['outdoor_nodes']!
              .firstWhere((r) => r['id'] == 'g1')['indoor_node_id'],
          isNull);
    });

    test('a building with a map, or a null value, still needs the node',
        () async {
      for (final building in ['1', '3']) {
        await expectLater(
          EntranceLinkRepository().save(_entrance('x', building: building)),
          throwsA(isA<RepositoryException>().having(
              (e) => e.message, 'message', contains('indoor entrance node'))),
        );
      }
    });

    test('getStatusList passes the buildings to leave out', () async {
      final rows = await EntranceLinkRepository()
          .getStatusList(noIndoorMapBuildingIds: {2});
      expect(rows.map((r) => r.entrance.id), ['m1']);
    });
  });

  group('entrance form', () {
    late FakePostgrest db;

    setUp(() {
      db = FakePostgrest()..install();
      db.tables['buildings'] = [
        {'id': 2, 'name': 'Gate', 'is_active': true, 'has_indoor_map': false},
      ];
      db.tables['building_floors'] = [];
      db.tables['indoor_nodes'] = [];
      db.tables['outdoor_nodes'] = [];
    });
    tearDown(FakePostgrest.uninstall);

    Future<void> open(
      WidgetTester tester,
      OutdoorNodeModel existing,
      void Function(OutdoorNodeModel?) saved,
    ) async {
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                saved(await showDialog<OutdoorNodeModel>(
                  context: context,
                  builder: (_) => CampusNodeDialog(
                    existing: existing,
                    buildingRepo: BuildingRepository(),
                  ),
                ));
              },
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await settle(tester);
    }

    testWidgets('shows a note instead of the picker, and saves',
        (tester) async {
      OutdoorNodeModel? result;
      await open(tester, _entrance('g1', building: '2'), (m) => result = m);
      expect(find.textContaining('Gate is marked as having no indoor map'),
          findsOneWidget);
      expect(find.text('Indoor entrance node *'), findsNothing);
      expect(find.textContaining('no indoor entrance nodes'), findsNothing);

      await tester.tap(find.text('Save'));
      await settle(tester);
      await tester.pumpAndSettle();
      expect(result, isNotNull);
      expect(result!.isEntrance, isTrue);
      expect(result!.indoorNodeId, isNull);
    });

    testWidgets('says an old link will be removed', (tester) async {
      await open(
          tester, _entrance('g1', building: '2', target: 'n9'), (_) {});
      expect(find.textContaining('removes its link to indoor node n9'),
          findsOneWidget);
    });
  });

  group('AR check section', () {
    Future<void> pump(WidgetTester tester, int noIndoorMap) =>
        tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: EntranceStatusSection(
              rows: const [],
              error: null,
              onRetry: () {},
              buildingName: (id) => 'B$id',
              noIndoorMapBuildings: noIndoorMap,
            ),
          ),
        ));

    testWidgets('says how many buildings have no indoor map', (tester) async {
      await pump(tester, 2);
      expect(
          find.textContaining(
              '2 buildings are marked as having no indoor map'),
          findsOneWidget);
      await pump(tester, 1);
      expect(find.textContaining('1 building is marked'), findsOneWidget);
    });

    testWidgets('says nothing when there are none', (tester) async {
      await pump(tester, 0);
      expect(find.textContaining('no indoor map'), findsNothing);
    });
  });
}
