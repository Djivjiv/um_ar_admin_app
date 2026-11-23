import 'package:supabase_flutter/supabase_flutter.dart';

import 'indoor_link_cleanup.dart';
import 'paged_query.dart';
import 'repository_exception.dart';

/// Ids per `in` filter, so a building with hundreds of nodes keeps its
/// request URLs short.
const _chunk = 100;

/// Everything that points at one building, read just before deleting it.
///
/// No SQL file in the three repositories creates these tables or their
/// foreign keys, so the delete can't rely on any `on delete cascade`: it
/// removes every dependent row itself, dependents first, the building last.
class BuildingDeletePlan {
  final int buildingId;

  /// `building_floors` rows (the floors and their floor plans).
  final List<int> floorIds;

  /// `indoor_nodes` with this `building_id` or on one of [floorIds].
  final List<String> indoorNodeIds;

  /// `indoor_edges` touching [indoorNodeIds].
  final List<String> indoorEdgeIds;

  /// `floor_plan_distances` on [floorIds] or [indoorNodeIds].
  final List<String> distanceIds;
  final List<int> roomIds;
  final List<int> facilityIds;

  /// `facility_details` of [facilityIds].
  final List<String> facilityDetailIds;

  /// `facility_content` of the building or of its rooms.
  final List<String> contentIds;

  /// `outdoor_nodes` with this `building_id` (its campus map entrances).
  final List<String> outdoorNodeIds;

  /// `outdoor_edges` touching [outdoorNodeIds].
  final List<String> outdoorEdgeIds;

  /// `outdoor_ar_nodes` linked to the building. They are kept, unlinked:
  /// they are part of the AR path network.
  final List<String> arNodeIds;

  /// Indoor nodes of other buildings linked to its rooms or facilities.
  /// They are kept, unlinked.
  final List<String> otherLinkedNodeIds;

  /// Entrance links from nodes that are kept to nodes that are deleted.
  final List<String> outsideOutdoorLinks;
  final List<String> outsideIndoorLinks;

  const BuildingDeletePlan({
    required this.buildingId,
    this.floorIds = const [],
    this.indoorNodeIds = const [],
    this.indoorEdgeIds = const [],
    this.distanceIds = const [],
    this.roomIds = const [],
    this.facilityIds = const [],
    this.facilityDetailIds = const [],
    this.contentIds = const [],
    this.outdoorNodeIds = const [],
    this.outdoorEdgeIds = const [],
    this.arNodeIds = const [],
    this.otherLinkedNodeIds = const [],
    this.outsideOutdoorLinks = const [],
    this.outsideIndoorLinks = const [],
  });

  /// What the confirmation lists, one line per kind of row, zero counts
  /// left out.
  List<String> get summary => [
        for (final (n, one, many) in [
          (floorIds.length, 'floor (with its floor plan)', 'floors (with their floor plans)'),
          (indoorNodeIds.length, 'indoor node', 'indoor nodes'),
          (indoorEdgeIds.length, 'indoor edge', 'indoor edges'),
          (distanceIds.length, 'floor plan distance', 'floor plan distances'),
          (roomIds.length, 'room', 'rooms'),
          (facilityIds.length, 'facility', 'facilities'),
          (facilityDetailIds.length, 'facility details row', 'facility details rows'),
          (contentIds.length, 'content entry', 'content entries'),
          (outdoorNodeIds.length, 'outdoor entrance node', 'outdoor entrance nodes'),
          (outdoorEdgeIds.length, 'campus path edge to them', 'campus path edges to them'),
        ])
          if (n > 0) '$n ${n == 1 ? one : many}',
      ];

  /// Rows that are kept but changed.
  List<String> get unlinked => [
        if (arNodeIds.isNotEmpty)
          '${arNodeIds.length} AR network '
              '${arNodeIds.length == 1 ? 'node is' : 'nodes are'} kept and '
              'unlinked from the building',
        if (otherLinkedNodeIds.isNotEmpty)
          '${otherLinkedNodeIds.length} indoor '
              '${otherLinkedNodeIds.length == 1 ? 'node' : 'nodes'} of other '
              'buildings linked to its rooms or facilities '
              '${otherLinkedNodeIds.length == 1 ? 'is' : 'are'} unlinked',
        if (outsideOutdoorLinks.length + outsideIndoorLinks.length > 0)
          '${outsideOutdoorLinks.length + outsideIndoorLinks.length} entrance '
              'pairing ${outsideOutdoorLinks.length + outsideIndoorLinks.length == 1 ? 'link' : 'links'} '
              'from other buildings to these nodes '
              '${outsideOutdoorLinks.length + outsideIndoorLinks.length == 1 ? 'is' : 'are'} cleared',
      ];
}

