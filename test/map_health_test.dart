import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:um_ar_admin/core/utils/map_health.dart';
import 'package:um_ar_admin/domain/models/building_model.dart';
import 'package:um_ar_admin/domain/models/facility_model.dart';
import 'package:um_ar_admin/domain/models/floor_plan_model.dart';
import 'package:um_ar_admin/domain/models/indoor_edge_model.dart';
import 'package:um_ar_admin/domain/models/indoor_node_model.dart';
import 'package:um_ar_admin/domain/models/outdoor_edge_model.dart';
import 'package:um_ar_admin/domain/models/outdoor_node_model.dart';
import 'package:um_ar_admin/domain/models/room_model.dart';
import 'package:um_ar_admin/presentation/screens/floor_plans/map_health_dialog.dart';

/// A small, healthy campus: building 1 with two floors joined by linked
/// stairs, one entrance paired with outdoor node o1, and room 5 behind door
/// node d2 on floor 2. Outdoor path o1 – o2 – o3. Plans use the default
/// scale (0.05 m/px), so each 100 px indoor edge is 5 m.
class World {
  var buildings = <BuildingModel>[
    const BuildingModel(id: 1, name: 'B1'),
  ];
  var plans = <FloorPlanModel>[
    const FloorPlanModel(id: 10, buildingId: 1, floorNumber: 1),
    const FloorPlanModel(id: 11, buildingId: 1, floorNumber: 2),
  ];
  var nodes = <IndoorNodeModel>[
    const IndoorNodeModel(
        id: 'e1',
        floorPlanId: 10,
        buildingId: 1,
        label: 'entrance',
        isEntrance: true,
        outdoorNodeId: 'o1',
        x: 0,
        y: 0),
    const IndoorNodeModel(
        id: 'c1', floorPlanId: 10, buildingId: 1, label: 'pathway', x: 100, y: 0),
    const IndoorNodeModel(
        id: 's1',
        floorPlanId: 10,
        buildingId: 1,
        label: 'stairs',
        stairGroup: 'G',
        stairDirection: 'up',
        stairLinkNodeId: 's2',
        x: 200,
        y: 0),
    const IndoorNodeModel(
        id: 's2',
        floorPlanId: 11,
        buildingId: 1,
        label: 'stairs',
        stairGroup: 'G',
        stairDirection: 'down',
        stairLinkNodeId: 's1',
        x: 200,
        y: 0),
    const IndoorNodeModel(
        id: 'd2',
        floorPlanId: 11,
        buildingId: 1,
        label: 'pathway',
        linkedRoomId: '5',
        linkedTable: 'rooms',
        x: 300,
        y: 0),
  ];
  var edges = <IndoorEdgeModel>[
    const IndoorEdgeModel(
        id: '1', fromNode: 'e1', toNode: 'c1', floorPlanId: 10, weight: 100),
    const IndoorEdgeModel(
        id: '2', fromNode: 'c1', toNode: 's1', floorPlanId: 10, weight: 100),
    const IndoorEdgeModel(
        id: '3', fromNode: 's2', toNode: 'd2', floorPlanId: 11, weight: 100),
  ];
  var rooms = <RoomModel>[
    const RoomModel(id: 5, buildingId: 1, roomname: 'Lab 1'),
  ];
  var facilities = <FacilityModel>[];
  var outdoor = <OutdoorNodeModel>[
    const OutdoorNodeModel(
        id: 'o1',
        lat: 7.0,
        lng: 125.0,
        isEntrance: true,
        buildingId: '1',
        indoorNodeId: 'e1'),
    const OutdoorNodeModel(id: 'o2', lat: 7.0002, lng: 125.0),
    const OutdoorNodeModel(id: 'o3', lat: 7.0004, lng: 125.0),
  ];
  var outdoorEdges = <OutdoorEdgeModel>[
    const OutdoorEdgeModel(id: 'a', fromNode: 'o1', toNode: 'o2', weight: 22),
    const OutdoorEdgeModel(id: 'b', fromNode: 'o2', toNode: 'o3', weight: 22),
  ];

