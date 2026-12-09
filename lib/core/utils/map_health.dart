import 'package:latlong2/latlong.dart';

import '../../data/repositories/indoor_link_cleanup.dart';
import '../../domain/models/building_model.dart';
import '../../domain/models/facility_model.dart';
import '../../domain/models/floor_plan_model.dart';
import '../../domain/models/indoor_edge_model.dart';
import '../../domain/models/indoor_node_model.dart';
import '../../domain/models/outdoor_edge_model.dart';
import '../../domain/models/outdoor_node_model.dart';
import '../../domain/models/room_model.dart';
import 'entrance_links.dart';
import 'floor_scale.dart';
import 'pillar_nodes.dart';
import 'stair_links.dart';

/// Read-only "map health" checks over the indoor and campus graphs. Every
/// function here is pure: it takes plain model lists (a [MapHealthInput]) and
/// returns [HealthProblem]s, so it can be tested without Supabase.

enum HealthSeverity { error, warning }

/// What [HealthProblem.ids] are, so the UI can open them.
enum HealthTarget { indoorNode, room, facility, outdoorNode, building }

class HealthProblem {
  final HealthSeverity severity;

  /// Stable machine-readable name, e.g. `stair_not_linked`.
  final String code;

  /// Short plain-English description.
  final String message;

  /// The ids involved, of kind [target].
  final List<String> ids;
  final HealthTarget? target;

  /// The building it belongs to; null for campus-wide problems.
  final int? buildingId;

  /// The floor plan of the first id, when [target] is an indoor node.
  final int? floorPlanId;

  const HealthProblem({
    required this.severity,
    required this.code,
    required this.message,
    this.ids = const [],
    this.target,
    this.buildingId,
    this.floorPlanId,
  });

  bool get isError => severity == HealthSeverity.error;

  @override
  String toString() => '[${isError ? 'ERROR' : 'WARNING'}] $code: $message';
}

/// Everything the checks look at. [rooms] and [facilities] are the active
/// rows only (as the repositories return them by default).
class MapHealthInput {
  final List<BuildingModel> buildings;
  final List<FloorPlanModel> plans;
  final List<IndoorNodeModel> indoorNodes;
  final List<IndoorEdgeModel> indoorEdges;
  final List<RoomModel> rooms;
  final List<FacilityModel> facilities;
  final List<OutdoorNodeModel> outdoorNodes;
  final List<OutdoorEdgeModel> outdoorEdges;

  MapHealthInput({
    this.buildings = const [],
    this.plans = const [],
    this.indoorNodes = const [],
    this.indoorEdges = const [],
    this.rooms = const [],
    this.facilities = const [],
    this.outdoorNodes = const [],
    this.outdoorEdges = const [],
  });

  late final Map<int, FloorPlanModel> plansById = {
    for (final p in plans)
      if (p.id != null) p.id!: p,
  };

  late final Map<String, IndoorNodeModel> indoorById = {
    for (final n in indoorNodes) n.id: n,
  };

  late final Map<String, OutdoorNodeModel> outdoorById = {
    for (final n in outdoorNodes) n.id: n,
  };

  /// Buildings with at least one floor plan.
  late final Set<int> buildingsWithPlans = {
    for (final p in plans)
      if (p.buildingId != null) p.buildingId!,
  };

  int? buildingOf(IndoorNodeModel n) => indoorNodeBuilding(n, plansById);

  int floorOf(IndoorNodeModel n) => indoorNodeFloor(n, plansById);
}

/// Length limits for the "very long edge" warnings, in metres.
class MapHealthLimits {
  final double maxIndoorEdgeM;
  final double maxOutdoorEdgeM;

  const MapHealthLimits({
    this.maxIndoorEdgeM = 40,
    this.maxOutdoorEdgeM = 100,
  });
}

// --- shared helpers -----------------------------------------------------

const String kElevatorLabel = 'elevator';

/// An active node routes can pass through.
bool _routable(IndoorNodeModel n) => n.isActive && isRouteNode(n);

bool _isStairOrElevator(IndoorNodeModel n) =>
    n.label == kStairsLabel || n.label == kElevatorLabel;

String? _trimmed(String? s) {
  final t = s?.trim() ?? '';
  return t.isEmpty ? null : t;
}

/// A door from outside into the building, as opposed to a room's door: the
/// node dialog stores both with `is_entrance`, but only a building entrance
/// can be paired with an outdoor node and has no room link of its own.
bool isBuildingEntrance(IndoorNodeModel n) =>
    isIndoorEntranceNode(n) &&
    n.isEntrance &&
    (_trimmed(n.outdoorNodeId) != null || _trimmed(n.linkedRoomId) == null);

