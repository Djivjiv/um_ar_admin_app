import 'package:flutter/material.dart';

import '../../../core/constants/app_colors.dart';
import '../../../data/repositories/building_delete.dart';
import '../../../data/repositories/building_repository.dart';
import '../../../domain/models/building_model.dart';
import '../../widgets/error_banner.dart';

/// Lists what deleting [building] removes, with counts, and only enables
/// Delete once the building's name is typed. Pops true to go ahead.
class BuildingDeleteDialog extends StatefulWidget {
  final BuildingModel building;
  final BuildingRepository repo;

  const BuildingDeleteDialog({
    super.key,
    required this.building,
    required this.repo,
  });

  static Future<bool> show(
    BuildContext context, {
    required BuildingModel building,
    required BuildingRepository repo,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (_) => BuildingDeleteDialog(building: building, repo: repo),
      ) ??
      false;

  @override
  State<BuildingDeleteDialog> createState() => _BuildingDeleteDialogState();
}

class _BuildingDeleteDialogState extends State<BuildingDeleteDialog> {
  final _typed = TextEditingController();
  late Future<BuildingDeletePlan> _plan;

  String get _name => widget.building.name.trim();

  @override
  void initState() {
    super.initState();
    _plan = widget.repo.planDelete(widget.building.id!);
    _typed.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  static const _small = TextStyle(fontSize: 13, color: AppColors.textSecondary);

  Widget _content(BuildingDeletePlan plan) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Deleting "${widget.building.name}" also removes:'),
        const SizedBox(height: 6),
        if (plan.summary.isEmpty)
          const Text('Nothing else: no floors, nodes, rooms or entrances '
              'point at it.', style: _small)
        else
          for (final line in plan.summary)
            Text('•  $line', style: const TextStyle(fontSize: 13)),
        for (final line in plan.unlinked)
          Text('•  $line', style: _small),
        const SizedBox(height: 10),
        const Text('This cannot be undone.',
            style: TextStyle(color: AppColors.errorRed, fontSize: 13)),
        const SizedBox(height: 12),
        Text('Type the building name to confirm: $_name', style: _small),
        const SizedBox(height: 6),
        TextField(
          key: const ValueKey('confirm-building-name'),
          controller: _typed,
          autofocus: true,
          decoration: InputDecoration(isDense: true, hintText: _name),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<BuildingDeletePlan>(
      future: _plan,
      builder: (context, snap) {
        final plan = snap.data;
        final ready = plan != null && _typed.text.trim() == _name;
        return AlertDialog(
          title: const Text('Delete building'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: snap.hasError
                  ? ErrorBanner(
                      message: snap.error.toString(),
                      onRetry: () => setState(() => _plan =
                          widget.repo.planDelete(widget.building.id!)),
                      margin: EdgeInsets.zero,
                    )
                  : plan == null
                      ? const LinearProgressIndicator()
                      : _content(plan),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style:
                  ElevatedButton.styleFrom(backgroundColor: AppColors.errorRed),
              onPressed: ready ? () => Navigator.of(context).pop(true) : null,
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
  }
}

/// Says where a building delete stopped, why, and what was already removed.
Future<void> showBuildingDeleteFailure(
  BuildContext context,
  BuildingDeleteException e,
) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete stopped'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Step: ${e.step}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text('Why: ${e.reason}'),
                const SizedBox(height: 10),
                Text(e.removed.isEmpty
                    ? 'Nothing was removed.'
                    : 'Already removed or changed:'),
                for (final line in e.removed) Text('•  $line'),
                const SizedBox(height: 10),
                const Text(
                    'The building itself was not deleted. Fix the problem '
                    'and delete it again: the rest is picked up from where '
                    'it stopped.',
                    style: TextStyle(color: AppColors.textSecondary)),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
