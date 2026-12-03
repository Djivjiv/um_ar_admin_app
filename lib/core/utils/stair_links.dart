import '../../domain/models/floor_plan_model.dart';
import '../../domain/models/indoor_node_model.dart';

/// Stairs links: a stairs node going Up on one floor is joined to a stairs
/// node going Down on the floor above. Both nodes point at each other
/// (`stair_link_node_id`) and share a `stair_group`, which is what the user
/// app's routing (`chooseStairGroup`) matches floors by.

const String kStairsLabel = 'stairs';
const String kStairUp = 'up';
const String kStairDown = 'down';

bool isStairsNode(IndoorNodeModel? node) => node?.label == kStairsLabel;

/// 'up' ↔ 'down'; null for anything else.
String? oppositeStairDirection(String? direction) => switch (direction) {
      kStairUp => kStairDown,
      kStairDown => kStairUp,
      _ => null,
    };

/// The floor plan stairs going [direction] from [floorNumber] lead to: the
/// nearest floor above (up) or below (down) among [buildingPlans], or null
/// when there is no such floor.
FloorPlanModel? adjacentStairFloor(
  Iterable<FloorPlanModel> buildingPlans,
  int? floorNumber,
  String? direction,
) {
  if (floorNumber == null) return null;
  final up = direction == kStairUp;
  if (!up && direction != kStairDown) return null;
  FloorPlanModel? best;
  for (final p in buildingPlans) {
    final f = p.floorNumber;
    if (p.id == null || f == null) continue;
    if (up ? f <= floorNumber : f >= floorNumber) continue;
    final bf = best?.floorNumber;
    if (bf == null || (up ? f < bf : f > bf)) best = p;
  }
  return best;
}

/// Stairs nodes the node [nodeId] (going [direction] from [floorNumber]) can
/// link to: on the next floor up/down, going the other way, and not linked
/// to some other node. Empty when there is no such floor.
List<IndoorNodeModel> stairLinkCandidates({
  required String nodeId,
  required String? direction,
  required int? floorNumber,
  required Iterable<FloorPlanModel> buildingPlans,
  required Iterable<IndoorNodeModel> buildingNodes,
}) {
  final floor = adjacentStairFloor(buildingPlans, floorNumber, direction);
  if (floor == null) return const [];
  final wanted = oppositeStairDirection(direction);
  return [
    for (final n in buildingNodes)
      if (n.floorPlanId == floor.id &&
          n.id != nodeId &&
          isStairsNode(n) &&
          n.stairDirection == wanted &&
          _linkedElsewhere(n, nodeId) == null)
        n,
  ]..sort((a, b) => stairNodeCaption(a).compareTo(stairNodeCaption(b)));
}

/// The id [n] is linked to, when that is not [nodeId].
String? _linkedElsewhere(IndoorNodeModel n, String nodeId) {
  final link = n.stairLinkNodeId?.trim() ?? '';
  return link.isEmpty || link == nodeId ? null : link;
}

/// "Stairs A · n123": the node's name, else its label, and its id.
String stairNodeCaption(IndoorNodeModel n) {
  final name = n.name?.trim() ?? '';
  return '${name.isNotEmpty ? name : (n.label ?? 'node')} · ${n.id}';
}

String _directionWord(String? d) => d == kStairUp ? 'Up' : 'Down';

/// Why [node] (on floor [nodeFloor]) can't be linked to [partner] (on floor
/// [partnerFloor]), or null when it can. Floors are the floor plans'
/// `floor_number`s.
String? stairLinkProblem({
  required IndoorNodeModel node,
  required int? nodeFloor,
  required IndoorNodeModel partner,
  required int? partnerFloor,
}) {
  final who = stairNodeCaption(partner);
  if (!isStairsNode(node) || !isStairsNode(partner)) {
    return 'Only stairs nodes can be linked, and '
        '${isStairsNode(node) ? who : 'this node'} is not one.';
  }
  if (partner.id == node.id) return 'A stairs node cannot link to itself.';
  final direction = node.stairDirection;
  if (oppositeStairDirection(direction) == null) {
    return 'Set this node\'s direction (Up or Down) before linking it.';
  }
  if (nodeFloor == null || partnerFloor == null) {
    return 'The floor of ${nodeFloor == null ? 'this node' : who} is unknown: '
        'its floor plan has no floor number.';
  }
  if (nodeFloor == partnerFloor) {
    return 'Cannot link to $who: it is on the same floor (Floor $nodeFloor). '
        'Stairs link to the floor above or below.';
  }
  if (partner.stairDirection == direction) {
    return 'Cannot link to $who: it also goes ${_directionWord(direction)}. '
        'An Up node links to a Down node on the floor above.';
  }
  if (partner.stairDirection != oppositeStairDirection(direction)) {
    return 'Cannot link to $who: it has no direction. Set it to '
        '${_directionWord(oppositeStairDirection(direction))} first.';
  }
  final goesUp = direction == kStairUp;
  if (goesUp ? partnerFloor < nodeFloor : partnerFloor > nodeFloor) {
    return 'Cannot link to $who: ${goesUp ? 'Up' : 'Down'} stairs lead to a '
        'floor ${goesUp ? 'above' : 'below'}, and it is on Floor '
        '$partnerFloor.';
  }
  final other = _linkedElsewhere(partner, node.id);
  if (other != null) {
    return 'Cannot link to $who: it is already linked to $other. Unlink it '
        'there first.';
  }
  return null;
}

/// The `stair_group` both linked nodes get: the one either already has (the
/// same one, if both do), else a new one named after the Up node. A problem
/// when they already have different groups.
({String? group, String? problem}) sharedStairGroup(
    IndoorNodeModel node, IndoorNodeModel partner) {
  String? g(IndoorNodeModel n) {
    final s = n.stairGroup?.trim() ?? '';
    return s.isEmpty ? null : s;
  }

  final a = g(node);
  final b = g(partner);
  // The user app compares groups ignoring case.
  if (a != null && b != null && a.toLowerCase() != b.toLowerCase()) {
    return (
      group: null,
      problem: 'Cannot link: this node is in stair group "$a" and '
          '${stairNodeCaption(partner)} is in "$b". Give them the same '
          'group, or clear one, first.',
    );
  }
  final up = node.stairDirection == kStairUp ? node : partner;
  final fresh =
      'STAIRS_${up.id.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '_')}';
  return (group: a ?? b ?? fresh, problem: null);
}