/// "n12" or "Main Door (n12)".
String _nodeRef(IndoorNodeModel n) {
  final name = _trimmed(n.entranceLabel) ?? _trimmed(n.name);
  return name == null ? n.id : '$name (${n.id})';
}

String _outdoorRef(OutdoorNodeModel n) {
  final name = _trimmed(n.entranceLabel) ?? _trimmed(n.name);
  return name == null ? n.id : '$name (${n.id})';
}

/// "a, b, c" with at most [max] shown.
String _list(Iterable<String> ids, {int max = 10}) {
  final all = ids.toList();
  if (all.length <= max) return all.join(', ');
  return '${all.take(max).join(', ')} and ${all.length - max} more';
}

String _plural(int n, String one, [String? many]) =>
    '$n ${n == 1 ? one : (many ?? '${one}s')}';

double? _pixelGap(IndoorNodeModel a, IndoorNodeModel b) =>
    nodePixelDistance(a, b);

/// Ignores direction: (a, b) and (b, a) give the same key.
String _pairKey(String a, String b) =>
    a.compareTo(b) <= 0 ? '$a\u0000$b' : '$b\u0000$a';

List<HealthProblem> _dedupe(List<HealthProblem> problems) {
  final seen = <String>{};
  return [
    for (final p in problems)
      if (seen.add('${p.code}|${([...p.ids]..sort()).join(',')}')) p,
  ];
}

// --- reachability (shared by checks 1 and 3) -----------------------------

/// Ids of the active navigation nodes that can be reached from some building
/// entrance, across floors and buildings. Floors are joined by stairs links
/// (`stair_link_node_id`) and by stairs/elevator nodes of one building
/// sharing a `stair_group` (ignoring case, as the user app does). Edges are
/// followed in their direction; two-way edges both ways.
Set<String> reachableFromEntrances(MapHealthInput input) {
  final adj = <String, Set<String>>{};
  void link(String a, String b) => (adj[a] ??= {}).add(b);

  final routable = {
    for (final n in input.indoorNodes)
      if (_routable(n)) n.id: n,
  };
  for (final e in input.indoorEdges) {
    if (!e.isActive) continue;
    if (!routable.containsKey(e.fromNode) || !routable.containsKey(e.toNode)) {
      continue;
    }
    link(e.fromNode, e.toNode);
    if (e.isTwoWay) link(e.toNode, e.fromNode);
  }
  final groups = <String, List<String>>{};
  for (final n in routable.values) {
    final partner = _trimmed(n.stairLinkNodeId);
    if (partner != null && routable.containsKey(partner)) {
      link(n.id, partner);
      link(partner, n.id);
    }
    final group = _trimmed(n.stairGroup);
    if (group != null && _isStairOrElevator(n)) {
      (groups['${input.buildingOf(n)}|${group.toLowerCase()}'] ??= [])
          .add(n.id);
    }
  }
  for (final members in groups.values) {
    for (final a in members) {
      for (final b in members) {
        if (a != b) link(a, b);
      }
    }
  }

  final seen = <String>{};
  final stack = [
    for (final n in routable.values)
      if (isBuildingEntrance(n)) n.id,
  ];
  seen.addAll(stack);
  while (stack.isNotEmpty) {
    final u = stack.removeLast();
    for (final v in adj[u] ?? const <String>{}) {
      if (seen.add(v)) stack.add(v);
    }
  }
  return seen;
}

// --- 1. rooms / facilities with no navigable node -------------------------

