import '../../core/utils/parse_utils.dart';

class IndoorEdgeModel {
  final String? id;
  final String fromNode;
  final String toNode;
  final int? floorPlanId;
  final double? weight;
  final bool isTwoWay;
  final bool isActive;
  final DateTime? createdAt;

  /// The measured real length in metres, or null when not measured. Then the
  /// length is the pixel length times the floor's meters_per_pixel.
  final double? realLengthM;

  const IndoorEdgeModel({
    this.id,
    required this.fromNode,
    required this.toNode,
    this.floorPlanId,
    this.weight,
    this.isTwoWay = true,
    this.isActive = true,
    this.createdAt,
    this.realLengthM,
  });

  bool get hasRealLength => realLengthM != null;

  factory IndoorEdgeModel.fromJson(Map<String, dynamic> json) {
    return IndoorEdgeModel(
      id: json['id']?.toString(),
      fromNode: json['from_node']?.toString() ?? '',
      toNode: json['to_node']?.toString() ?? '',
      floorPlanId: parseInt(json['floor_plan_id']),
      weight: parseDouble(json['weight']),
      isTwoWay: parseBool(json['is_two_way'], fallback: true),
      isActive: parseBool(json['is_active'], fallback: true),
      createdAt: parseDate(json['created_at']),
      realLengthM: _positive(parseDouble(json['real_length_m'])),
    );
  }

  /// Leaves out `real_length_m` when it is null, so edges can still be added
  /// before db/indoor_edge_real_length.sql has run.
  Map<String, dynamic> toJson() {
    return {
      if (id != null) 'id': id,
      'from_node': fromNode,
      'to_node': toNode,
      'floor_plan_id': floorPlanId,
      'weight': weight,
      'is_two_way': isTwoWay,
      'is_active': isActive,
      if (realLengthM != null) 'real_length_m': realLengthM,
    };
  }

  /// A copy with [realLengthM] replaced; pass null to clear it.
  IndoorEdgeModel withRealLength(double? realLengthM) => IndoorEdgeModel(
        id: id,
        fromNode: fromNode,
        toNode: toNode,
        floorPlanId: floorPlanId,
        weight: weight,
        isTwoWay: isTwoWay,
        isActive: isActive,
        createdAt: createdAt,
        realLengthM: realLengthM,
      );

  /// The database rejects 0 and negatives; treat any that slip in as unset.
  static double? _positive(double? v) =>
      v != null && v.isFinite && v > 0 ? v : null;
}
