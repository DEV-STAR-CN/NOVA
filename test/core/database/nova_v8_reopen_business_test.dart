import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'package:Kelivo/core/database/app_database.dart';
import 'package:Kelivo/core/database/business_repository.dart';
import 'package:Kelivo/core/database/business_settings_router.dart';
import 'package:Kelivo/core/database/media_repository.dart';
import 'package:Kelivo/core/database/schema_migrations.dart';
import 'package:Kelivo/core/database/usage_ledger_repository.dart';
import 'package:Kelivo/core/models/media_creation.dart';
import 'package:Kelivo/core/models/usage_event.dart';

import '../../support/business_preferences_test_harness.dart';
import 'generated_schema/schema_v8.dart' as v8;

// Synthetic rows a published schema 8 install left behind. The ids only exist
// inside this fixture and the provider URL is a reserved example domain.
const _conversationId = 'conv-nova-139';
const _questionId = 'question-nova-139';
const _answerId = 'answer-nova-139';
const _topicId = 'topic-nova-139';
const _batchId = 'batch-nova-139';
const _itemId = 'item-nova-139';
const _localDay = 20240102;
const _imageProvidersKey = 'image_gen_providers_v1';
const _imageProviders =
    '[{"id":"images","name":"Synthetic images",'
    '"baseUrl":"https://images.example.invalid/v1","apiKey":"",'
    '"enabled":true,"protocol":"openai","models":'
    '[{"id":"model-1","model":"image-fixture","enabled":true}]}]';
const _waitGameKey = BusinessKeyRegistry.creationWaitGameKey;
const _autoTitleKey = BusinessKeyRegistry.creationAutoTitleKey;

final _publishedAt = DateTime.utc(2024, 1, 2, 3, 4, 5);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test(
    'a published schema 8 file keeps creation, usage, chat and image '
    'providers readable across a reopen',
    () async {
      final harness = await BusinessPreferencesTestHarness.create();
      addTearDown(harness.dispose);

      await _writePublishedV8File(harness.file);
      expect(
        SchemaMigrations.readSchemaVersion(harness.file),
        AppDatabase.currentSchemaVersion,
      );

      final published = await harness.open();
      expect(
        published.database.schemaVersion,
        AppDatabase.currentSchemaVersion,
      );
      await _expectPublishedContent(published);
      expect(published.preferences.containsKey(_waitGameKey), isFalse);

      // A preference this source tree registers is added next to the shipped
      // ones instead of replacing them.
      expect(
        BusinessKeyRegistry.classify(_waitGameKey),
        BusinessKeyDisposition.preference,
      );
      expect(
        await published.preferences.setString(
          _waitGameKey,
          CreationWaitGame.snake.name,
        ),
        isTrue,
      );
      await published.close();

      final reopened = await harness.open();
      expect(
        reopened.database.schemaVersion,
        AppDatabase.currentSchemaVersion,
      );
      await _expectPublishedContent(reopened);
      expect(
        reopened.preferences.getString(_waitGameKey),
        CreationWaitGame.snake.name,
      );
      expect(await BusinessRepository(reopened.database).preferenceSnapshot(), {
        _imageProvidersKey: _imageProviders,
        _waitGameKey: CreationWaitGame.snake.name,
      });
      await reopened.close();

      expect(
        SchemaMigrations.readSchemaVersion(harness.file),
        AppDatabase.currentSchemaVersion,
      );
    },
  );

  test(
    'source-registered preferences written to a new database survive a cold '
    'file reopen',
    () async {
      final harness = await BusinessPreferencesTestHarness.create();
      addTearDown(harness.dispose);

      final first = await harness.open();
      expect(first.database.schemaVersion, AppDatabase.currentSchemaVersion);
      expect(first.preferences.containsKey(_waitGameKey), isFalse);
      expect(first.preferences.containsKey(_autoTitleKey), isFalse);
      for (final key in [_waitGameKey, _autoTitleKey]) {
        expect(
          BusinessKeyRegistry.classify(key),
          BusinessKeyDisposition.preference,
          reason: key,
        );
      }
      expect(
        await first.preferences.setString(
          _waitGameKey,
          CreationWaitGame.brick.name,
        ),
        isTrue,
      );
      expect(await first.preferences.setBool(_autoTitleKey, false), isTrue);
      await first.close();

      final second = await harness.open();
      expect(
        second.preferences.getString(_waitGameKey),
        CreationWaitGame.brick.name,
      );
      expect(second.preferences.getBool(_autoTitleKey), isFalse);
      expect(
        (await second.database.select(second.database.preferenceRows).get())
            .map((row) => row.key)
            .toSet(),
        {_waitGameKey, _autoTitleKey},
      );
      await second.close();

      expect(
        SchemaMigrations.readSchemaVersion(harness.file),
        AppDatabase.currentSchemaVersion,
      );
    },
  );
}