/// Rooms and facilities (in buildings with floor plans) that no navigation
/// node is linked to, or whose door nodes can't be reached from an entrance.
List<HealthProblem> checkRoomsWithoutNodes(MapHealthInput input) {
  final reachable = reachableFromEntrances(input);
  final problems = <HealthProblem>[];

  void check({
    required String id,
    required String table,
    required String name,
    required int? buildingId,
    required HealthTarget target,
  }) {
    if (buildingId == null || !input.buildingsWithPlans.contains(buildingId)) {
      return;
    }
    final linked = [
      for (final n in input.indoorNodes)
        if (n.isActive &&
            n.linkedRoomId == id &&
            (n.linkedTable ?? 'rooms') == table)
          n,
    ];
    final kind = table == 'rooms' ? 'Room' : 'Facility';
    if (linked.isEmpty) {
      problems.add(HealthProblem(
        severity: HealthSeverity.error,
        code: '${table == 'rooms' ? 'room' : 'facility'}_no_node',
        message: '$kind "$name" has no node on any floor plan, so it cannot '
            'be found or routed to.',
        ids: [id],
        target: target,
        buildingId: buildingId,
      ));
      return;
    }
    final doors = linked.where(_routable).toList();
    if (doors.isEmpty) {
      problems.add(HealthProblem(
        severity: HealthSeverity.error,
        code: '${table == 'rooms' ? 'room' : 'facility'}_no_navigable_node',
        message: '$kind "$name" is linked only to informational nodes '
            '(${_list(linked.map((n) => n.id))}). Link a navigation node '
            '(its door) so routes can end there.',
        ids: [for (final n in linked) n.id],
        target: HealthTarget.indoorNode,
        buildingId: buildingId,
        floorPlanId: linked.first.floorPlanId,
      ));
      return;
    }
    if (!doors.any((n) => reachable.contains(n.id))) {
      problems.add(HealthProblem(
        severity: HealthSeverity.error,
        code: '${table == 'rooms' ? 'room' : 'facility'}_unreachable',
        message: '$kind "$name" has a door node '
            '(${_list(doors.map((n) => n.id))}) but no route reaches it from '
            'a building entrance.',
        ids: [for (final n in doors) n.id],
        target: HealthTarget.indoorNode,
        buildingId: buildingId,
        floorPlanId: doors.first.floorPlanId,
      ));
    }
  }

  for (final r in input.rooms) {
    if (r.id == null) continue;
    check(
      id: r.id.toString(),
      table: 'rooms',
      name: r.roomname,
      buildingId: r.buildingId,
      target: HealthTarget.room,
    );
  }
  for (final f in input.facilities) {
    if (f.id == null) continue;
    check(
      id: f.id.toString(),
      table: 'facilities',
      name: _trimmed(f.roomname) ?? _trimmed(f.roomNumber) ?? '#${f.id}',
      buildingId: f.buildingId,
      target: HealthTarget.facility,
    );
  }
  return problems;
}

// --- 2. nodes linked to a deleted or inactive room -----------------------

/// Reuses [danglingLinkedNodes].
List<HealthProblem> checkDanglingLinks(MapHealthInput input) => [
      for (final n in danglingLinkedNodes(
          input.indoorNodes.where((n) => n.isActive),
          input.rooms,
          input.facilities))
        HealthProblem(
          severity: HealthSeverity.warning,
          code: 'node_link_broken',
          message: 'Node ${_nodeRef(n)} (Floor ${input.floorOf(n)}) is linked '
              'to a ${n.linkedTable == 'facilities' ? 'facility' : 'room'} '
              '(#${n.linkedRoomId}) that is deleted or inactive.',
          ids: [n.id],
          target: HealthTarget.indoorNode,
          buildingId: input.buildingOf(n),
          floorPlanId: n.floorPlanId,
        ),
    ];

// --- 3. whole-building connectivity --------------------------------------

/// Per floor, the navigation nodes no building entrance can reach. A
/// building where nothing is reachable and that has no entrance is left to
/// [checkEntrances], which reports the missing entrance.
List<HealthProblem> checkBuildingConnectivity(MapHealthInput input) {
  final reachable = reachableFromEntrances(input);
  final byBuilding = <int?, List<IndoorNodeModel>>{};
  for (final n in input.indoorNodes) {
    if (_routable(n)) (byBuilding[input.buildingOf(n)] ??= []).add(n);
  }
  final problems = <HealthProblem>[];
  for (final MapEntry(key: building, value: nodes) in byBuilding.entries) {
    final reached = nodes.where((n) => reachable.contains(n.id)).length;
    if (reached == 0 && !nodes.any(isBuildingEntrance)) continue;
    final byPlan = <int?, List<IndoorNodeModel>>{};
    for (final n in nodes) {
      if (!reachable.contains(n.id)) (byPlan[n.floorPlanId] ??= []).add(n);
    }
    final plans = byPlan.keys.toList()
      ..sort((a, b) => (input.plansById[a]?.floorNumber ?? 0)
          .compareTo(input.plansById[b]?.floorNumber ?? 0));
    for (final plan in plans) {
      final lost = byPlan[plan]!..sort((a, b) => a.id.compareTo(b.id));
      final onFloor = nodes.where((n) => n.floorPlanId == plan).length;
      problems.add(HealthProblem(
        severity: HealthSeverity.error,
        code: 'unreachable_nodes',
        message: 'Floor ${input.floorOf(lost.first)}: ${lost.length} of '
            '$onFloor navigation nodes cannot be reached from a building '
            'entrance: ${_list(lost.map((n) => n.id))}. Add edges or a stairs '
            'link to join them.',
        ids: [for (final n in lost) n.id],
        target: HealthTarget.indoorNode,
        buildingId: building,
        floorPlanId: plan,
      ));
    }
  }
  return problems;
}

// --- 4. stairs and elevators ----------------------------------------------

