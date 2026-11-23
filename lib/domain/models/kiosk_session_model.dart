import '../../core/utils/parse_utils.dart';

/// The `end_reason` the kiosk writes when it closes, at startup, a session
/// that a crash, power cut or forced restart left open. Its `ended_at` is
/// guessed (the last event, else the start), so its duration is not real.
const kStaleRestartEndReason = 'stale_restart';

/// Maps to `kiosk_sessions`, written by the kiosk tablet app.
class KioskSessionModel {
  final String id;
  final DateTime? startedAt;

  /// Null while the session is running, or when the kiosk app never set it
  /// (the column is added by db/kiosk_management.sql).
  final DateTime? endedAt;
  final int searchesCount;
  final int routesCalculated;
  final int destinationsViewed;
  final bool feedbackGiven;

  /// Why the session ended (`timeout`, `home`, `restart` or
  /// [kStaleRestartEndReason]); null when not set or the column is missing.
  final String? endReason;

  /// The kiosk install's `device_code`; null when not set or the column is
  /// missing.
  final String? deviceCode;

  /// Whether the row had a `device_code` column at all, so a list can leave
  /// the column out on a table without it.
  final bool hasDeviceCodeColumn;

  const KioskSessionModel({
    required this.id,
    this.startedAt,
    this.endedAt,
    this.searchesCount = 0,
    this.routesCalculated = 0,
    this.destinationsViewed = 0,
    this.feedbackGiven = false,
    this.endReason,
    this.deviceCode,
    this.hasDeviceCodeColumn = false,
  });

  bool get isActive => endedAt == null;

  /// Closed by the kiosk after a restart, not by the visitor.
  bool get isStaleRestart => endReason == kStaleRestartEndReason;

  /// Null until the session has ended — a running session has no duration yet.
  Duration? get duration {
    if (startedAt == null || endedAt == null) return null;
    final d = endedAt!.difference(startedAt!);
    return d.isNegative ? null : d;
  }

  factory KioskSessionModel.fromJson(Map<String, dynamic> json) {
    String? text(String key) {
      final v = json[key]?.toString().trim() ?? '';
      return v.isEmpty ? null : v;
    }

    return KioskSessionModel(
      id: json['id']?.toString() ?? '',
      startedAt: parseDate(json['started_at']),
      endedAt: parseDate(json['ended_at']),
      searchesCount: parseInt(json['searches_count']) ?? 0,
      routesCalculated: parseInt(json['routes_calculated']) ?? 0,
      destinationsViewed: parseInt(json['destinations_viewed']) ?? 0,
      feedbackGiven: parseBool(json['feedback_given']),
      endReason: text('end_reason'),
      deviceCode: text('device_code'),
      hasDeviceCodeColumn: json.containsKey('device_code'),
    );
  }
}
