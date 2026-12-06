import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'package:Kelivo/core/database/app_database.dart';
import 'package:Kelivo/core/database/schema_migrations.dart';

import 'generated_schema/schema_v5.dart' as v5;

void main() {
  test('v5 to v8 preserves Nova data and backfills usage once', () async {
    final workspace = await Directory.systemTemp.createTemp('nova-v5-to-v8-');
    addTearDown(() => workspace.delete(recursive: true));
    final file = File('${workspace.path}/${AppDatabase.databaseFileName}');

    // Freeze the shipped wire formats independently of current serializers.
    const imageProvidersKey = 'image_gen_providers_v1';
    const imageProviders =
        '[{"id":"images","name":"Synthetic images",'
        '"baseUrl":"https://images.example.invalid/v1","apiKey":"",'
        '"enabled":true,"protocol":"openai","models":'
        '[{"id":"model-1","model":"image-fixture","enabled":true}]}]';
    // Stable recall item id for the tool result in answer / call-1 below.
    const recallKind = 'conversationContextRecall';
    const recallItemId = 'tr_5818385a5ad06eaa9a5d';
    const recallPayload =
        '{"summaries":{"$recallItemId":{"summary":"Synthetic result",'
        '"kind":"toolResult","label":"lookup","createdAtMillis":1704110400002}},'
        '"pinnedToolResults":["$recallItemId"]}';
    const memoryPayload =
        '{"id":"mem_0123abcd","scope":"global","assistantId":null,'
        '"type":"instruction","status":"active","content":"Use Celsius",'
        '"source":"manual","relatedIds":[],"createdAt":1704110400000000,'
        '"updatedAt":1704110400002000,"locked":true}';
    const usageExtras = '{"tokens.cacheWrite":7,"tokens.reasoning":3}';
    const toolResult = '{"id":"call-1","name":"lookup","content":"20 °C"}';

    final legacy = v5.DatabaseAtV5(NativeDatabase(file));
    try {
      await legacy.customStatement('PRAGMA user_version = 5');
      await legacy.customStatement('''
        INSERT INTO conversation_rows (id, title, created_at, updated_at, assistant_id)
        VALUES ('chat', 'Legacy Nova chat', 1704110400000000, 1704110400002000, 'helper')
      ''');
      await legacy.customStatement('''
        INSERT INTO message_rows (id, conversation_id, role, timestamp, message_order)
        VALUES ('question', 'chat', 'user', 1704110400001000, 0)
      ''');
      await legacy.customStatement(
        '''
        INSERT INTO message_rows (id, conversation_id, role, timestamp, message_order,
          provider_id, model_id, prompt_tokens, completion_tokens, total_tokens,
          cached_tokens, duration_ms, extras_json)
        VALUES ('answer', 'chat', 'assistant', 1704110400002000, 1,
          'provider', 'chat-model', 100, 20, 120, 40, 600, ?)
      ''',
        [usageExtras],
      );
      await legacy.customStatement(
        '''
        INSERT INTO message_part_rows (conversation_id, revision_id, ordinal, kind,
          payload, created_at, updated_at)
        VALUES ('chat', 'question', 0, 'text', 'What is the temperature?',
          1704110400001000, 1704110400001000),
          ('chat', 'answer', 0, 'tool_call', ?, 1704110400002000, 1704110400002000)
      ''',
        [toolResult],
      );
      // BusinessRepository JSON-encodes the string-valued preference itself.
      await legacy.customStatement(
        '''
        INSERT INTO preference_rows (key, value, updated_at) VALUES (?, ?, 1704110400000000)
      ''',
        [imageProvidersKey, jsonEncode(imageProviders)],
      );
      await legacy.customStatement(
        '''
        INSERT INTO extension_entity_rows (kind, id, owner_id, sort_order, payload, updated_at)
        VALUES (?, 'chat', 'chat', 0, ?, 1704110400002000)
      ''',
        [recallKind, recallPayload],
      );
      await legacy.customStatement(
        '''
        INSERT INTO memory_entry_rows (id, sort_order, scope, type, status, content,
          content_normalized, entry_created_at, entry_updated_at, payload, updated_at)
        VALUES ('mem_0123abcd', 0, 'global', 'instruction', 'active', 'Use Celsius',
          'use celsius', 1704110400000000, 1704110400002000, ?, 1704110400002000)
      ''',
        [memoryPayload],
      );
    } finally {
      await legacy.close();
    }
    final checkpoint = sqlite.sqlite3.open(file.path);
    try {
      checkpoint.execute('PRAGMA wal_checkpoint(TRUNCATE)');
      checkpoint.select('PRAGMA journal_mode = DELETE');
    } finally {
      checkpoint.close();
    }

    expect(SchemaMigrations.readSchemaVersion(file), 5);
    final first = await SchemaMigrations.upgradeFileInPlace(file);
    expect(first, (fromVersion: 5, toVersion: 8, upgraded: true));
    expect(SchemaMigrations.readSchemaVersion(file), 8);

    final bytes = await file.readAsBytes();
    final second = await SchemaMigrations.upgradeFileInPlace(file);
    expect(second, (fromVersion: 8, toVersion: 8, upgraded: false));
    expect(await file.readAsBytes(), bytes);

    final raw = sqlite.sqlite3.open(file.path, mode: sqlite.OpenMode.readOnly);
    try {
      expect(raw.userVersion, 8);
      expect(
        raw
            .select('SELECT id, title, assistant_id FROM conversation_rows')
            .single
            .values,
        ['chat', 'Legacy Nova chat', 'helper'],
      );
      expect(
        raw
            .select('''
        SELECT id, conversation_id, role, extras_json
        FROM message_rows ORDER BY message_order
      ''')
            .map((row) => row.values),
        [
          ['question', 'chat', 'user', '{}'],
          ['answer', 'chat', 'assistant', usageExtras],
        ],
      );
      expect(
        raw
            .select('''
        SELECT revision_id, payload FROM message_part_rows ORDER BY part_id
      ''')
            .map((row) => row.values),
        [
          ['question', 'What is the temperature?'],
          ['answer', toolResult],
        ],
      );
      expect(
        raw.select('SELECT key, value FROM preference_rows').single.values,
        [imageProvidersKey, jsonEncode(imageProviders)],
      );
      expect(
        raw
            .select(
              'SELECT kind, id, owner_id, payload FROM extension_entity_rows',
            )
            .single
            .values,
        [recallKind, 'chat', 'chat', recallPayload],
      );
      expect(
        raw.select('SELECT id, payload FROM memory_entry_rows').single.values,
        ['mem_0123abcd', memoryPayload],
      );

      final event = raw.select('''
        SELECT message_id, conversation_id, assistant_id, provider_id, model_id,
          purpose, source, input_tokens, output_tokens, cache_read_tokens,
          cache_write_tokens, reasoning_tokens, estimated, duration_ms
        FROM usage_event_rows
      ''').single;
      expect(event.values, [
        'answer',
        'chat',
        'helper',
        'provider',
        'chat-model',
        'chat',
        'backfill',
        100,
        20,
        40,
        7,
        3,
        0,
        600,
      ]);
      expect(
        raw
            .select('''
        SELECT requests, estimated_requests, input_tokens, output_tokens,
          cache_read_tokens, cache_write_tokens, reasoning_tokens
        FROM usage_day_rows
      ''')
            .single
            .values,
        [1, 0, 100, 20, 40, 7, 3],
      );
    } finally {
      raw.close();
    }
  });
}