List<HealthProblem> checkStairs(MapHealthInput input) {
  final problems = <HealthProblem>[];
  final nodes = input.indoorNodes
      .where((n) => n.isActive && _isStairOrElevator(n))
      .toList()
    ..sort((a, b) => a.id.compareTo(b.id));

  HealthProblem problem(
    IndoorNodeModel n,
    String code,
    String message, {
    HealthSeverity severity = HealthSeverity.error,
    List<String>? ids,
  }) =>
      HealthProblem(
        severity: severity,
        code: code,
        message: message,
        ids: ids ?? [n.id],
        target: HealthTarget.indoorNode,
        buildingId: input.buildingOf(n),
        floorPlanId: n.floorPlanId,
      );

  String what(IndoorNodeModel n) =>
      '${n.label == kElevatorLabel ? 'Elevator' : 'Stairs'} ${_nodeRef(n)} '
      '(Floor ${input.floorOf(n)})';

  final groups = <String, List<IndoorNodeModel>>{};
  for (final n in nodes) {
    final group = _trimmed(n.stairGroup);
    if (group == null) {
      problems.add(problem(n, 'stair_no_group',
          '${what(n)} has no stair group, so the user app cannot use it to '
          'change floors.'));
    } else {
      (groups['${input.buildingOf(n)}|${group.toLowerCase()}'] ??= []).add(n);
    }
    if (n.label != kStairsLabel) continue;

    final direction = n.stairDirection;
    final link = _trimmed(n.stairLinkNodeId);
    if (oppositeStairDirection(direction) == null) {
      if (link == null) {
        problems.add(problem(n, 'stair_no_direction',
            '${what(n)} has no direction (Up or Down), so it cannot be linked '
            'to the next floor.',
            severity: HealthSeverity.warning));
      }
    } else if (link == null) {
      final building = input.buildingOf(n);
      final next = adjacentStairFloor(
          input.plans.where((p) => p.buildingId == building),
          input.floorOf(n),
          direction);
      problems.add(problem(
          n,
          'stair_not_linked',
          next == null
              ? '${what(n)} goes ${direction == kStairUp ? 'Up' : 'Down'} '
                  'but this building has no floor '
                  '${direction == kStairUp ? 'above' : 'below'} it.'
              : '${what(n)} goes ${direction == kStairUp ? 'Up' : 'Down'} '
                  'but is not linked to stairs on Floor ${next.floorNumber}.'));
    }
    if (link == null) continue;

    final partner = input.indoorById[link];
    if (partner == null) {
      problems.add(problem(n, 'stair_link_missing',
          '${what(n)} is linked to node $link, which does not exist.'));
      continue;
    }
    final back = _trimmed(partner.stairLinkNodeId);
    if (back != n.id) {
      problems.add(problem(
          n,
          'stair_backlink_missing',
          '${what(n)} links to ${partner.id}, but ${partner.id} '
              '${back == null ? 'does not link back' : 'links to $back instead'}.',
          ids: [n.id, partner.id]));
    }
    if (input.buildingOf(partner) != input.buildingOf(n)) {
      problems.add(problem(n, 'stair_other_building',
          '${what(n)} is linked to ${partner.id}, which is in another '
          'building.',
          ids: [n.id, partner.id]));
    } else if (input.floorOf(partner) == input.floorOf(n)) {
      problems.add(problem(n, 'stair_same_floor',
          '${what(n)} is linked to ${partner.id} on the same floor. Stairs '
          'link to the floor above or below.',
          ids: [n.id, partner.id]));
    }
  }

  for (final members in groups.values) {
    final floors = {for (final n in members) input.floorOf(n)};
    if (floors.length >= 2) continue;
    problems.add(problem(
        members.first,
        'stair_group_one_floor',
        'Stair group "${_trimmed(members.first.stairGroup)}" is only on Floor '
            '${floors.first} (${_list(members.map((n) => n.id))}). Give the '
            'stairs or elevator on the next floor the same group.',
        severity: HealthSeverity.warning,
        ids: [for (final n in members) n.id]));
  }
  return _dedupe(problems);
}

// --- 5. entrances and the outdoor pairing ----------------------------------