/// A delete that stopped at [step]. [removed] lists what was already done.
class BuildingDeleteException extends RepositoryException {
  final String step;
  final String reason;
  final List<String> removed;

  BuildingDeleteException(this.step, this.reason, this.removed, [Object? cause])
      : super(
            'Deleting the building stopped at "$step": $reason. '
            '${removed.isEmpty ? 'Nothing was removed.' : 'Already done: ${removed.join('; ')}.'} '
            'The building itself was not deleted.',
            cause);
}

/// Reads and deletes a building with everything that points at it.
class BuildingDeleter {
  final SupabaseClient _client;

  BuildingDeleter(this._client);

  List<List<T>> _chunks<T>(List<T> ids) => [
        for (var i = 0; i < ids.length; i += _chunk)
          ids.sublist(i, i + _chunk > ids.length ? ids.length : i + _chunk),
      ];

  /// `id`s of [table] rows where [column] is [value], or in [values].
  /// [optional] tables (or columns) that don't exist yet count as empty.
  Future<List<String>> _ids(
    String table, {
    required String column,
    Object? value,
    List<Object>? values,
    bool optional = false,
  }) async {
    try {
      if (values != null) {
        final out = <String>{};
        for (final part in _chunks(values)) {
          final rows = await fetchAllPages((a, b) => _client
              .from(table)
              .select('id')
              .inFilter(column, part)
              .order('id')
              .range(a, b));
          out.addAll([for (final r in rows) r['id'].toString()]);
        }
        return out.toList();
      }
      final rows = await fetchAllPages((a, b) => _client
          .from(table)
          .select('id')
          .eq(column, value!)
          .order('id')
          .range(a, b));
      return [for (final r in rows) r['id'].toString()];
    } catch (e) {
      if (optional && (isMissingTable(e) || isMissingColumn(e, column))) {
        return const [];
      }
      rethrow;
    }
  }

  /// The union of [ids] runs.
  Future<List<String>> _union(Iterable<Future<List<String>>> ids) async =>
      {for (final list in await Future.wait(ids)) ...list}.toList();