  MapHealthInput get input => MapHealthInput(
        buildings: buildings,
        plans: plans,
        indoorNodes: nodes,
        indoorEdges: edges,
        rooms: rooms,
        facilities: facilities,
        outdoorNodes: outdoor,
        outdoorEdges: outdoorEdges,
      );

  /// Replaces node [id] with [change] applied.
  void node(String id, IndoorNodeModel Function(IndoorNodeModel) change) =>
      nodes = [for (final n in nodes) n.id == id ? change(n) : n];

  /// Replaces node [id] with [replacement] (for clearing fields, which
  /// copyWith can't do).
  void setNode(String id, IndoorNodeModel replacement) =>
      nodes = [for (final n in nodes) n.id == id ? replacement : n];
}

List<String> codes(List<HealthProblem> problems) =>
    [for (final p in problems) p.code];

IndoorNodeModel stairs(String id, int plan,
        {String? group, String? dir, String? link, String label = 'stairs'}) =>
    IndoorNodeModel(
        id: id,
        floorPlanId: plan,
        buildingId: 1,
        label: label,
        stairGroup: group,
        stairDirection: dir,
        stairLinkNodeId: link,
        x: 500,
        y: 500);

void main() {
  test('the healthy fixture has no problems at all', () {
    final report = checkMapHealth(World().input);
    expect(report.problems, isEmpty, reason: report.problems.join('\n'));
    expect(healthSummary(report.problems), 'No problems found');
  });

  group('1. rooms and facilities with no navigable node', () {
    test('passes when the room has a reachable door node', () {
      expect(checkRoomsWithoutNodes(World().input), isEmpty);
    });

    test('a room with no node at all is an error', () {
      final w = World()
        ..rooms.add(const RoomModel(id: 6, buildingId: 1, roomname: 'Office'));
      final p = checkRoomsWithoutNodes(w.input).single;
      expect(p.code, 'room_no_node');
      expect(p.isError, isTrue);
      expect(p.ids, ['6']);
      expect(p.target, HealthTarget.room);
      expect(p.message, contains('"Office"'));
    });

    test('a facility with no node is an error', () {
      final w = World()
        ..facilities.add(
            const FacilityModel(id: 7, buildingId: 1, roomname: 'Clinic'));
      expect(codes(checkRoomsWithoutNodes(w.input)), ['facility_no_node']);
    });

    test('a room linked only to an informational node is an error', () {
      final w = World()
        ..rooms.add(const RoomModel(id: 6, buildingId: 1, roomname: 'Office'))
        ..nodes.add(const IndoorNodeModel(
            id: 'i1',
            floorPlanId: 10,
            buildingId: 1,
            label: 'room',
            isNavigable: false,
            linkedRoomId: '6',
            linkedTable: 'rooms'));
      final p = checkRoomsWithoutNodes(w.input).single;
      expect(p.code, 'room_no_navigable_node');
      expect(p.ids, ['i1']);
      expect(p.floorPlanId, 10);
    });

    test('a room whose door no route reaches is an error', () {
      final w = World()..edges.removeWhere((e) => e.id == '3');
      expect(codes(checkRoomsWithoutNodes(w.input)), ['room_unreachable']);
    });

    test('rooms of buildings without floor plans are not checked', () {
      final w = World()
        ..rooms.add(const RoomModel(id: 8, buildingId: 2, roomname: 'Gym'));
      expect(checkRoomsWithoutNodes(w.input), isEmpty);
    });
  });

  group('2. nodes linked to a deleted or inactive room', () {
    test('passes when every link points at an active room', () {
      expect(checkDanglingLinks(World().input), isEmpty);
    });

    test('a link to a missing room is a warning', () {
      final w = World()..rooms.clear();
      final p = checkDanglingLinks(w.input).single;
      expect(p.code, 'node_link_broken');
      expect(p.severity, HealthSeverity.warning);
      expect(p.ids, ['d2']);
      expect(p.buildingId, 1);
    });
  });

  group('3. whole-building connectivity', () {
    test('passes when every node is reachable through the stairs', () {
      expect(checkBuildingConnectivity(World().input), isEmpty);
    });

    test('a shared stair_group alone also joins the floors', () {
      final w = World()
        ..setNode('s1', stairs('s1', 10, group: 'g', dir: 'up'))
        ..setNode('s2', stairs('s2', 11, group: 'G', dir: 'down'));
      // Positions differ from the fixture, but s1–c1 still has an edge.
      expect(checkBuildingConnectivity(w.input), isEmpty);
    });

    test('lists the unreachable nodes per floor', () {
      final w = World()..edges.removeWhere((e) => e.id == '2');
      final problems = checkBuildingConnectivity(w.input);
      expect(codes(problems), ['unreachable_nodes', 'unreachable_nodes']);
      expect(problems[0].ids, ['s1']);
      expect(problems[0].floorPlanId, 10);
      expect(problems[0].message, startsWith('Floor 1: 1 of 3'));
      expect(problems[1].ids, ['d2', 's2']);
      expect(problems[1].floorPlanId, 11);
    });

    test('a one-way edge pointing back to the entrance does not reach', () {
      final w = World()
        ..edges = [
          for (final e in World().edges)
            e.id == '1'
                ? const IndoorEdgeModel(
                    id: '1',
                    fromNode: 'c1',
                    toNode: 'e1',
                    floorPlanId: 10,
                    weight: 100,
                    isTwoWay: false)
                : e,
        ];
      expect(checkBuildingConnectivity(w.input), isNotEmpty);
    });

    test('a building with no entrance and nothing reached is left to check 5',
        () {
      final w = World()
        ..setNode(
            'e1',
            const IndoorNodeModel(
                id: 'e1',
                floorPlanId: 10,
                buildingId: 1,
                label: 'pathway',
                x: 0,
                y: 0));
      expect(checkBuildingConnectivity(w.input), isEmpty);
      expect(codes(checkEntrances(w.input)), contains('building_no_entrance'));
    });
  });

  group('4. stairs and elevators', () {
    test('passes for linked stairs on two floors', () {
      expect(checkStairs(World().input), isEmpty);
    });

    test('no stair group is an error', () {
      final w = World()
        ..setNode('s1', stairs('s1', 10, dir: 'up', link: 's2'))
        ..setNode('s2', stairs('s2', 11, dir: 'down', link: 's1'));
      final c = codes(checkStairs(w.input));
      expect(c.where((x) => x == 'stair_no_group'), hasLength(2));
    });

    test('a direction but no link names the floor it should reach', () {
      final w = World()
        ..setNode('s1', stairs('s1', 10, group: 'G', dir: 'up'))
        ..setNode('s2', stairs('s2', 11, group: 'G', dir: 'down'));
      final problems = checkStairs(w.input);
      expect(codes(problems), ['stair_not_linked', 'stair_not_linked']);
      expect(problems.first.message, contains('Floor 2'));
    });

    test('Up stairs on the top floor have nowhere to go', () {
      final w = World()
        ..setNode('s2', stairs('s2', 11, group: 'G', dir: 'up'))
        ..setNode('s1', stairs('s1', 10, group: 'G', dir: 'up'));
      expect(
          checkStairs(w.input).map((p) => p.message),
          contains(contains('no floor above')));
    });

    test('a missing back-link is an error', () {
      final w = World()
        ..setNode('s2', stairs('s2', 11, group: 'G', dir: 'down'));
      final p = checkStairs(w.input)
          .firstWhere((p) => p.code == 'stair_backlink_missing');
      expect(p.ids, ['s1', 's2']);
      expect(p.message, contains('does not link back'));
    });

    test('a link to a node that does not exist is an error', () {
      final w = World()
        ..setNode('s1', stairs('s1', 10, group: 'G', dir: 'up', link: 'zz'));
      expect(codes(checkStairs(w.input)), contains('stair_link_missing'));
    });

    test('a link on the same floor is an error, reported once', () {
      final w = World()
        ..nodes.addAll([
          stairs('t1', 10, group: 'T', dir: 'up', link: 't2'),
          stairs('t2', 10, group: 'T', dir: 'down', link: 't1'),
        ]);
      final c = codes(checkStairs(w.input));
      expect(c.where((x) => x == 'stair_same_floor'), hasLength(1));
    });

    test('an elevator with no group is an error', () {
      final w = World()..nodes.add(stairs('l1', 10, label: 'elevator'));
      expect(codes(checkStairs(w.input)), ['stair_no_group']);
      expect(checkStairs(w.input).single.message, startsWith('Elevator'));
    });

    test('an elevator group on one floor only is a warning', () {
      final w = World()
        ..nodes.add(stairs('l1', 10, label: 'elevator', group: 'LIFT'));
      final p = checkStairs(w.input).single;
      expect(p.code, 'stair_group_one_floor');
      expect(p.severity, HealthSeverity.warning);
    });
  });

  group('5. entrances and the outdoor pairing', () {
    test('passes when the entrance and its outdoor node point at each other',
        () {
      expect(checkEntrances(World().input), isEmpty);
    });

    test('a building with an indoor map but no entrance is an error', () {
      final w = World()
        ..setNode(
            'e1',
            const IndoorNodeModel(
                id: 'e1', floorPlanId: 10, buildingId: 1, label: 'pathway'))
        ..outdoor = [
          for (final o in World().outdoor)
            o.id == 'o1'
                ? const OutdoorNodeModel(id: 'o1', lat: 7.0, lng: 125.0)
                : o,
        ];
      final p = checkEntrances(w.input).single;
      expect(p.code, 'building_no_entrance');
      expect(p.isError, isTrue);
      expect(p.message, contains('5 navigation nodes'));
    });

    test('only a warning when the building is reached through another', () {
      final w = World()
        ..setNode(
            'e1',
            const IndoorNodeModel(
                id: 'e1',
                floorPlanId: 10,
                buildingId: 1,
                label: 'entrance',
                crossBuildingRef: 'B1_B2_LINK_F1'));
      final p = checkEntrances(w.input)
          .firstWhere((p) => p.code == 'building_no_entrance');
      expect(p.severity, HealthSeverity.warning);
    });

    test('a building with an indoor map but no floor plans says so', () {
      final w = World()..buildings.add(const BuildingModel(id: 2, name: 'B2'));
      final p = checkEntrances(w.input).single;
      expect(p.buildingId, 2);
      expect(p.message, contains('no floor plans'));
    });

    test('buildings without an indoor map are not checked', () {
      final w = World()
        ..buildings
            .add(const BuildingModel(id: 2, name: 'B2', hasIndoorMap: false));
      expect(checkEntrances(w.input), isEmpty);
    });

    test('an entrance with no outdoor_node_id is an error', () {
      final w = World()
        ..setNode(
            'e1',
            const IndoorNodeModel(
                id: 'e1',
                floorPlanId: 10,
                buildingId: 1,
                label: 'entrance',
                isEntrance: true))
        ..outdoor = [
          for (final o in World().outdoor)
            o.id == 'o1'
                ? const OutdoorNodeModel(id: 'o1', lat: 7.0, lng: 125.0)
                : o,
        ];
      expect(codes(checkEntrances(w.input)), ['entrance_no_outdoor']);
    });

    test('an outdoor node pointing back at a different node is an error', () {
      final w = World()
        ..outdoor = [
          for (final o in World().outdoor)
            o.id == 'o1'
                ? const OutdoorNodeModel(
                    id: 'o1',
                    lat: 7.0,
                    lng: 125.0,
                    isEntrance: true,
                    buildingId: '1',
                    indoorNodeId: 'c1')
                : o,
        ];
      final problems = checkEntrances(w.input);
      expect(codes(problems), ['entrance_link_mismatch', 'entrance_link_mismatch']);
      expect(problems.first.message, contains('links to c1'));
    });

    test('an outdoor node pointing at a deleted indoor node is an error', () {
      final w = World()
        ..outdoor.add(const OutdoorNodeModel(
            id: 'o9', isEntrance: true, buildingId: '1', indoorNodeId: 'gone'));
      expect(codes(checkEntrances(w.input)),
          ['outdoor_entrance_indoor_missing']);
    });
  });

  group('6. campus graph', () {
    test('passes for one connected path network', () {
      expect(checkCampusGraph(World().input), isEmpty);
    });

    test('an outdoor node with no edges is an error', () {
      final w = World()
        ..outdoor.add(const OutdoorNodeModel(id: 'o4', lat: 7.001, lng: 125.0));
      final p = checkCampusGraph(w.input).single;
      expect(p.code, 'campus_isolated');
      expect(p.ids, ['o4']);
      expect(p.buildingId, isNull);
    });

    test('separate pieces and an unreachable building are errors', () {
      final w = World()
        ..buildings.add(const BuildingModel(id: 2, name: 'B2'))
        ..outdoor.addAll(const [
          OutdoorNodeModel(
              id: 'o4',
              lat: 7.01,
              lng: 125.0,
              isEntrance: true,
              buildingId: '2'),
          OutdoorNodeModel(id: 'o5', lat: 7.0102, lng: 125.0),
        ])
        ..outdoorEdges.add(const OutdoorEdgeModel(
            id: 'c', fromNode: 'o4', toNode: 'o5', weight: 22));
      final problems = checkCampusGraph(w.input);
      expect(codes(problems), ['campus_pieces', 'building_unreachable_outdoor']);
      expect(problems[0].ids, ['o4', 'o5']);
      expect(problems[1].buildingId, 2);
      expect(problems[1].ids, ['o4']);
    });
  });

  group('7. indoor edges', () {
    test('passes for the fixture edges', () {
      expect(checkIndoorEdges(World().input), isEmpty);
    });

    test('zero or missing weight is an error', () {
      final w = World()
        ..edges.add(const IndoorEdgeModel(
            id: '9', fromNode: 'c1', toNode: 'e1', floorPlanId: 10, weight: 0))
        ..edges.removeWhere((e) => e.id == '1');
      expect(codes(checkIndoorEdges(w.input)), ['edge_zero_weight']);
    });

    test('a duplicate pair, either way round, is a warning', () {
      final w = World()
        ..edges.add(const IndoorEdgeModel(
            id: '9', fromNode: 'c1', toNode: 'e1', floorPlanId: 10, weight: 100));
      final p = checkIndoorEdges(w.input).single;
      expect(p.code, 'edge_duplicate');
      expect(p.severity, HealthSeverity.warning);
      expect(p.message, contains('2 edges'));
    });

    test('an edge between two floors is an error', () {
      final w = World()
        ..edges.add(const IndoorEdgeModel(
            id: '9', fromNode: 'c1', toNode: 'd2', floorPlanId: 10, weight: 50));
      final p = checkIndoorEdges(w.input).single;
      expect(p.code, 'edge_cross_floor');
      expect(p.message, contains('Floor 1 and Floor 2'));
    });

    test('a cross-building edge is allowed between floors', () {
      final w = World()
        ..plans.add(const FloorPlanModel(id: 20, buildingId: 2, floorNumber: 1))
        ..nodes.add(const IndoorNodeModel(
            id: 'x2', floorPlanId: 20, buildingId: 2, label: 'entrance'))
        ..edges.add(const IndoorEdgeModel(
            id: '9', fromNode: 'c1', toNode: 'x2', floorPlanId: 10, weight: 50));
      expect(checkIndoorEdges(w.input), isEmpty);
    });

    test('an edge to a missing node is an error', () {
      final w = World()
        ..edges.add(const IndoorEdgeModel(
            id: '9', fromNode: 'c1', toNode: 'gone', floorPlanId: 10, weight: 5));
      final p = checkIndoorEdges(w.input).single;
      expect(p.code, 'edge_missing_node');
      expect(p.message, contains('gone'));
    });

    test('an edge to an inactive node is a warning', () {
      final w = World()..node('c1', (n) => n.copyWith(isActive: false));
      final problems = checkIndoorEdges(w.input);
      expect(codes(problems), ['edge_inactive_node', 'edge_inactive_node']);
      expect(problems.every((p) => !p.isError), isTrue);
    });

    test('two nodes at the same spot make a zero-length edge', () {
      final w = World()..node('c1', (n) => n.copyWith(x: 0, y: 0));
      expect(codes(checkIndoorEdges(w.input)), ['edge_zero_length']);
    });

    test('an edge over the limit is a warning', () {
      final problems = checkIndoorEdges(World().input,
          limits: const MapHealthLimits(maxIndoorEdgeM: 4));
      expect(codes(problems), everyElement('edge_too_long'));
      expect(problems, hasLength(3));
      expect(problems.first.message, contains('5.0 m'));
    });
  });

  group('7. campus edges', () {
    test('passes for the fixture edges', () {
      expect(checkOutdoorEdges(World().input), isEmpty);
    });

    test('zero weight, missing node and duplicate are reported', () {
      final w = World()
        ..outdoorEdges.addAll(const [
          OutdoorEdgeModel(id: 'z', fromNode: 'o2', toNode: 'o1', weight: 0),
          OutdoorEdgeModel(id: 'm', fromNode: 'o3', toNode: 'gone', weight: 5),
        ]);
      expect(
          codes(checkOutdoorEdges(w.input)),
          unorderedEquals([
            'outdoor_edge_zero_weight',
            'outdoor_edge_missing_node',
            'outdoor_edge_duplicate',
          ]));
    });

    test('zero length and over the limit are reported', () {
      final w = World()
        ..outdoor.add(const OutdoorNodeModel(id: 'o4', lat: 7.0, lng: 125.0))
        ..outdoorEdges.add(const OutdoorEdgeModel(
            id: 'z', fromNode: 'o1', toNode: 'o4', weight: 1));
      expect(codes(checkOutdoorEdges(w.input)), ['outdoor_edge_zero_length']);
      expect(
          codes(checkOutdoorEdges(World().input,
              limits: const MapHealthLimits(maxOutdoorEdgeM: 10))),
          ['outdoor_edge_too_long', 'outdoor_edge_too_long']);
    });
  });

  group('8. real length vs map length', () {
    IndoorEdgeModel measured(double m) => IndoorEdgeModel(
        id: '1',
        fromNode: 'e1',
        toNode: 'c1',
        floorPlanId: 10,
        weight: 100,
        realLengthM: m);

    test('passes within 25 percent of the 5 m map length', () {
      final w = World()..edges[0] = measured(5.5);
      expect(checkIndoorEdges(w.input), isEmpty);
    });

    test('a real length twice the map length is a warning', () {
      final w = World()..edges[0] = measured(10);
      final p = checkIndoorEdges(w.input).single;
      expect(p.code, 'edge_real_length');
      expect(p.severity, HealthSeverity.warning);
      expect(p.message, contains('100% longer'));
    });
  });

  group('report', () {
    test('problems are grouped by building, errors first', () {
      final w = World()
        ..rooms.clear()
        ..outdoor.add(const OutdoorNodeModel(id: 'o4', lat: 7.001, lng: 125.0))
        ..edges.add(const IndoorEdgeModel(
            id: '9', fromNode: 'c1', toNode: 'e1', floorPlanId: 10, weight: 100));
      final report = checkMapHealth(w.input);
      expect(report.forBuilding(null).single.code, 'campus_isolated');
      final b1 = report.forBuilding(1);
      expect(b1.first.isError, isFalse,
          reason: 'only warnings in building 1 here');
      expect(codes(b1), unorderedEquals(['node_link_broken', 'edge_duplicate']));
      expect(healthSummary(report.problems), '1 error, 2 warnings');
      expect(healthSummary(b1), '0 errors, 2 warnings');
    });

    test('the copied text has a header and one line per problem', () {
      final w = World()
        ..outdoor.add(const OutdoorNodeModel(id: 'o4', lat: 7.001, lng: 125.0))
        ..rooms.clear();
      final text = formatHealthReport(
        checkMapHealth(w.input).problems,
        sectionName: (id) => id == null ? 'Campus' : 'Building $id',
        generatedAt: DateTime(2026, 12, 9, 14, 3),
      );
      expect(
          text,
          'UM AR map health report\n'
          'Generated 2026-12-09 14:03\n'
          '1 error, 1 warning\n'
          '\n'
          '== Campus (1 error, 0 warnings) ==\n'
          '[ERROR] campus_isolated: 1 outdoor node has no edges: o4.\n'
          '\n'
          '== Building 1 (0 errors, 1 warning) ==\n'
          '[WARNING] node_link_broken: Node d2 (Floor 2) is linked to a room '
          '(#5) that is deleted or inactive.\n');
    });

    test('an empty report says no problems', () {
      expect(formatHealthReport(const [], sectionName: (_) => ''),
          'UM AR map health report\nNo problems found\n');
    });
  });

  group('newEdgeProblem (editor guards)', () {
    const existing = [('a', 'b')];

    test('allows a new pair with a length', () {
      expect(
          newEdgeProblem(
              fromId: 'a', toId: 'c', length: 12, existing: existing),
          isNull);
    });

    test('refuses the same pair in either direction', () {
      expect(
          newEdgeProblem(fromId: 'b', toId: 'a', length: 12, existing: existing),
          contains('already joined by an edge'));
    });

    test('refuses a zero-length edge', () {
      expect(
          newEdgeProblem(
              fromId: 'a', toId: 'c', length: 0, existing: existing, unit: 'm'),
          'Nodes a and c are at the same spot (0 m apart). Move one of them '
          'before joining them with an edge.');
    });

    test('refuses when a position is missing', () {
      expect(
          newEdgeProblem(
              fromId: 'a', toId: 'c', length: null, existing: existing),
          contains('has no position'));
    });
  });

  group('UI', () {
    test('Open goes to the right screen', () {
      const node = HealthProblem(
          severity: HealthSeverity.error,
          code: 'x',
          message: 'm',
          ids: ['n 1'],
          target: HealthTarget.indoorNode,
          floorPlanId: 10);
      expect(healthProblemRoute(node), '/floor-plans/10/edit?node=n+1');
      expect(
          healthProblemRoute(const HealthProblem(
              severity: HealthSeverity.error,
              code: 'x',
              message: 'm',
              ids: ['5'],
              target: HealthTarget.room,
              buildingId: 1)),
          '/rooms?building=1');
      expect(
          healthProblemRoute(const HealthProblem(
              severity: HealthSeverity.error,
              code: 'x',
              message: 'm',
              ids: ['n1'],
              target: HealthTarget.indoorNode)),
          isNull,
          reason: 'no floor plan to open');
    });

    testWidgets('the dialog lists problems, copies the report and opens one',
        (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));

      final w = World()..edges.removeWhere((e) => e.id == '3');
      final problems = checkMapHealth(w.input).problems;
      String? opened = 'not closed';
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => MapHealthChip(
              problems: problems,
              onTap: () async {
                opened = await MapHealthDialog.show(context,
                    title: 'Map health: B1',
                    problems: problems,
                    sectionName: (id) => 'B$id');
              },
            ),
          ),
        ),
      ));
      expect(find.text('2 errors, 0 warnings'), findsOneWidget);

      await tester.tap(find.byType(MapHealthChip));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('map_health_summary')), findsOneWidget);
      expect(find.textContaining('cannot be reached'), findsNWidgets(1));

      await tester.tap(find.text('Copy report'));
      await tester.pumpAndSettle();
      expect(copied, startsWith('UM AR map health report'));
      expect(copied, contains('[ERROR] room_unreachable'));

      await tester.tap(find.text('Open node').first);
      await tester.pumpAndSettle();
      expect(opened, startsWith('/floor-plans/11/edit?node='));
    });
  });
}