List<HealthProblem> checkEntrances(MapHealthInput input) {
  final problems = <HealthProblem>[];
  final active = input.indoorNodes.where((n) => n.isActive).toList();

  for (final b in input.buildings) {
    final id = b.id;
    if (id == null || !b.isActive || !b.hasIndoorMap) continue;
    final inBuilding = [
      for (final n in active)
        if (input.buildingOf(n) == id) n,
    ];
    if (inBuilding.any(isBuildingEntrance)) continue;
    final navCount = inBuilding.where(_routable).length;
    final crossLinked =
        inBuilding.any((n) => _trimmed(n.crossBuildingRef) != null);
    final String message;
    if (!input.buildingsWithPlans.contains(id)) {
      message = 'This building is marked as having an indoor map but has no '
          'floor plans yet.';
    } else if (crossLinked) {
      message = 'No building entrance node: this building is reached only '
          'through a connection to another building.';
    } else {
      message = 'No building entrance node (an entrance navigation node with '
          '"Is Building Entrance" on), so none of its '
          '${_plural(navCount, 'navigation node')} can be reached from '
          'outside.';
    }
    problems.add(HealthProblem(
      severity: crossLinked ? HealthSeverity.warning : HealthSeverity.error,
      code: 'building_no_entrance',
      message: message,
      ids: [id.toString()],
      target: HealthTarget.building,
      buildingId: id,
    ));
  }

  for (final n in active.where(isBuildingEntrance)) {
    final building = input.buildingOf(n);
    final outdoorId = _trimmed(n.outdoorNodeId);
    final where = 'Entrance ${_nodeRef(n)} (Floor ${input.floorOf(n)})';
    if (outdoorId == null) {
      problems.add(HealthProblem(
        severity: HealthSeverity.error,
        code: 'entrance_no_outdoor',
        message: '$where has no outdoor node linked, so outdoor routes cannot '
            'lead into it.',
        ids: [n.id],
        target: HealthTarget.indoorNode,
        buildingId: building,
        floorPlanId: n.floorPlanId,
      ));
      continue;
    }
    final outdoor = input.outdoorById[outdoorId];
    if (outdoor == null || !outdoor.isActive) {
      problems.add(HealthProblem(
        severity: HealthSeverity.error,
        code: 'entrance_outdoor_missing',
        message: '$where links to outdoor node $outdoorId, which '
            '${outdoor == null ? 'does not exist' : 'is inactive'}.',
        ids: [n.id],
        target: HealthTarget.indoorNode,
        buildingId: building,
        floorPlanId: n.floorPlanId,
      ));
      continue;
    }
    final back = _trimmed(outdoor.indoorNodeId);
    if (back != n.id) {
      problems.add(HealthProblem(
        severity: HealthSeverity.error,
        code: 'entrance_link_mismatch',
        message: '$where links to outdoor node ${_outdoorRef(outdoor)}, but '
            'that outdoor node '
            '${back == null ? 'links to no indoor node' : 'links to $back'}.',
        ids: [n.id],
        target: HealthTarget.indoorNode,
        buildingId: building,
        floorPlanId: n.floorPlanId,
      ));
    }
  }

  for (final o in input.outdoorNodes) {
    final indoorId = _trimmed(o.indoorNodeId);
    if (!o.isActive || !o.isEntrance || indoorId == null) continue;
    final building = int.tryParse(o.buildingId ?? '');
    final target = input.indoorById[indoorId];
    if (target == null) {
      problems.add(HealthProblem(
        severity: HealthSeverity.error,
        code: 'outdoor_entrance_indoor_missing',
        message: 'Outdoor entrance ${_outdoorRef(o)} links to indoor node '
            '$indoorId, which does not exist.',
        ids: [o.id],
        target: HealthTarget.outdoorNode,
        buildingId: building,
      ));
      continue;
    }
    final back = _trimmed(target.outdoorNodeId);
    if (back != o.id) {
      problems.add(HealthProblem(
        severity: HealthSeverity.error,
        code: 'entrance_link_mismatch',
        message: 'Outdoor entrance ${_outdoorRef(o)} links to indoor node '
            '${_nodeRef(target)}, but that node '
            '${back == null ? 'links to no outdoor node' : 'links back to $back'}.',
        ids: [indoorId],
        target: HealthTarget.indoorNode,
        buildingId: building ?? input.buildingOf(target),
        floorPlanId: target.floorPlanId,
      ));
    }
  }
  return _dedupe(problems);
}

// --- 6. campus graph -------------------------------------------------------