  /// Reads everything [buildingId]'s delete would touch. Nothing is changed.
  Future<BuildingDeletePlan> plan(int buildingId) async {
    try {
      final floors = [
        for (final id in await _ids('building_floors',
            column: 'building_id', value: buildingId))
          int.parse(id),
      ];
      final indoor = await _union([
        _ids('indoor_nodes', column: 'building_id', value: buildingId),
        if (floors.isNotEmpty)
          _ids('indoor_nodes', column: 'floor_plan_id', values: floors),
      ]);
      final rooms = [
        for (final id in await _ids('rooms',
            column: 'building_id', value: buildingId))
          int.parse(id),
      ];
      final facilities = [
        for (final id in await _ids('facilities',
            column: 'building_id', value: buildingId))
          int.parse(id),
      ];
      final outdoor = await _ids('outdoor_nodes',
          column: 'building_id', value: buildingId.toString());

      final doomedIndoor = indoor.toSet();
      final doomedOutdoor = outdoor.toSet();
      List<String> outside(List<String> ids, Set<String> doomed) =>
          [for (final id in ids) if (!doomed.contains(id)) id];

      final linkedElsewhere = <String>{
        for (final r in await linkedIndoorNodes(_client,
            table: LinkedTable.rooms, ids: rooms))
          r['id'].toString(),
        for (final r in await linkedIndoorNodes(_client,
            table: LinkedTable.facilities, ids: facilities))
          r['id'].toString(),
      }.difference(doomedIndoor);

      return BuildingDeletePlan(
        buildingId: buildingId,
        floorIds: floors,
        indoorNodeIds: indoor,
        indoorEdgeIds: indoor.isEmpty
            ? const []
            : await _union([
                _ids('indoor_edges', column: 'from_node', values: indoor),
                _ids('indoor_edges', column: 'to_node', values: indoor),
              ]),
        distanceIds: await _union([
          if (floors.isNotEmpty)
            _ids('floor_plan_distances',
                column: 'floor_plan_id', values: floors, optional: true),
          if (indoor.isNotEmpty) ...[
            _ids('floor_plan_distances',
                column: 'node_a_id', values: indoor, optional: true),
            _ids('floor_plan_distances',
                column: 'node_b_id', values: indoor, optional: true),
          ],
        ]),
        roomIds: rooms,
        facilityIds: facilities,
        facilityDetailIds: facilities.isEmpty
            ? const []
            : await _ids('facility_details',
                column: 'facility_id', values: facilities, optional: true),
        contentIds: await _union([
          _ids('facility_content',
              column: 'building_id', value: buildingId, optional: true),
          if (rooms.isNotEmpty)
            _ids('facility_content',
                column: 'room_id', values: rooms, optional: true),
        ]),
        outdoorNodeIds: outdoor,
        outdoorEdgeIds: outdoor.isEmpty
            ? const []
            : await _union([
                _ids('outdoor_edges', column: 'from_node', values: outdoor),
                _ids('outdoor_edges', column: 'to_node', values: outdoor),
              ]),
        arNodeIds: await _ids('outdoor_ar_nodes',
            column: 'building_id', value: buildingId, optional: true),
        otherLinkedNodeIds: linkedElsewhere.toList(),
        outsideOutdoorLinks: indoor.isEmpty
            ? const []
            : outside(
                await _ids('outdoor_nodes',
                    column: 'indoor_node_id', values: indoor),
                doomedOutdoor),
        outsideIndoorLinks: outdoor.isEmpty
            ? const []
            : outside(
                await _ids('indoor_nodes',
                    column: 'outdoor_node_id', values: outdoor),
                doomedIndoor),
      );
    } catch (e) {
      throw RepositoryException(
          'Could not check what the building\'s delete would remove: '
          '${describeError(e)}',
          e);
    }
  }

