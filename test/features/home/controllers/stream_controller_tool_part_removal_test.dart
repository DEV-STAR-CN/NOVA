import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/features/chat/widgets/chat_message_widget.dart';
import 'package:Kelivo/features/home/controllers/stream_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/business_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(const {});

  const messageId = 'assistant-message';

  ToolUIPart card(String id, String content) => ToolUIPart(
    id: id,
    toolName: 'search_web',
    arguments: const <String, dynamic>{},
    content: content,
  );

  StreamController buildController(SettingsProvider settings) {
    return StreamController(
      onStateChanged: () {},
      getSettingsProvider: () => settings,
      getCurrentConversationId: () => 'conversation-1',
    );
  }

  testWidgets('removeToolPart 只删指定卡片，其余卡片保持顺序与内容', (tester) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    final controller = buildController(settings);
    final notifier = controller.streamingContentNotifier.getNotifier(messageId);
    controller.setToolParts(messageId, [
      card('a', 'first'),
      card('b', 'second'),
      card('c', 'third'),
    ]);
    final versionBefore = notifier.value.toolPartsVersion;

    controller.removeToolPart(messageId, 'b');

    final parts = controller.getToolParts(messageId)!;
    expect(parts.map((part) => part.id).toList(), ['a', 'c']);
    expect(parts.map((part) => part.content).toList(), ['first', 'third']);
    // The card list is what the timeline watches, so the removal must publish.
    expect(notifier.value.toolPartsVersion, greaterThan(versionBefore));

    // An id that is not on screen changes nothing.
    controller.removeToolPart(messageId, 'b');
    expect(
      controller.getToolParts(messageId)!.map((part) => part.id).toList(),
      ['a', 'c'],
    );

    controller.dispose();
  });

  testWidgets('removeToolPart 对没有卡片的会话是空操作', (tester) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    final controller = buildController(settings);

    controller.removeToolPart(messageId, 'a');

    expect(controller.getToolParts(messageId), isNull);
    controller.dispose();
  });
}