/// Isolated outdoor nodes, separate pieces of the campus path network, and
/// buildings none of whose outdoor entrances are on the main piece (the one
/// holding the most building entrances).
List<HealthProblem> checkCampusGraph(MapHealthInput input) {
  final nodes = {
    for (final n in input.outdoorNodes)
      if (n.isActive) n.id: n,
  };
  if (nodes.isEmpty) return const [];
  final adj = <String, Set<String>>{for (final id in nodes.keys) id: {}};
  for (final e in input.outdoorEdges) {
    if (!e.isActive || e.fromNode == e.toNode) continue;
    if (!nodes.containsKey(e.fromNode) || !nodes.containsKey(e.toNode)) {
      continue;
    }
    adj[e.fromNode]!.add(e.toNode);
    adj[e.toNode]!.add(e.fromNode);
  }

  final problems = <HealthProblem>[];
  final isolated = [
    for (final id in nodes.keys)
      if (adj[id]!.isEmpty) id,
  ]..sort();
  if (isolated.isNotEmpty) {
    problems.add(HealthProblem(
      severity: HealthSeverity.error,
      code: 'campus_isolated',
      message: '${_plural(isolated.length, 'outdoor node')} '
          '${isolated.length == 1 ? 'has' : 'have'} no edges: '
          '${_list(isolated)}.',
      ids: isolated,
      target: HealthTarget.outdoorNode,
    ));
  }

  final pieces = <List<String>>[];
  final seen = <String>{};
  for (final start in nodes.keys) {
    if (adj[start]!.isEmpty || !seen.add(start)) continue;
    final piece = <String>[];
    final stack = [start];
    while (stack.isNotEmpty) {
      final u = stack.removeLast();
      piece.add(u);
      for (final v in adj[u]!) {
        if (seen.add(v)) stack.add(v);
      }
    }
    pieces.add(piece..sort());
  }
  if (pieces.isEmpty) return problems;

  int entrances(List<String> piece) =>
      piece.where((id) => nodes[id]!.isEntrance).length;
  pieces.sort((a, b) {
    final c = entrances(b).compareTo(entrances(a));
    return c != 0 ? c : b.length.compareTo(a.length);
  });
  final main = pieces.first.toSet();
  if (pieces.length > 1) {
    final others = [for (final p in pieces.skip(1)) ...p];
    problems.add(HealthProblem(
      severity: HealthSeverity.error,
      code: 'campus_pieces',
      message: 'The campus path network is in ${pieces.length} separate '
          'pieces. Nodes off the main piece: ${_list(others)}.',
      ids: others,
      target: HealthTarget.outdoorNode,
    ));
  }

  final entrancesByBuilding = <int, List<OutdoorNodeModel>>{};
  for (final n in nodes.values) {
    final b = int.tryParse(n.buildingId ?? '');
    if (n.isEntrance && b != null) (entrancesByBuilding[b] ??= []).add(n);
  }
  final activeBuildings = {
    for (final b in input.buildings)
      if (b.isActive && b.id != null) b.id!,
  };
  for (final MapEntry(key: building, value: doors)
      in entrancesByBuilding.entries) {
    if (input.buildings.isNotEmpty && !activeBuildings.contains(building)) {
      continue;
    }
    if (doors.any((n) => main.contains(n.id))) continue;
    final ids = [for (final n in doors) n.id]..sort();
    problems.add(HealthProblem(
      severity: HealthSeverity.error,
      code: 'building_unreachable_outdoor',
      message: 'None of this building\'s outdoor entrances (${_list(ids)}) '
          'can be reached from the main campus path network.',
      ids: ids,
      target: HealthTarget.outdoorNode,
      buildingId: building,
    ));
  }
  return problems;
}

// --- 7 + 8. edges ------------------------------------------------------------

