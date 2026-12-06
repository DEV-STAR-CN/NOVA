import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/models/assistant.dart';
import '../../../core/models/context_recall_store.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../core/services/api/chat_api_service.dart';
import '../../../core/services/chat/chat_service.dart';
import '../../../core/services/context/context_recall.dart';
import '../../../utils/sandbox_path_resolver.dart';
import '../../model/utils/ocr_model_capability.dart';

/// Non-streaming text call used for one summary. Injectable for tests.
typedef ContextSummaryCall =
    Future<String> Function({
      required ProviderConfig config,
      required String modelId,
      required String prompt,
      List<String>? imagePaths,
    });

/// Generates short summaries for images and tool results that were replaced by
/// placeholders, so a placeholder still carries what the item was about.
///
/// Summaries are lazy: the request that first omits an item keeps its metadata
/// placeholder, and the summary appears in a later request. Every failure is
/// swallowed — summarization must never block or break a conversation.
class ContextSummaryService {
  ContextSummaryService({
    ContextSummaryCall? generate,
    bool Function(
      SettingsProvider settings,
      String providerKey,
      String modelId,
    )?
    supportsImageInput,
  }) : _generate = generate ?? _defaultGenerate,
       _supportsImageInput = supportsImageInput ?? modelSupportsOcrImageInput;

  static const int maxSourceChars = 6000;
  static const int maxSummaryChars = 300;
  static const String _promptTemplate =
      'Summarize the following {kind} in at most 2 sentences (<= 120 words). '
      'Focus on facts that may matter later in the conversation. '
      'Reply with the summary only.';

  final ContextSummaryCall _generate;
  final bool Function(SettingsProvider, String, String) _supportsImageInput;
  final Set<String> _inFlight = {};

  /// True while [itemId] has a request in flight in this service instance.
  bool isPending(String itemId) => _inFlight.contains(itemId);

  static Future<String> _defaultGenerate({
    required ProviderConfig config,
    required String modelId,
    required String prompt,
    List<String>? imagePaths,
  }) => ChatApiService.generateText(
    config: config,
    modelId: modelId,
    prompt: prompt,
    skipImageParsing: true,
    imagePaths: imagePaths,
  );

  /// Queues summaries for [items] that need one. Never throws.
  Future<void> ensureSummaries({
    required String conversationId,
    required List<ContextRecallItem> items,
    required Assistant assistant,
    required SettingsProvider settings,
    required ChatService chatService,
  }) async {
    if (!assistant.contextSummaryEnabled) return;
    final providerKey = settings.summaryModelProvider;
    final modelId = settings.summaryModelId;
    if (providerKey == null || modelId == null) return;
    try {
      final visionModel = _supportsImageInput(settings, providerKey, modelId);
      final store = await chatService.contextRecallStore(conversationId);
      for (final item in items) {
        if (store.hasSummaryOrFailure(item.id) || _inFlight.contains(item.id)) {
          continue;
        }
        if (item.kind == ContextRecallKind.image && !visionModel) continue;
        final imagePath = item.kind == ContextRecallKind.image
            ? SandboxPathResolver.resolveForIo(item.sourceUri ?? '')
            : null;
        if (item.kind == ContextRecallKind.image && imagePath == null) continue;
        unawaited(
          _summarize(
            conversationId: conversationId,
            item: item,
            imagePath: imagePath,
            text: _sourceText(item),
            providerKey: providerKey,
            modelId: modelId,
            settings: settings,
            chatService: chatService,
          ),
        );
      }
    } catch (error) {
      debugPrint('Context summary queueing failed: $error');
    }
  }

  String _sourceText(ContextRecallItem item) =>
      (item.sourceText ?? '').length > maxSourceChars
      ? item.sourceText!.substring(0, maxSourceChars)
      : (item.sourceText ?? '');

  Future<void> _summarize({
    required String conversationId,
    required ContextRecallItem item,
    required String? imagePath,
    required String text,
    required String providerKey,
    required String modelId,
    required SettingsProvider settings,
    required ChatService chatService,
  }) async {
    if (!_inFlight.add(item.id)) return;
    try {
      final prompt = _promptTemplate.replaceFirst(
        '{kind}',
        item.kind == ContextRecallKind.image ? 'image' : 'tool result',
      );
      final summary = (await _generate(
        config: settings.getProviderConfig(providerKey),
        modelId: modelId,
        prompt: text.isEmpty ? prompt : '$prompt\n\n$text',
        imagePaths: imagePath == null ? null : [imagePath],
      )).trim();
      await chatService.updateContextRecallStore(
        conversationId,
        (store) => store.withSummary(
          item.id,
          ContextRecallSummaryEntry(
            summary: summary.length > maxSummaryChars
                ? summary.substring(0, maxSummaryChars)
                : summary,
            kind: item.kind,
            label: item.label,
            createdAtMillis: item.createdAtMillis ?? 0,
          ),
        ),
      );
    } catch (error) {
      debugPrint('Context summary failed for ${item.id}: $error');
      await _recordFailure(conversationId, item, chatService);
    } finally {
      _inFlight.remove(item.id);
    }
  }

  Future<void> _recordFailure(
    String conversationId,
    ContextRecallItem item,
    ChatService chatService,
  ) async {
    try {
      await chatService.updateContextRecallStore(
        conversationId,
        (store) => store.withSummary(
          item.id,
          ContextRecallSummaryEntry(
            summary: '',
            kind: item.kind,
            label: item.label,
            createdAtMillis: item.createdAtMillis ?? 0,
            failed: true,
          ),
        ),
      );
    } catch (error) {
      debugPrint('Context summary failure record failed: $error');
    }
  }
}
