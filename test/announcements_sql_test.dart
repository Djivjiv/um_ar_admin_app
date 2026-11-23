import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:um_ar_admin/domain/models/announcement_model.dart';
import 'package:um_ar_admin/presentation/screens/announcements/announcement_form.dart';

const _file = 'db/announcements.sql';

/// The kiosk's read policy, when the kiosk repo sits next to this one.
const _kioskRead = '../um_kiosk_app/supabase/kiosk_announcements_read.sql';

/// [path] with every `--` comment removed: only what the SQL editor runs.
String _runnable(String path) => [
      for (final line in File(path).readAsLinesSync())
        line.contains('--') ? line.substring(0, line.indexOf('--')) : line,
    ].join('\n');

/// Column name to its definition, from the `create table` statement.
Map<String, String> _createColumns(String sql) {
  final body = RegExp(r'create table if not exists public\.announcements \((.*?)\n\);',
          dotAll: true)
      .firstMatch(sql)![1]!;
  return {
    for (final line in body.split('\n'))
      if (RegExp(r'^\s+([a-z_]+)\s+(.+?),?$').firstMatch(line) case final m?)
        m[1]!: m[2]!,
  };
}

/// The `using (...)` filter of the named policy, whitespace collapsed.
String _using(String sql, String policy) {
  final m = RegExp('create policy "${RegExp.escape(policy)}".*?using \\((.*?)\\);',
          dotAll: true)
      .firstMatch(sql)!;
  return m[1]!.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// The quoted keys [path] reads as `json['…']` or writes as `'…':`.
Set<String> _keys(String path, RegExp pattern) => {
      for (final m in pattern.allMatches(File(path).readAsStringSync())) m[1]!,
    };

void main() {
  final sql = _runnable(_file);
  final columns = _createColumns(sql);

  group('db/announcements.sql matches the code', () {
    test('creates exactly the columns the admin app reads', () {
      final read = _keys('lib/domain/models/announcement_model.dart',
          RegExp(r"json\['([a-z_]+)'\]"));
      expect(columns.keys.toSet(), read);
      expect(columns.keys.toSet(), {
        'id',
        'title',
        'body',
        'type',
        'is_active',
        'expires_at',
        'created_at',
        'updated_at',
      });
    });

    test('has every column the admin app writes', () {
      final written = {
        ...const AnnouncementModel(title: 'x', id: 'a').toJson().keys,
        ..._keys('lib/data/repositories/announcement_repository.dart',
            RegExp(r"'([a-z_]+)':")),
      };
      expect(columns.keys, containsAll(written));
    });

    test('adds each column to an older table', () {
      for (final c in columns.keys.where((c) => c != 'id')) {
        expect(sql, contains('add column if not exists $c '), reason: c);
      }
    });

    test('types and defaults fit both apps', () {
      expect(columns['id'], contains('uuid primary key default gen_random_uuid()'));
      expect(columns['title'], 'text not null');
      expect(columns['body'], 'text');
      expect(columns['is_active'], 'boolean not null default true');
      expect(columns['expires_at'], 'timestamptz');
      expect(columns['created_at'], 'timestamptz not null default now()');
      expect(columns['updated_at'], 'timestamptz not null default now()');
      // The form's first type, and no check that would reject the others or
      // an unknown value the form keeps.
      expect(columns['type'], "text default '${kAnnouncementTypes.first}'");
      expect(sql, isNot(contains('check (type')));
    });

    test('a row as the table returns it reads back', () {
      final a = AnnouncementModel.fromJson({
        'id': '3f1c9a2e-0000-4000-8000-1234567890ab',
        'title': 'Campus closed',
        'body': null,
        'type': 'emergency',
        'is_active': true,
        'expires_at': '2026-12-01T00:00:00+00:00',
        'created_at': '2026-11-10T08:00:00+00:00',
        'updated_at': '2026-11-10T08:00:00+00:00',
      });
      expect(a.isEmergency, isTrue);
      expect(a.expiresAt!.isAtSameMomentAs(DateTime.utc(2026, 12)), isTrue);
      expect(a.updatedAt, isNotNull);
    });
  });

  group('db/announcements.sql security', () {
    test('turns on row level security', () {
      expect(sql,
          contains('alter table public.announcements enable row level security;'));
    });

    test('anon may only read, and only active unexpired rows', () {
      expect(sql, contains('revoke insert, update, delete, truncate '
          'on public.announcements from anon;'));
      expect(sql, contains('grant select on public.announcements to anon;'));
      expect(sql, isNot(matches(RegExp(r'grant [^;]*(insert|update|delete)[^;]*to anon'))));
      expect(_using(sql, 'announcements public read active'),
          'is_active = true and (expires_at is null or expires_at > now())');
      expect(sql, contains('for select\n  to anon, authenticated'));
    });

    test('only admins write', () {
      expect(sql, contains('grant select, insert, update, delete '
          'on public.announcements to authenticated;'));
      final admin = RegExp(r'create policy "announcements admin all"(.*?);',
              dotAll: true)
          .firstMatch(sql)![1]!;
      expect(admin, contains('for all'));
      expect(admin, contains('to authenticated'));
      expect(admin, contains('using (public.is_admin())'));
      expect(admin, contains('with check (public.is_admin())'));
      expect(RegExp('create policy').allMatches(sql), hasLength(2));
    });

    test('is safe to re-run and reloads the schema cache', () {
      expect(sql, contains('create table if not exists public.announcements'));
      expect(sql, contains('drop policy if exists "announcements public read active"'));
      expect(sql, contains('drop policy if exists "announcements admin all"'));
      expect(sql, contains('drop trigger if exists announcements_touch'));
      expect(sql, contains("notify pgrst, 'reload schema';"));
      expect(sql, isNot(contains('drop table')));
      expect(sql, isNot(contains('delete from')));
    });

    test('the header says what it creates, what it needs and how to undo', () {
      final text = File(_file).readAsStringSync();
      expect(text, contains('What it creates:'));
      expect(text, contains('RUN db/user_roles.sql FIRST'));
      expect(text, contains('kiosk_announcements_read.sql'));
      expect(text, contains('Undo:'));
    });

    test('shows the kiosk the same rows as its own read policy', () {
      final kiosk = _runnable(_kioskRead);
      expect(_using(sql, 'announcements public read active'),
          _using(kiosk, 'kiosk can read active announcements'));
    }, skip: File(_kioskRead).existsSync() ? false : 'kiosk repo not next to this one');
  });
}
