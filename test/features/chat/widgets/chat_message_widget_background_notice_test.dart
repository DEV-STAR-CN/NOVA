import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:Kelivo/core/models/chat_message.dart';
import 'package:Kelivo/core/providers/assistant_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/providers/tts_provider.dart';
import 'package:Kelivo/core/providers/user_provider.dart';
import 'package:Kelivo/features/chat/widgets/chat_message_widget.dart';
import 'package:Kelivo/features/home/services/ask_user_interaction_service.dart';
import 'package:Kelivo/features/home/services/background_execution.dart';
import 'package:Kelivo/features/home/services/tool_approval_service.dart';
import 'package:Kelivo/icons/lucide_adapter.dart';
import 'package:Kelivo/l10n/app_localizations.dart';

import '../../../support/business_test_harness.dart';
import '../../../support/markdown_render_helpers.dart';

/// Wraps one message in the providers the chat bubble reads.
Future<Widget> _harness(Widget message) async {
  final settings = SettingsProvider(createBusinessTestPreferences());
  await settings.loaded;
  addTearDown(settings.dispose);
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<SettingsProvider>.value(value: settings),
      ChangeNotifierProvider(
        create: (_) =>
            AssistantProvider(preferences: createBusinessTestPreferences()),
      ),
      ChangeNotifierProvider(
        create: (_) =>
            UserProvider(preferences: createBusinessTestPreferences()),
      ),
      ChangeNotifierProvider(
        create: (_) =>
            TtsProvider(preferences: createBusinessTestPreferences()),
      ),
      ChangeNotifierProvider(create: (_) => AskUserInteractionService()),
      ChangeNotifierProvider(create: (_) => ToolApprovalService()),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: message),
    ),
  );
}

ChatMessageWidget _message(String id, String content) => ChatMessageWidget(
  message: ChatMessage(
    id: id,
    role: 'user',
    conversationId: 'chat',
    content: content,
  ),
  showModelIcon: false,
);

Finder _capsule(String messageId) =>
    find.byKey(ValueKey('background-notice-capsule:$messageId'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a background notice collapses into a one-line capsule', (
    tester,
  ) async {
    final notice = BackgroundExecutionPolicy.noticeMessage(
      toolName: 'web_fetch',
      isError: false,
      content: 'the whole fetched page',
      recallId: 'tr_abc',
    );
    await tester.pumpWidget(await _harness(_message('notice-1', notice)));
    await tester.pump();

    expect(find.text('Background task complete · web_fetch'), findsOneWidget);
    expect(_capsule('notice-1'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Icon && widget.icon == Lucide.Timer,
      ),
      findsOneWidget,
    );
    // The notice body stays folded away until the capsule is tapped.
    expect(renderedParagraphsWith('Status: success'), isEmpty);
    expect(renderedParagraphsWith('Preview: the whole fetched page'), isEmpty);
    expect(renderedParagraphsWith('[Background task completed'), isEmpty);
    expect(find.text('—'), findsNothing);
  });

  testWidgets('a failed background notice shows the failed label', (
    tester,
  ) async {
    final notice = BackgroundExecutionPolicy.noticeMessage(
      toolName: 'memory_delete',
      isError: true,
      content: 'boom',
    );
    await tester.pumpWidget(await _harness(_message('notice-2', notice)));
    await tester.pump();

    expect(find.text('Background task failed · memory_delete'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Icon && widget.icon == Lucide.CircleAlert,
      ),
      findsOneWidget,
    );
  });

  testWidgets('tapping the capsule expands and folds the notice body', (
    tester,
  ) async {
    final notice = BackgroundExecutionPolicy.noticeMessage(
      toolName: 'web_fetch',
      isError: false,
      content: 'the whole fetched page',
    );
    await tester.pumpWidget(await _harness(_message('notice-3', notice)));
    await tester.pump();

    await tester.tap(_capsule('notice-3'));
    await tester.pumpAndSettle();

    expect(renderedParagraphsWith('Status: success'), hasLength(1));
    expect(
      renderedParagraphsWith('Preview: the whole fetched page'),
      hasLength(1),
    );

    await tester.tap(_capsule('notice-3'));
    await tester.pumpAndSettle();

    expect(renderedParagraphsWith('Status: success'), isEmpty);
    expect(find.text('Background task complete · web_fetch'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long-pressing the capsule opens the user message menu', (
    tester,
  ) async {
    final notice = BackgroundExecutionPolicy.noticeMessage(
      toolName: 'web_fetch',
      isError: false,
      content: 'the whole fetched page',
    );
    await tester.pumpWidget(await _harness(_message('notice-4', notice)));
    await tester.pump();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(ChatMessageWidget)),
    )!;

    await tester.longPress(_capsule('notice-4'));
    await tester.pumpAndSettle();

    expect(find.text(l10n.shareProviderSheetCopyButton), findsOneWidget);
    expect(find.text(l10n.messageMoreSheetDelete), findsOneWidget);

    // Tapping the barrier dismisses the menu without touching the message.
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();

    expect(find.text(l10n.messageMoreSheetDelete), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an ordinary user message keeps its text bubble', (
    tester,
  ) async {
    await tester.pumpWidget(
      await _harness(_message('plain-1', 'Please fetch that page for me.')),
    );
    await tester.pump();

    expect(_capsule('plain-1'), findsNothing);
    expect(
      find.byKey(const ValueKey('user-message-text-bubble:plain-1')),
      findsOneWidget,
    );
    expect(
      renderedParagraphsWith('Please fetch that page for me.'),
      hasLength(1),
    );
  });
}
