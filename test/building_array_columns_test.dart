import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:um_ar_admin/core/utils/parse_utils.dart';
import 'package:um_ar_admin/data/repositories/building_repository.dart';
import 'package:um_ar_admin/data/repositories/repository_exception.dart';
import 'package:um_ar_admin/domain/models/building_model.dart';
import 'package:um_ar_admin/presentation/screens/buildings/building_form.dart';
import 'package:um_ar_admin/presentation/widgets/form_input.dart';
import 'package:um_ar_admin/presentation/widgets/tag_input.dart';

import 'support/fake_postgrest.dart';

/// The buildings columns that are Postgres text[] on the live database
/// (checked read-only: each accepts the array filter `cs.{…}`).
const _arrayColumns = {
  'image_url',
  'description',
  'departments',
  'facilities_list',
};

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 25; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
}

void main() {
  late FakePostgrest db;
  Map<String, dynamic> row() => db.tables['buildings']!.single;

  setUp(() {
    db = FakePostgrest()..install();
    db.arrayColumns['buildings'] = _arrayColumns;
  });
  tearDown(FakePostgrest.uninstall);

  /// A building row as the live database returns it, with [lists] in every
  /// array column.
  void seed(List<String> lists) {
    db.tables['buildings'] = [
      {
        'id': 7,
        'name': 'Main',
        'lat': 7.06,
        'lng': 125.59,
        'is_active': true,
        for (final c in _arrayColumns) c: List<String>.of(lists),
      },
    ];
  }

  test('the fake rejects a string where a list is expected', () async {
    seed(const []);
    await expectLater(
      db.client.from('buildings').update({'image_url': '[]'}).eq('id', 7),
      throwsA(isA<Exception>().having(
          (e) => e.toString(), 'error', contains('malformed array literal'))),
    );
    await db.client.from('buildings').update({'image_url': <String>[]}).eq('id', 7);
  });

  for (final (name, lists) in [
    ('empty', <String>[]),
    ('one-item', ['a']),
    ('many-item', ['a', 'b, with a comma', 'c']),
  ]) {
    group('$name list fields', () {
      setUp(() => seed(lists));

      test('read back and saved unchanged, as real lists', () async {
        final b = BuildingModel.fromJson(Map.of(row()));
        expect(b.imageUrls, lists);
        expect(b.description, lists);
        final json = b.toJson();
        for (final c in _arrayColumns) {
          expect(json[c], isA<List<String>>(), reason: c);
          expect(json[c], lists, reason: c);
        }
        await BuildingRepository().update(b.copyWith(name: 'Renamed'));
        expect(row()['name'], 'Renamed');
        for (final c in _arrayColumns) {
          expect(row()[c], lists, reason: c);
        }
      });

      test('the Campus Map saves (label, position) keep them as lists',
          () async {
        final b = BuildingModel.fromJson(Map.of(row()));
        await BuildingRepository().update(b.copyWith(displayName: 'MAIN'));
        await BuildingRepository().update(b.clearDisplayName());
        await BuildingRepository().update(b.withPosition(7.1, 125.6));
        await BuildingRepository().update(b.withPosition(null, null));
        for (final c in _arrayColumns) {
          expect(row()[c], lists, reason: c);
        }
      });

      testWidgets('the building form edits and saves', (tester) async {
        // No photo here: the form's preview would load it through the
        // image cache, which needs a plugin tests don't have. Photos are
        // covered by the repository tests above.
        row()['image_url'] = <String>[];
        tester.view.physicalSize = const Size(900, 2600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: BuildingForm(
                  building: BuildingModel.fromJson(Map.of(row()))),
            ),
          ),
        ));
        await settle(tester);
        await tester.tap(find.text('Save Changes'));
        await settle(tester);
        expect(find.textContaining('malformed array literal'), findsNothing);
        expect(find.text('Building updated'), findsOneWidget);
        expect(row()['image_url'], <String>[]);
        for (final c in _arrayColumns.difference({'image_url'})) {
          expect(row()[c], lists, reason: c);
        }
      });
    });
  }

  testWidgets('a new building saves tags typed in, one and many',
      (tester) async {
    db.tables['buildings'] = [];
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: BuildingForm())),
    ));
    await settle(tester);
    Finder field(String label) => find.descendant(
        of: find.byWidgetPredicate((w) =>
            (w is FormInput && w.label == label) ||
            (w is TagInput && w.label == label)),
        matching: find.byType(TextField));

    await tester.enterText(field('Name'), 'Court');
    await tester.enterText(field('Departments'), 'CCE');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.enterText(field('Departments'), 'CAE');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    // Left in the box, not turned into a pill.
    await tester.enterText(field('Facilities'), 'Gym');
    await tester.tap(find.text('Create Building'));
    await settle(tester);

    expect(find.textContaining('malformed array literal'), findsNothing);
    expect(row()['departments'], ['CCE', 'CAE']);
    expect(row()['facilities_list'], ['Gym']);
    expect(row()['description'], <String>[]);
    expect(row()['image_url'], <String>[]);
  });

  test('TagInput hands out real lists', () {
    // Its onChanged is typed List<String>; the form passes those straight
    // to the model, which copies them into toJson.
    final b = BuildingModel(name: 'X', departments: ['a']);
    expect(b.toJson()['departments'], isA<List<String>>());
    expect(identical(b.toJson()['departments'], b.departments), isFalse,
        reason: 'a copy, so a later edit of the pills cannot change it');
  });

  test('an image_url string from older data reads as a list', () {
    expect(parseStringList('[]'), isEmpty);
    expect(parseStringList('{}'), isEmpty);
    expect(parseStringList('{a,b}'), ['a', 'b']);
    expect(parseStringList('https://x/y.png'), ['https://x/y.png']);
    expect(BuildingModel.fromJson({'name': 'X', 'image_url': '[]'}).imageUrl,
        isNull);
  });

  test('a failed save still shows the database message', () async {
    seed(const []);
    db.failing.add('PATCH buildings');
    db.failureCode = '22P02';
    db.failureMessage = 'malformed array literal: "[]"';
    await expectLater(
      BuildingRepository()
          .update(BuildingModel.fromJson(Map.of(row()))),
      throwsA(isA<RepositoryException>().having((e) => e.message, 'message',
          'Failed to update building: malformed array literal: "[]"')),
    );
  });
}
