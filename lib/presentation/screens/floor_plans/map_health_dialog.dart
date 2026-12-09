import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/utils/map_health.dart';

/// Where "Open" goes for [p], or null when there is nothing to open.
String? healthProblemRoute(HealthProblem p) {
  if (p.ids.isEmpty) return null;
  switch (p.target) {
    case HealthTarget.indoorNode:
      final plan = p.floorPlanId;
      if (plan == null) return null;
      return '/floor-plans/$plan/edit'
          '?node=${Uri.encodeQueryComponent(p.ids.first)}';
    case HealthTarget.room:
      return p.buildingId == null
          ? '/rooms'
          : '/rooms?building=${p.buildingId}';
    case HealthTarget.facility:
      return '/facilities';
    case HealthTarget.outdoorNode:
      return '/campus-map';
    case HealthTarget.building:
      return '/buildings';
    case null:
      return null;
  }
}

String _openLabel(HealthProblem p) => switch (p.target) {
      HealthTarget.indoorNode => 'Open node',
      HealthTarget.room => 'Open rooms',
      HealthTarget.facility => 'Open facilities',
      HealthTarget.outdoorNode => 'Open campus map',
      HealthTarget.building => 'Open buildings',
      null => 'Open',
    };

/// The summary line: "2 errors, 1 warning" or "No problems found". Tapping
/// it calls [onTap] (which opens [MapHealthDialog]).
class MapHealthChip extends StatelessWidget {
  final List<HealthProblem> problems;
  final VoidCallback onTap;

  /// Shown before the summary, e.g. "Map health (all buildings)".
  final String? prefix;

  const MapHealthChip({
    super.key,
    required this.problems,
    required this.onTap,
    this.prefix,
  });

  @override
  Widget build(BuildContext context) {
    final errors = problems.any((p) => p.isError);
    final color = errors
        ? AppColors.errorRed
        : problems.isNotEmpty
            ? AppColors.warningAmber
            : AppColors.successGreen;
    final icon = errors
        ? Icons.error_outline
        : problems.isNotEmpty
            ? Icons.warning_amber
            : Icons.check_circle_outline;
    final summary = healthSummary(problems);
    return Tooltip(
      message: 'Map health: click to see the list',
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: color.withValues(alpha: 0.5)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 4),
              Text(
                prefix == null ? summary : '$prefix: $summary',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The list of problems, grouped by building, with "Open" per problem and
/// "Copy report". Pops with the route to open, or null.
class MapHealthDialog extends StatelessWidget {
  final String title;
  final List<HealthProblem> problems;

  /// Section heading for a building id (null = campus / no building).
  final String Function(int? buildingId) sectionName;

  /// Fixed in tests; defaults to now.
  final DateTime? generatedAt;

  const MapHealthDialog({
    super.key,
    required this.title,
    required this.problems,
    required this.sectionName,
    this.generatedAt,
  });

  static Future<String?> show(
    BuildContext context, {
    required String title,
    required List<HealthProblem> problems,
    required String Function(int? buildingId) sectionName,
  }) =>
      showDialog<String>(
        context: context,
        builder: (_) => MapHealthDialog(
          title: title,
          problems: problems,
          sectionName: sectionName,
        ),
      );

  Future<void> _copy(BuildContext context) async {
    final text = formatHealthReport(
      problems,
      sectionName: sectionName,
      generatedAt: generatedAt ?? DateTime.now(),
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('Report copied (${problems.length} '
              '${problems.length == 1 ? 'problem' : 'problems'})'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final sections = <int?, List<HealthProblem>>{};
    for (final p in problems) {
      (sections[p.buildingId] ??= []).add(p);
    }
    final grouped = sections.length > 1;
    return AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 640,
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              healthSummary(problems),
              key: const Key('map_health_summary'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: problems.isEmpty
                  ? const Center(
                      child: Text('Nothing to fix here.',
                          style: TextStyle(color: AppColors.textSecondary)),
                    )
                  : ListView(
                      children: [
                        for (final MapEntry(key: building, value: list)
                            in sections.entries) ...[
                          if (grouped)
                            Padding(
                              padding: const EdgeInsets.only(top: 10, bottom: 4),
                              child: Text(
                                '${sectionName(building)} '
                                '(${healthSummary(list)})',
                                style: const TextStyle(
                                    fontSize: 13, fontWeight: FontWeight.bold),
                              ),
                            ),
                          for (final p in list) _ProblemRow(problem: p),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () => _copy(context),
          icon: const Icon(Icons.copy, size: 16),
          label: const Text('Copy report'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _ProblemRow extends StatelessWidget {
  final HealthProblem problem;

  const _ProblemRow({required this.problem});

  @override
  Widget build(BuildContext context) {
    final p = problem;
    final color = p.isError ? AppColors.errorRed : AppColors.warningAmber;
    final route = healthProblemRoute(p);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(p.isError ? Icons.error_outline : Icons.warning_amber,
                size: 16, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(p.message, style: const TextStyle(fontSize: 12)),
                Text(p.code,
                    style: const TextStyle(
                        fontSize: 10, color: AppColors.textSecondary)),
              ],
            ),
          ),
          if (route != null)
            TextButton(
              onPressed: () => Navigator.pop(context, route),
              child: Text(_openLabel(p), style: const TextStyle(fontSize: 11)),
            ),
        ],
      ),
    );
  }
}