/// Reads timestamps as the stored microseconds, independent of the local zone.
int _microseconds(DateTime value) => value.microsecondsSinceEpoch;

/// Writes the file a published schema 8 build leaves on disk.
///
/// The frozen snapshot owns the DDL, so the fixture describes what an
/// installed database already contains without leaning on today's table DSL.
Future<void> _writePublishedV8File(File file) async {
  final base = _publishedAt.microsecondsSinceEpoch;
  final database = v8.DatabaseAtV8(NativeDatabase(file));
  try {
    await database.customStatement('PRAGMA user_version = 8;');
    await database.customStatement('PRAGMA foreign_keys = ON;');
    await database.customStatement(
      'INSERT INTO conversation_rows '
      '(id, title, created_at, updated_at, assistant_id) '
      'VALUES (?, ?, ?, ?, ?);',
      [
        _conversationId,
        'Synthetic Nova chat',
        base,
        base + 3000000,
        'assistant-synthetic',
      ],
    );
    await database.customStatement(
      'INSERT INTO message_rows '
      '(id, conversation_id, role, timestamp, message_order) '
      'VALUES (?, ?, ?, ?, ?);',
      [_questionId, _conversationId, 'user', base, 0],
    );
    await database.customStatement(
      'INSERT INTO message_rows '
      '(id, conversation_id, role, timestamp, message_order, provider_id, '
      'model_id, prompt_tokens, completion_tokens, cached_tokens, '
      'total_tokens, duration_ms) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
      [
        _answerId,
        _conversationId,
        'assistant',
        base + 1000000,
        1,
        'provider-synthetic',
        'chat-model',
        100,
        20,
        40,
        120,
        600,
      ],
    );
    await database.customStatement(
      'INSERT INTO message_part_rows '
      '(conversation_id, revision_id, ordinal, kind, payload, created_at, '
      'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?);',
      [
        _conversationId,
        _questionId,
        0,
        'text',
        'What is the synthetic temperature?',
        base,
        base,
      ],
    );
    await database.customStatement(
      'INSERT INTO message_part_rows '
      '(conversation_id, revision_id, ordinal, kind, payload, created_at, '
      'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?);',
      [
        _conversationId,
        _answerId,
        0,
        'text',
        '21 °C',
        base + 1000000,
        base + 1000000,
      ],
    );
    await database.customStatement(
      'INSERT INTO generation_topic_rows '
      '(id, title, title_source, created_at, updated_at) '
      'VALUES (?, ?, ?, ?, ?);',
      [_topicId, 'Synthetic creations', 'auto', base, base + 3000000],
    );
    await database.customStatement(
      'INSERT INTO generation_batch_rows '
      '(id, topic_id, provider_id, model_id, mode, prompt, params_json, '
      'references_json, status, source, created_at, started_at, finished_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
      [
        _batchId,
        _topicId,
        'images',
        'image-fixture',
        'image',
        'A synthetic lighthouse',
        '{"size":"1024x1024"}',
        '[]',
        'succeeded',
        'workbench',
        base,
        base + 1000000,
        base + 3000000,
      ],
    );
    await database.customStatement(
      'INSERT INTO generation_item_rows '
      '(id, batch_id, ordinal, mode, path, mime, byte_size, favorite, status, '
      'created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
      [
        _itemId,
        _batchId,
        0,
        'image',
        'file:///synthetic/creations/lighthouse.png',
        'image/png',
        2048,
        0,
        'ready',
        base + 2000000,
      ],
    );
    await database.customStatement(
      'INSERT INTO usage_event_rows '
      '(timestamp, local_day, purpose, provider_id, model_id, assistant_id, '
      'conversation_id, message_id, input_tokens, output_tokens, '
      'cache_read_tokens, cache_write_tokens, reasoning_tokens, estimated, '
      'status, duration_ms, ttft_ms, cost_micros, currency, source) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
      [
        base + 1000000,
        _localDay,
        'chat',
        'provider-synthetic',
        'chat-model',
        'assistant-synthetic',
        _conversationId,
        _answerId,
        100,
        20,
        40,
        7,
        3,
        0,
        'ok',
        600,
        100,
        1200,
        'USD',
        'live',
      ],
    );
    await database.customStatement(
      'INSERT INTO usage_day_rows '
      '(local_day, provider_id, model_id, purpose, assistant_id, currency, '
      'requests, estimated_requests, input_tokens, output_tokens, '
      'cache_read_tokens, cache_write_tokens, reasoning_tokens, cost_micros, '
      'speed_tokens, speed_ms) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
      [
        _localDay,
        'provider-synthetic',
        'chat-model',
        'chat',
        'assistant-synthetic',
        'USD',
        1,
        0,
        100,
        20,
        40,
        7,
        3,
        1200,
        20,
        500,
      ],
    );
    await database.customStatement(
      'INSERT INTO preference_rows (key, value, updated_at) '
      'VALUES (?, ?, ?);',
      [_imageProvidersKey, jsonEncode(_imageProviders), base],
    );
  } finally {
    await database.close();
  }
  // A file the shipped build left behind carries no journal sidecars.
  final fold = sqlite.sqlite3.open(file.path);
  try {
    fold.execute('PRAGMA wal_checkpoint(TRUNCATE);');
    fold.select('PRAGMA journal_mode = DELETE;');
  } finally {
    fold.close();
  }
}