/// Indoor edges: missing or inactive ends, zero weight or length, duplicates,
/// ends on different floors (cross-building edges aside), lengths over
/// [MapHealthLimits.maxIndoorEdgeM], and real lengths far from the map length
/// ([realLengthWarning]).
List<HealthProblem> checkIndoorEdges(
  MapHealthInput input, {
  MapHealthLimits limits = const MapHealthLimits(),
}) {
  final problems = <HealthProblem>[];
  final pairs = <String, List<IndoorEdgeModel>>{};

  for (final e in input.indoorEdges) {
    if (!e.isActive) continue;
    final a = input.indoorById[e.fromNode];
    final b = input.indoorById[e.toNode];
    final plan = input.plansById[e.floorPlanId];
    final building = plan?.buildingId ??
        (a == null ? null : input.buildingOf(a)) ??
        (b == null ? null : input.buildingOf(b));
    final label = 'Edge ${e.fromNode} – ${e.toNode}';

    HealthProblem problem(String code, String message,
            {HealthSeverity severity = HealthSeverity.error}) =>
        HealthProblem(
          severity: severity,
          code: code,
          message: message,
          ids: [
            if (a != null) a.id,
            if (b != null) b.id,
          ],
          target: HealthTarget.indoorNode,
          buildingId: building,
          floorPlanId: a?.floorPlanId ?? b?.floorPlanId ?? e.floorPlanId,
        );

    if (a == null || b == null) {
      final missing = [
        if (a == null) e.fromNode,
        if (b == null) e.toNode,
      ];
      problems.add(problem('edge_missing_node',
          '$label points at ${missing.length == 1 ? 'a node' : 'nodes'} '
          'that no longer exist${missing.length == 1 ? 's' : ''}: '
          '${missing.join(', ')}.'));
      continue;
    }
    (pairs[_pairKey(a.id, b.id)] ??= []).add(e);
    if (!a.isActive || !b.isActive) {
      problems.add(problem(
          'edge_inactive_node',
          '$label touches an inactive node '
              '(${[if (!a.isActive) a.id, if (!b.isActive) b.id].join(', ')}).',
          severity: HealthSeverity.warning));
    }
    if (e.weight == null || e.weight! <= 0) {
      problems.add(problem('edge_zero_weight',
          '$label has ${e.weight == null ? 'no' : 'a zero'} weight.'));
    }

    final sameFloor = a.floorPlanId == b.floorPlanId;
    final crossBuilding = input.buildingOf(a) != input.buildingOf(b) ||
        (_trimmed(a.crossBuildingRef) != null &&
            _trimmed(a.crossBuildingRef) == _trimmed(b.crossBuildingRef));
    if (!sameFloor) {
      if (!crossBuilding) {
        problems.add(problem('edge_cross_floor',
            '$label joins Floor ${input.floorOf(a)} and Floor '
            '${input.floorOf(b)}. Floors are joined by stairs links, not '
            'edges.'));
      }
      continue;
    }
    final px = _pixelGap(a, b);
    if (px == null) continue;
    if (px == 0) {
      problems.add(problem('edge_zero_length',
          '$label has zero length: both nodes are at the same spot.'));
      continue;
    }
    final mpp = input.plansById[a.floorPlanId]?.effectiveMetersPerPixel ??
        kDefaultMetersPerPixel;
    final meters = edgeLengthMeters(e, px, mpp);
    if (meters > limits.maxIndoorEdgeM) {
      problems.add(problem(
          'edge_too_long',
          '$label is ${meters.toStringAsFixed(1)} m long, over the '
              '${limits.maxIndoorEdgeM.toStringAsFixed(0)} m limit. Check it, '
              'or add a node in between.',
          severity: HealthSeverity.warning));
    }
    final warning = realLengthWarning(e.realLengthM, px * mpp);
    if (warning != null) {
      problems.add(problem('edge_real_length', '$label: $warning',
          severity: HealthSeverity.warning));
    }
  }

  for (final group in pairs.values) {
    if (group.length < 2) continue;
    final e = group.first;
    final a = input.indoorById[e.fromNode]!;
    problems.add(HealthProblem(
      severity: HealthSeverity.warning,
      code: 'edge_duplicate',
      message: 'Nodes ${e.fromNode} and ${e.toNode} are joined by '
          '${group.length} edges. Delete the extra ones.',
      ids: [e.fromNode, e.toNode],
      target: HealthTarget.indoorNode,
      buildingId: input.plansById[e.floorPlanId]?.buildingId ??
          input.buildingOf(a),
      floorPlanId: a.floorPlanId,
    ));
  }
  return problems;
}

/// Campus (outdoor) edges: missing or inactive ends, zero weight or length,
/// duplicates and lengths over [MapHealthLimits.maxOutdoorEdgeM].
List<HealthProblem> checkOutdoorEdges(
  MapHealthInput input, {
  MapHealthLimits limits = const MapHealthLimits(),
}) {
  const distance = Distance();
  final problems = <HealthProblem>[];
  final pairs = <String, List<OutdoorEdgeModel>>{};

  for (final e in input.outdoorEdges) {
    if (!e.isActive) continue;
    final a = input.outdoorById[e.fromNode];
    final b = input.outdoorById[e.toNode];
    final label = 'Outdoor edge ${e.fromNode} – ${e.toNode}';

    HealthProblem problem(String code, String message,
            {HealthSeverity severity = HealthSeverity.error}) =>
        HealthProblem(
          severity: severity,
          code: code,
          message: message,
          ids: [
            if (a != null) a.id,
            if (b != null) b.id,
          ],
          target: HealthTarget.outdoorNode,
        );

    if (a == null || b == null) {
      problems.add(problem('outdoor_edge_missing_node',
          '$label points at a node that no longer exists: '
          '${[if (a == null) e.fromNode, if (b == null) e.toNode].join(', ')}.'));
      continue;
    }
    (pairs[_pairKey(a.id, b.id)] ??= []).add(e);
    if (!a.isActive || !b.isActive) {
      problems.add(problem(
          'outdoor_edge_inactive_node',
          '$label touches an inactive node '
              '(${[if (!a.isActive) a.id, if (!b.isActive) b.id].join(', ')}).',
          severity: HealthSeverity.warning));
    }
    if (e.weight == null || e.weight! <= 0) {
      problems.add(problem('outdoor_edge_zero_weight',
          '$label has ${e.weight == null ? 'no' : 'a zero'} weight.'));
    }
    if (a.lat == null || a.lng == null || b.lat == null || b.lng == null) {
      continue;
    }
    final meters = distance.as(
        LengthUnit.Meter, LatLng(a.lat!, a.lng!), LatLng(b.lat!, b.lng!));
    if (meters == 0) {
      problems.add(problem('outdoor_edge_zero_length',
          '$label has zero length: both nodes are at the same spot.'));
    } else if (meters > limits.maxOutdoorEdgeM) {
      problems.add(problem(
          'outdoor_edge_too_long',
          '$label is ${meters.toStringAsFixed(1)} m long, over the '
              '${limits.maxOutdoorEdgeM.toStringAsFixed(0)} m limit.',
          severity: HealthSeverity.warning));
    }
  }

  for (final group in pairs.values) {
    if (group.length < 2) continue;
    final e = group.first;
    problems.add(HealthProblem(
      severity: HealthSeverity.warning,
      code: 'outdoor_edge_duplicate',
      message: 'Outdoor nodes ${e.fromNode} and ${e.toNode} are joined by '
          '${group.length} edges. Delete the extra ones.',
      ids: [e.fromNode, e.toNode],
      target: HealthTarget.outdoorNode,
    ));
  }
  return problems;
}

