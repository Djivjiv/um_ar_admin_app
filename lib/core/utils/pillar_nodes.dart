import '../../domain/models/indoor_node_model.dart';

/// The `indoor_nodes.label` of a pillar: a survey reference point for
/// checking the floor scale. Pillars are not part of the walking graph, so
/// they have no edges and are never a route start, stop or goal.
const String kPillarLabel = 'pillar';

/// Why Add Edge refuses a pillar.
const String kPillarEdgeMessage =
    'Pillars are scale reference points, not part of routes. Pick a path '
    'node instead';

bool isPillarLabel(String? label) => label == kPillarLabel;

bool isPillar(IndoorNodeModel? node) => isPillarLabel(node?.label);

/// Whether [node] belongs to the walking graph: navigable and not a pillar.
/// A pillar row that has `is_navigable = true` is still left out.
bool isRouteNode(IndoorNodeModel node) => node.isNavigable && !isPillar(node);

final _pillarName = RegExp(r'^\s*pillar\s+p(\d+)\s*$', caseSensitive: false);

/// The suggested name for a new pillar: `Pillar P<n>`, one past the highest
/// number among the pillars in [nodes] (the nodes of one floor).
String nextPillarName(Iterable<IndoorNodeModel> nodes) {
  var highest = 0;
  for (final n in nodes) {
    if (!isPillar(n)) continue;
    final m = _pillarName.firstMatch(n.name ?? '');
    final number = m == null ? null : int.tryParse(m[1]!);
    if (number != null && number > highest) highest = number;
  }
  return 'Pillar P${highest + 1}';
}

/// The short tag drawn beside a pillar's marker: "P3" for "Pillar P3", else
/// its name, else its id.
String pillarMarkerText(IndoorNodeModel node) {
  final name = node.name?.trim() ?? '';
  final m = _pillarName.firstMatch(name);
  if (m != null) return 'P${m[1]}';
  return name.isNotEmpty ? name : node.id;
}
