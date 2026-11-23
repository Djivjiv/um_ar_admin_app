import '../../core/utils/parse_utils.dart';

/// The buildings a picker offers: active ones, plus [keepId] when it is
/// inactive, so editing a row already attached to one doesn't lose the link.
/// Label options with [buildingOptionLabel] so that case is visible.
List<BuildingModel> selectableBuildings(
  Iterable<BuildingModel> buildings,
  int? keepId,
) =>
    [
      for (final b in buildings)
        if (b.isActive || (keepId != null && b.id == keepId)) b,
    ];

/// "Main Hall", or "Main Hall (inactive)".
String buildingOptionLabel(BuildingModel b) =>
    b.isActive ? b.name : '${b.name} (inactive)';

/// Shown wherever a building with no `lat` / `lng` is listed.
const kNoLocationYet = 'No location yet';

class BuildingModel {
  final int? id;
  final String name;
  /// `image_url`, a Postgres text[] column (an empty one reads as `[]`).
  /// Always written back as a list: a string, even "[]", is a "malformed
  /// array literal".
  final List<String> imageUrls;

  /// The photo the screens show: the first of [imageUrls].
  String? get imageUrl => imageUrls.isEmpty ? null : imageUrls.first;

  /// Null until the building is placed on the map: both are optional
  /// (db/buildings_lat_lng_optional.sql). A building without them is listed
  /// but not drawn.
  final double? lat;
  final double? lng;

  bool get hasPosition => lat != null && lng != null;
  final String? shortName;
  final List<String> description;
  final List<String> departments;
  final List<String> facilitiesList;
  final int? floorCount;
  final String? openingHours;
  final String? contact;
  final bool isAccessible;
  final bool isActive;

  /// False for a building that will never have a floor plan (a gate, field
  /// or court): its entrances need no indoor node. A missing or null
  /// `has_indoor_map` (db/buildings_has_indoor_map.sql not run) reads as true.
  final bool hasIndoorMap;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  // Campus-map label editing — where the building's name tag is drawn
  // (independent of the building's own lat/lng) and what text it shows.
  final double? labelLat;
  final double? labelLng;
  final String? displayName;

  // Outdoor AR destination marker (user-app AR overlay). Read here but NOT
  // written by [toJson] — they're saved only via
  // BuildingRepository.updateArSettings, so regular building saves keep
  // working even before db/building_ar_columns.sql has added the columns.
  final String? arEmoji;
  final String? arLabel;
  final double? arArrivalRadiusM;

  const BuildingModel({
    this.id,
    required this.name,
    this.imageUrls = const [],
    this.lat,
    this.lng,
    this.shortName,
    this.description = const [],
    this.departments = const [],
    this.facilitiesList = const [],
    this.floorCount,
    this.openingHours,
    this.contact,
    this.isAccessible = false,
    this.isActive = true,
    this.hasIndoorMap = true,
    this.createdAt,
    this.updatedAt,
    this.labelLat,
    this.labelLng,
    this.displayName,
    this.arEmoji,
    this.arLabel,
    this.arArrivalRadiusM,
  });