// --- the whole report -------------------------------------------------------

class MapHealthReport {
  final List<HealthProblem> problems;

  const MapHealthReport(this.problems);

  /// Problems of [buildingId]; null gives the campus-wide ones.
  List<HealthProblem> forBuilding(int? buildingId) =>
      [for (final p in problems) if (p.buildingId == buildingId) p];
}

/// Runs every check. Problems are ordered by building (campus first), then
/// errors before warnings.
MapHealthReport checkMapHealth(
  MapHealthInput input, {
  MapHealthLimits limits = const MapHealthLimits(),
}) {
  final all = [
    ...checkCampusGraph(input),
    ...checkOutdoorEdges(input, limits: limits),
    ...checkEntrances(input),
    ...checkBuildingConnectivity(input),
    ...checkStairs(input),
    ...checkRoomsWithoutNodes(input),
    ...checkDanglingLinks(input),
    ...checkIndoorEdges(input, limits: limits),
  ];
  final order = {for (var i = 0; i < all.length; i++) all[i]: i};
  all.sort((a, b) {
    final ba = a.buildingId ?? -1;
    final bb = b.buildingId ?? -1;
    if (ba != bb) return ba.compareTo(bb);
    if (a.severity != b.severity) return a.isError ? -1 : 1;
    return order[a]!.compareTo(order[b]!);
  });
  return MapHealthReport(all);
}

/// "2 errors, 1 warning", or "No problems found".
String healthSummary(Iterable<HealthProblem> problems) {
  final errors = problems.where((p) => p.isError).length;
  final warnings = problems.length - errors;
  if (errors == 0 && warnings == 0) return 'No problems found';
  return '${_plural(errors, 'error')}, ${_plural(warnings, 'warning')}';
}

/// The report as plain text for the clipboard: one section per building
/// (campus first), one line per problem.
String formatHealthReport(
  List<HealthProblem> problems, {
  required String Function(int? buildingId) sectionName,
  DateTime? generatedAt,
}) {
  final out = StringBuffer('UM AR map health report\n');
  if (generatedAt != null) {
    String two(int v) => v.toString().padLeft(2, '0');
    final t = generatedAt;
    out.writeln('Generated ${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}');
  }
  out.writeln(healthSummary(problems));
  final sections = <int?, List<HealthProblem>>{};
  for (final p in problems) {
    (sections[p.buildingId] ??= []).add(p);
  }
  for (final MapEntry(key: building, value: list) in sections.entries) {
    out
      ..writeln()
      ..writeln('== ${sectionName(building)} (${healthSummary(list)}) ==');
    for (final p in list) {
      out.writeln(p.toString());
    }
  }
  return out.toString();
}

// --- adding an edge (editor guards) ------------------------------------------

/// Why an edge from [fromId] to [toId] may not be added, or null when it may.
/// [length] is the gap between the two nodes in [unit] (null when a node has
/// no position); [existing] holds the pairs already joined, either way round.
String? newEdgeProblem({
  required String fromId,
  required String toId,
  required double? length,
  required Iterable<(String, String)> existing,
  String unit = 'px',
}) {
  final key = _pairKey(fromId, toId);
  if (existing.any((p) => _pairKey(p.$1, p.$2) == key)) {
    return 'Nodes $fromId and $toId are already joined by an edge. Edit or '
        'delete that edge instead of adding another.';
  }
  if (length == null || length.isNaN) {
    return 'Node $fromId or $toId has no position, so the edge length is '
        'unknown. Edge not added.';
  }
  if (length <= 0) {
    return 'Nodes $fromId and $toId are at the same spot (0 $unit apart). '
        'Move one of them before joining them with an edge.';
  }
  return null;
}