  /// Deletes building [buildingId] and everything in [plan]'s order, read
  /// again now so nothing added since the confirmation is left behind.
  /// Stops at the first failure with a [BuildingDeleteException]; there is
  /// no client-side transaction, so what was done stays done.
  Future<void> delete(int buildingId) async {
    final p = await plan(buildingId);
    final done = <String>[];

    /// Runs [step], which returns how many rows it changed, and expects
    /// [expected]. Fewer means Row Level Security (or another admin) got in
    /// the way, so the delete stops before anything depends on it.
    Future<void> run(
      String step,
      int expected,
      String doneText,
      Future<int> Function() action, {
      bool optional = false,
    }) async {
      if (expected == 0) return;
      final int changed;
      try {
        changed = await action();
      } catch (e) {
        if (optional && isMissingTable(e)) return;
        throw BuildingDeleteException(step, describeError(e), done, e);
      }
      if (changed < expected) {
        throw BuildingDeleteException(
            step,
            '${changed == 0 ? 'it changed nothing' : 'only $changed of $expected rows changed'}. '
                'Row Level Security may be blocking this account',
            done);
      }
      done.add(doneText);
    }

    /// Deletes [ids] of [table], counting the rows that went.
    Future<int> deleteIds(String table, List<Object> ids) async {
      var n = 0;
      for (final part in _chunks(ids)) {
        final rows =
            await _client.from(table).delete().inFilter('id', part).select('id');
        n += rows.length;
      }
      return n;
    }

    /// Sets [values] on [ids] of [table].
    Future<int> updateIds(
        String table, List<String> ids, Map<String, dynamic> values) async {
      var n = 0;
      for (final part in _chunks(ids)) {
        final rows = await _client
            .from(table)
            .update(values)
            .inFilter('id', part)
            .select('id');
        n += rows.length;
      }
      return n;
    }

    String count(int n, String one, String many) =>
        '$n ${n == 1 ? one : many}';

    // 1. Pairing links into the nodes about to go, from both sides, so no
    //    row is left pointing at a deleted node.
    final pairedOutdoor = p.indoorNodeIds.isEmpty
        ? const <String>[]
        : await _ids('outdoor_nodes',
            column: 'indoor_node_id', values: p.indoorNodeIds);
    final pairedIndoor = p.outdoorNodeIds.isEmpty
        ? const <String>[]
        : await _ids('indoor_nodes',
            column: 'outdoor_node_id', values: p.outdoorNodeIds);
    await run(
        'clear entrance links on outdoor nodes',
        pairedOutdoor.length,
        count(pairedOutdoor.length, 'outdoor entrance link cleared',
            'outdoor entrance links cleared'),
        () => updateIds(
            'outdoor_nodes', pairedOutdoor, {'indoor_node_id': null}));
    await run(
        'clear entrance links on indoor nodes',
        pairedIndoor.length,
        count(pairedIndoor.length, 'indoor entrance link cleared',
            'indoor entrance links cleared'),
        () => updateIds(
            'indoor_nodes', pairedIndoor, {'outdoor_node_id': null}));

    // 2. Indoor nodes of other buildings linked to its rooms or facilities.
    await run(
        'unlink other buildings\' indoor nodes from its rooms',
        p.otherLinkedNodeIds.length,
        count(p.otherLinkedNodeIds.length, 'indoor node of another building unlinked',
            'indoor nodes of other buildings unlinked'),
        () => updateIds('indoor_nodes', p.otherLinkedNodeIds,
            {'linked_room_id': null, 'linked_table': null}));

    // 3. Floors: distances, edges and nodes before the floors themselves.
    await run(
        'delete floor plan distances',
        p.distanceIds.length,
        count(p.distanceIds.length, 'floor plan distance', 'floor plan distances'),
        () => deleteIds('floor_plan_distances', p.distanceIds),
        optional: true);
    await run(
        'delete indoor edges',
        p.indoorEdgeIds.length,
        count(p.indoorEdgeIds.length, 'indoor edge', 'indoor edges'),
        () => deleteIds('indoor_edges', p.indoorEdgeIds));
    await run(
        'delete indoor nodes',
        p.indoorNodeIds.length,
        count(p.indoorNodeIds.length, 'indoor node', 'indoor nodes'),
        () => deleteIds('indoor_nodes', p.indoorNodeIds));
    await run(
        'delete floors',
        p.floorIds.length,
        count(p.floorIds.length, 'floor', 'floors'),
        () => deleteIds('building_floors', p.floorIds));

    // 4. Rooms and facilities, after what points at them.
    await run(
        'delete content entries',
        p.contentIds.length,
        count(p.contentIds.length, 'content entry', 'content entries'),
        () => deleteIds('facility_content', p.contentIds),
        optional: true);
    await run(
        'delete facility details',
        p.facilityDetailIds.length,
        count(p.facilityDetailIds.length, 'facility details row',
            'facility details rows'),
        () => deleteIds('facility_details', p.facilityDetailIds),
        optional: true);
    await run(
        'delete facilities',
        p.facilityIds.length,
        count(p.facilityIds.length, 'facility', 'facilities'),
        () => deleteIds('facilities', p.facilityIds));
    await run(
        'delete rooms',
        p.roomIds.length,
        count(p.roomIds.length, 'room', 'rooms'),
        () => deleteIds('rooms', p.roomIds));

    // 5. Campus map entrances: their path edges first.
    await run(
        'delete campus path edges',
        p.outdoorEdgeIds.length,
        count(p.outdoorEdgeIds.length, 'campus path edge', 'campus path edges'),
        () => deleteIds('outdoor_edges', p.outdoorEdgeIds));
    await run(
        'delete outdoor entrance nodes',
        p.outdoorNodeIds.length,
        count(p.outdoorNodeIds.length, 'outdoor entrance node',
            'outdoor entrance nodes'),
        () => deleteIds('outdoor_nodes', p.outdoorNodeIds));

    // 6. AR nodes stay in the AR network, unlinked.
    await run(
        'unlink AR network nodes',
        p.arNodeIds.length,
        count(p.arNodeIds.length, 'AR node unlinked', 'AR nodes unlinked'),
        () => updateIds('outdoor_ar_nodes', p.arNodeIds, {'building_id': null}),
        optional: true);

    // 7. The building, last.
    await run('delete the building', 1, 'the building', () async {
      final rows = await _client
          .from('buildings')
          .delete()
          .eq('id', buildingId)
          .select('id');
      return rows.length;
    });
  }
}
