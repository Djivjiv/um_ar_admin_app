import 'package:flutter_test/flutter_test.dart';

import 'package:um_ar_admin/data/repositories/floor_plan_repository.dart';
import 'package:um_ar_admin/data/repositories/repository_exception.dart';
import 'package:um_ar_admin/domain/models/indoor_node_model.dart';

import 'support/fake_postgrest.dart';

/// A node's `floor` must always be its floor plan's `floor_number`, never the
/// model's default of 1.
void main() {
  late FakePostgrest db;

  setUp(() {
    db = FakePostgrest()..install();
    db.tables['building_floors'] = [
      {'id': 10, 'building_id': 1, 'floor_number': 1},
      {'id': 20, 'building_id': 1, 'floor_number': 2},
      {'id': 40, 'building_id': 1, 'floor_number': 4},
      {'id': 99, 'building_id': 1, 'floor_number': null},
    ];
    db.tables['indoor_nodes'] = [];
  });
  tearDown(FakePostgrest.uninstall);

  Map<String, dynamic> stored(String id) =>
      db.tables['indoor_nodes']!.singleWhere((r) => r['id'] == id);

  // No floor given, so the model's default of 1 is what would be written.
  IndoorNodeModel node(String id, int planId) =>
      IndoorNodeModel(id: id, floorPlanId: planId, buildingId: 1, x: 5, y: 5);

  group('createIndoorNode', () {
    test('a node on a floor 2 plan is saved with floor 2', () async {
      expect(node('n1', 20).floor, 1, reason: 'the model default is 1');

      final saved = await FloorPlanRepository().createIndoorNode(node('n1', 20));

      expect(stored('n1')['floor'], 2);
      expect(saved.floor, 2);
    });

    test('looks the floor up from building_floors when not given', () async {
      await FloorPlanRepository().createIndoorNode(node('n4', 40));

      expect(stored('n4')['floor'], 4);
      expect(db.requestCount('GET building_floors'), 1);
    });

    test('uses the floor number the editor passes without a lookup',
        () async {
      await FloorPlanRepository()
          .createIndoorNode(node('n2', 20), floorNumber: 2);

      expect(stored('n2')['floor'], 2);
      expect(db.requestCount('GET building_floors'), 0);
    });

    test('a wrong floor on the node is replaced by the plan floor', () async {
      await FloorPlanRepository()
          .createIndoorNode(node('n3', 20).copyWith(floor: 7));

      expect(stored('n3')['floor'], 2);
    });

    test('nothing is saved when the plan floor is unknown', () async {
      for (final planId in [99, 12345]) {
        await expectLater(
          FloorPlanRepository().createIndoorNode(node('x$planId', planId)),
          throwsA(isA<RepositoryException>()),
        );
      }
      await expectLater(
        FloorPlanRepository()
            .createIndoorNode(const IndoorNodeModel(id: 'no-plan')),
        throwsA(isA<RepositoryException>()),
      );
      expect(db.tables['indoor_nodes'], isEmpty);
      expect(db.requestCount('POST indoor_nodes'), 0);
    });
  });

  group('updateIndoorNode', () {
    test('corrects a floor 2 node that was stored with floor 1', () async {
      db.tables['indoor_nodes']!.add(
          {'id': 'old', 'floor_plan_id': 20, 'building_id': 1, 'floor': 1});
      final loaded = IndoorNodeModel.fromJson(stored('old'));

      final saved = await FloorPlanRepository()
          .updateIndoorNode(loaded.copyWith(name: 'Hallway'));

      expect(stored('old')['floor'], 2);
      expect(stored('old')['name'], 'Hallway');
      expect(saved.floor, 2);
    });

    test('uses the floor number the editor passes', () async {
      db.tables['indoor_nodes']!.add(
          {'id': 'old', 'floor_plan_id': 40, 'building_id': 1, 'floor': 1});

      await FloorPlanRepository().updateIndoorNode(
          IndoorNodeModel.fromJson(stored('old')),
          floorNumber: 4);

      expect(stored('old')['floor'], 4);
      expect(db.requestCount('GET building_floors'), 0);
    });
  });
}