  factory BuildingModel.fromJson(Map<String, dynamic> json) {
    return BuildingModel(
      id: parseInt(json['id']),
      name: json['name']?.toString() ?? '',
      imageUrls: parseStringList(json['image_url']),
      lat: parseDouble(json['lat']),
      lng: parseDouble(json['lng']),
      shortName: json['short_name']?.toString(),
      description: parseStringList(json['description']),
      departments: parseStringList(json['departments']),
      facilitiesList: parseStringList(json['facilities_list']),
      floorCount: parseInt(json['floor_count']),
      openingHours: json['opening_hours']?.toString(),
      contact: json['contact']?.toString(),
      isAccessible: parseBool(json['is_accessible']),
      isActive: parseBool(json['is_active'], fallback: true),
      hasIndoorMap: parseBool(json['has_indoor_map'], fallback: true),
      createdAt: parseDate(json['created_at']),
      updatedAt: parseDate(json['updated_at']),
      labelLat: parseDouble(json['label_lat']),
      labelLng: parseDouble(json['label_lng']),
      displayName: json['display_name']?.toString(),
      arEmoji: json['ar_emoji']?.toString(),
      arLabel: json['ar_label']?.toString(),
      arArrivalRadiusM: parseDouble(json['ar_arrival_radius_m']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (id != null) 'id': id,
      'name': name,
      'image_url': List<String>.of(imageUrls),
      'lat': lat,
      'lng': lng,
      'short_name': shortName,
      // text[] columns: real lists, empty or not, never a string.
      'description': List<String>.of(description),
      'departments': List<String>.of(departments),
      'facilities_list': List<String>.of(facilitiesList),
      'floor_count': floorCount,
      'opening_hours': openingHours,
      'contact': contact,
      'is_accessible': isAccessible,
      'is_active': isActive,
      'has_indoor_map': hasIndoorMap,
      'label_lat': labelLat,
      'label_lng': labelLng,
      'display_name': displayName,
    };
  }

  BuildingModel copyWith({
    int? id,
    String? name,
    List<String>? imageUrls,
    double? lat,
    double? lng,
    String? shortName,
    List<String>? description,
    List<String>? departments,
    List<String>? facilitiesList,
    int? floorCount,
    String? openingHours,
    String? contact,
    bool? isAccessible,
    bool? isActive,
    bool? hasIndoorMap,
    double? labelLat,
    double? labelLng,
    String? displayName,
    String? arEmoji,
    String? arLabel,
    double? arArrivalRadiusM,
  }) {
    return BuildingModel(
      id: id ?? this.id,
      name: name ?? this.name,
      imageUrls: imageUrls ?? this.imageUrls,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      shortName: shortName ?? this.shortName,
      description: description ?? this.description,
      departments: departments ?? this.departments,
      facilitiesList: facilitiesList ?? this.facilitiesList,
      floorCount: floorCount ?? this.floorCount,
      openingHours: openingHours ?? this.openingHours,
      contact: contact ?? this.contact,
      isAccessible: isAccessible ?? this.isAccessible,
      isActive: isActive ?? this.isActive,
      hasIndoorMap: hasIndoorMap ?? this.hasIndoorMap,
      createdAt: createdAt,
      updatedAt: updatedAt,
      labelLat: labelLat ?? this.labelLat,
      labelLng: labelLng ?? this.labelLng,
      displayName: displayName ?? this.displayName,
      arEmoji: arEmoji ?? this.arEmoji,
      arLabel: arLabel ?? this.arLabel,
      arArrivalRadiusM: arArrivalRadiusM ?? this.arArrivalRadiusM,
    );
  }

  /// Explicitly clears the custom display name (falls back to short_name /
  /// name on the map) — [copyWith]'s `??` semantics can't express "set to
  /// null", so this rebuilds every field by hand.
  BuildingModel clearDisplayName() =>
      _rebuild(lat: lat, lng: lng, displayName: null);

  /// The building at [lat], [lng]; both null clears its position, which
  /// [copyWith] can't express.
  BuildingModel withPosition(double? lat, double? lng) =>
      _rebuild(lat: lat, lng: lng, displayName: displayName);

  BuildingModel _rebuild({
    required double? lat,
    required double? lng,
    required String? displayName,
  }) {
    return BuildingModel(
      id: id,
      name: name,
      imageUrls: imageUrls,
      lat: lat,
      lng: lng,
      shortName: shortName,
      description: description,
      departments: departments,
      facilitiesList: facilitiesList,
      floorCount: floorCount,
      openingHours: openingHours,
      contact: contact,
      isAccessible: isAccessible,
      isActive: isActive,
      hasIndoorMap: hasIndoorMap,
      createdAt: createdAt,
      updatedAt: updatedAt,
      labelLat: labelLat,
      labelLng: labelLng,
      displayName: displayName,
      arEmoji: arEmoji,
      arLabel: arLabel,
      arArrivalRadiusM: arArrivalRadiusM,
    );
  }
}