/// Reads the published rows through the app's own repositories and asserts the
/// exact shapes, so a silently rewritten or dropped row fails the fixture.
Future<void> _expectPublishedContent(
  BusinessPreferencesTestSession session,
) async {
  final database = session.database;
  final base = _publishedAt.microsecondsSinceEpoch;

  final conversation = await database
      .select(database.conversationRows)
      .getSingle();
  expect(conversation.id, _conversationId);
  expect(conversation.title, 'Synthetic Nova chat');
  expect(conversation.assistantId, 'assistant-synthetic');
  expect(_microseconds(conversation.createdAt), base);
  expect(_microseconds(conversation.updatedAt), base + 3000000);

  final messages = await (database.select(
    database.messageRows,
  )..orderBy([(row) => OrderingTerm.asc(row.messageOrder)])).get();
  expect(messages.map((message) => message.id), [_questionId, _answerId]);
  expect(messages.map((message) => message.role), ['user', 'assistant']);
  expect(messages.map((message) => message.timestamp).map(_microseconds), [
    base,
    base + 1000000,
  ]);
  final answer = messages.last;
  expect([
    answer.providerId,
    answer.modelId,
    answer.promptTokens,
    answer.completionTokens,
    answer.cachedTokens,
    answer.totalTokens,
    answer.durationMs,
  ], [
    'provider-synthetic',
    'chat-model',
    100,
    20,
    40,
    120,
    600,
  ]);

  final parts = await (database.select(
    database.messagePartRows,
  )..orderBy([(row) => OrderingTerm.asc(row.partId)])).get();
  expect([
    for (final part in parts) [part.revisionId, part.ordinal, part.kind],
  ], [
    [_questionId, 0, 'text'],
    [_answerId, 0, 'text'],
  ]);
  expect(parts.map((part) => part.payload), [
    'What is the synthetic temperature?',
    '21 °C',
  ]);

  final media = MediaRepository(database);
  expect(await media.hasCreations, isTrue);
  expect(await media.batchesForTopic(_topicId), [_batchId]);
  final batch = await media.batch(_batchId);
  expect([
    batch?.mode,
    batch?.status,
    batch?.source,
    batch?.providerId,
    batch?.modelId,
    batch?.prompt,
  ], [
    MediaMode.image,
    GenerationStatus.succeeded,
    GenerationSource.workbench,
    'images',
    'image-fixture',
    'A synthetic lighthouse',
  ]);
  final items = await media.itemsForBatch(_batchId);
  expect([
    for (final item in items) [
      item.id,
      item.ordinal,
      item.mode,
      item.status,
      item.favorite,
      item.path,
      item.byteSize,
    ],
  ], [
    [
      _itemId,
      0,
      MediaMode.image,
      GenerationItemStatus.ready,
      false,
      'file:///synthetic/creations/lighthouse.png',
      2048,
    ],
  ]);

  final requests = await UsageLedgerRepository(
    database,
  ).queryRequests(dayStart: _localDay, dayEnd: _localDay);
  final request = requests.single;
  expect([
    request.localDay,
    request.purpose,
    request.providerId,
    request.modelId,
    request.conversationTitle,
    request.inputTokens,
    request.outputTokens,
    request.cacheReadTokens,
    request.costMicros,
    request.currency,
    request.backfilled,
  ], [
    _localDay,
    UsagePurpose.chat,
    'provider-synthetic',
    'chat-model',
    'Synthetic Nova chat',
    100,
    20,
    40,
    1200,
    'USD',
    false,
  ]);
  final day = await database.select(database.usageDayRows).getSingle();
  expect([
    day.requests,
    day.estimatedRequests,
    day.inputTokens,
    day.outputTokens,
    day.cacheReadTokens,
    day.cacheWriteTokens,
    day.reasoningTokens,
    day.costMicros,
    day.currency,
    day.speedTokens,
    day.speedMs,
  ], [1, 0, 100, 20, 40, 7, 3, 1200, 'USD', 20, 500]);

  expect(session.preferences.getString(_imageProvidersKey), _imageProviders);
}
