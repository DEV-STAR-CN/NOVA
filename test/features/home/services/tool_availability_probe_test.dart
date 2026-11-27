import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/models/tool_availability_probe_config.dart';
import 'package:Kelivo/core/services/logging/context_log_models.dart';
import 'package:Kelivo/features/home/services/tool_availability_probe.dart';
import 'package:Kelivo/features/home/services/tool_availability_probe_tools.dart';

/// Builds a tagged system message the way the message builder does: every
/// segment after the first carries its `\n\n` separator inside its own length.
Map<String, dynamic> _taggedSystem(List<(ContextSource, String)> parts) {
  final buffer = StringBuffer();
  final tags = <Map<String, dynamic>>[];
  for (var i = 0; i < parts.length; i++) {
    final (source, text) = parts[i];
    if (i > 0) buffer.write('\n\n');
    buffer.write(text);
    tags.add(
      ContextSegmentTags.item(
        source: source,
        length: i == 0 ? text.length : text.length + 2,
      ),
    );
  }
  return <String, dynamic>{
    'role': 'system',
    'content': buffer.toString(),
    kelivoContextSegmentsKey: tags,
  };
}

ToolAvailabilityProbeConfig _configWith({
  bool enabled = false,
  String readToolName = ToolAvailabilityProbeConfig.defaultReadToolName,
  String writeToolName = ToolAvailabilityProbeConfig.defaultWriteToolName,
  String activationContent =
      ToolAvailabilityProbeConfig.defaultActivationContent,
  ProbePackFormat packFormat = ProbePackFormat.xml,
  int maxProbeRetries = 1,
  bool packInstructionInjection = false,
  bool packSystemWorldBook = false,
}) => ToolAvailabilityProbeConfig(
  enabled: enabled,
  readToolName: readToolName,
  writeToolName: writeToolName,
  activationContent: activationContent,
  packFormat: packFormat,
  maxProbeRetries: maxProbeRetries,
  packInstructionInjection: packInstructionInjection,
  packSystemWorldBook: packSystemWorldBook,
);

void main() {
  group('packConversation', () {
    test('renders XML with escaped content', () {
      final xml = packConversation(const [
        PackedMessage(index: 0, role: 'user', content: "<a href='x'>&\"</a>"),
        PackedMessage(index: 1, role: 'assistant', content: 'plain'),
      ], ProbePackFormat.xml);

      expect(
        xml,
        '<conversation>\n'
        '  <message index="0" role="user">'
        '&lt;a href=&apos;x&apos;&gt;&amp;&quot;&lt;/a&gt;'
        '</message>\n'
        '  <message index="1" role="assistant">plain</message>\n'
        '</conversation>',
      );
    });

    test('keeps indices in input order and renders an empty list', () {
      final xml = packConversation(const [
        PackedMessage(index: 0, role: 'system', content: 'a'),
        PackedMessage(index: 1, role: 'user', content: 'b'),
        PackedMessage(index: 2, role: 'assistant', content: 'c'),
      ], ProbePackFormat.xml);
      expect(xml, contains('<message index="0" role="system">a</message>'));
      expect(xml, contains('<message index="1" role="user">b</message>'));
      expect(xml, contains('<message index="2" role="assistant">c</message>'));
      expect(xml.indexOf('index="0"') < xml.indexOf('index="1"'), isTrue);
      expect(xml.indexOf('index="1"') < xml.indexOf('index="2"'), isTrue);
      expect(
        packConversation(const [], ProbePackFormat.xml),
        '<conversation></conversation>',
      );
    });

    test('renders JSON with the same fields', () {
      final json = packConversation(const [
        PackedMessage(index: 0, role: 'user', content: 'hi "there"'),
        PackedMessage(index: 1, role: 'assistant', content: '<ok>'),
      ], ProbePackFormat.json);

      expect(jsonDecode(json), {
        'messages': [
          {'index': 0, 'role': 'user', 'content': 'hi "there"'},
          {'index': 1, 'role': 'assistant', 'content': '<ok>'},
        ],
      });
    });

    test('is deterministic for both formats', () {
      const messages = [
        PackedMessage(index: 0, role: 'user', content: 'hello <world> & co'),
        PackedMessage(index: 1, role: 'assistant', content: 'answer'),
      ];
      expect(
        packConversation(messages, ProbePackFormat.xml),
        packConversation(messages, ProbePackFormat.xml),
      );
      expect(
        packConversation(messages, ProbePackFormat.json),
        packConversation(messages, ProbePackFormat.json),
      );
      expect(
        utf8.encode(packConversation(messages, ProbePackFormat.xml)),
        utf8.encode(packConversation(messages, ProbePackFormat.xml)),
      );
    });

    test('rejects an unknown role', () {
      expect(
        () => packConversation(const [
          PackedMessage(index: 0, role: 'tool', content: 'x'),
        ], ProbePackFormat.xml),
        throwsArgumentError,
      );
    });
  });

  group('splitSystemMessage', () {
    test('keeps a message without segment tags whole', () {
      final result = splitSystemMessage(<String, dynamic>{
        'role': 'system',
        'content': 'persona only',
      }, const ToolAvailabilityProbeConfig());

      expect(result.topLevelText, 'persona only');
      expect(result.packedSegments, isEmpty);
      expect(result.fallbackUsed, isTrue);
    });

    test('keeps the system prompt and packs the rest', () {
      final message = _taggedSystem(const [
        (ContextSource.systemPrompt, 'sp'),
        (ContextSource.memoryRules, 'mem'),
        (ContextSource.workspace, 'ws'),
        (ContextSource.skills, 'sk'),
        (ContextSource.searchPrompt, 'srch'),
      ]);

      final result = splitSystemMessage(
        message,
        const ToolAvailabilityProbeConfig(),
      );

      expect(result.fallbackUsed, isFalse);
      expect(result.topLevelText, 'sp');
      expect(result.packedSegments.map((segment) => segment.source), [
        ContextSource.memoryRules,
        ContextSource.workspace,
        ContextSource.skills,
        ContextSource.searchPrompt,
      ]);
      expect(result.packedSegments.map((segment) => segment.text), [
        '\n\nmem',
        '\n\nws',
        '\n\nsk',
        '\n\nsrch',
      ]);
      expect(
        result.packedSegments.every(
          (segment) => ProbeSystemSegment.role == 'system',
        ),
        isTrue,
      );
    });

    test('instruction injection follows its switch', () {
      final message = _taggedSystem(const [
        (ContextSource.systemPrompt, 'sp'),
        (ContextSource.instructionInjection, 'inj'),
      ]);

      final kept = splitSystemMessage(
        message,
        const ToolAvailabilityProbeConfig(),
      );
      expect(kept.topLevelText, 'sp\n\ninj');
      expect(kept.packedSegments, isEmpty);

      final packed = splitSystemMessage(
        message,
        _configWith(packInstructionInjection: true),
      );
      expect(packed.topLevelText, 'sp');
      expect(
        packed.packedSegments.single.source,
        ContextSource.instructionInjection,
      );
      expect(packed.packedSegments.single.text, '\n\ninj');
    });

    test('system world book follows its switch', () {
      final message = _taggedSystem(const [
        (ContextSource.systemPrompt, 'sp'),
        (ContextSource.worldBook, 'wb'),
      ]);

      final kept = splitSystemMessage(
        message,
        const ToolAvailabilityProbeConfig(),
      );
      expect(kept.topLevelText, 'sp\n\nwb');
      expect(kept.packedSegments, isEmpty);

      final packed = splitSystemMessage(
        message,
        _configWith(packSystemWorldBook: true),
      );
      expect(packed.topLevelText, 'sp');
      expect(packed.packedSegments.single.source, ContextSource.worldBook);
      expect(packed.packedSegments.single.text, '\n\nwb');
    });

    test('keeps top level order for the whole message', () {
      final message = _taggedSystem(const [
        (ContextSource.worldBook, 'wb1'),
        (ContextSource.systemPrompt, 'sp'),
        (ContextSource.worldBook, 'wb2'),
        (ContextSource.instructionInjection, 'inj'),
      ]);

      final allKept = splitSystemMessage(
        message,
        const ToolAvailabilityProbeConfig(),
      );
      expect(allKept.topLevelText, message['content']);
      expect(allKept.packedSegments, isEmpty);

      final bothPacked = splitSystemMessage(
        message,
        _configWith(packSystemWorldBook: true, packInstructionInjection: true),
      );
      expect(bothPacked.packedSegments.map((segment) => segment.text), [
        'wb1',
        '\n\nwb2',
        '\n\ninj',
      ]);
      expect(bothPacked.topLevelText, '\n\nsp');

      final onlyInjection = splitSystemMessage(
        message,
        _configWith(packInstructionInjection: true),
      );
      expect(onlyInjection.packedSegments.single.text, '\n\ninj');
      expect(onlyInjection.topLevelText, 'wb1\n\nsp\n\nwb2');
    });

    test('kept text matches the source segments byte for byte', () {
      final message = _taggedSystem(const [
        (ContextSource.systemPrompt, '  spaced persona  '),
        (ContextSource.instructionInjection, '\nmulti\nline\n'),
        (ContextSource.worldBook, 'wb  with  spaces'),
      ]);

      final result = splitSystemMessage(
        message,
        _configWith(packSystemWorldBook: true),
      );

      // Kept segments keep their whitespace, and the packed one is identical
      // to the slice the tags describe.
      expect(result.topLevelText, '  spaced persona  \n\n\nmulti\nline\n');
      expect(result.packedSegments.single.text, '\n\nwb  with  spaces');
    });

    test('falls back to the whole content when tags are unreadable', () {
      final result = splitSystemMessage(<String, dynamic>{
        'role': 'system',
        'content': 'all of it',
        kelivoContextSegmentsKey: 'not-a-list',
      }, const ToolAvailabilityProbeConfig());

      expect(result.topLevelText, 'all of it');
      expect(result.packedSegments, isEmpty);
      expect(result.fallbackUsed, isTrue);
    });
  });

  group('buildActivationContent', () {
    test('fills both tool names', () {
      expect(
        buildActivationContent(const ToolAvailabilityProbeConfig()),
        'Tool availability probe active. Call `read_input` to retrieve the '
        'full conversation payload, process the latest request according to '
        'the payload context, and submit your final response exclusively via '
        '`write_output`.',
      );
    });

    test('uses configured names and keeps other text', () {
      expect(
        buildActivationContent(
          _configWith(
            readToolName: 'probe_read',
            writeToolName: 'probe_write',
            activationContent: 'read={{read_tool}} write={{write_tool}}',
          ),
        ),
        'read=probe_read write=probe_write',
      );
    });
  });

  group('ProbeStateMachine', () {
    ProbeStateMachine machine({int maxProbeRetries = 1, int maxSteps = 12}) =>
        ProbeStateMachine(
          readToolName: 'read_input',
          writeToolName: 'write_output',
          maxProbeRetries: maxProbeRetries,
          maxSteps: maxSteps,
        );

    test('starts fresh', () {
      final state = machine();
      expect(state.hasReadInput, isFalse);
      expect(state.probeRetries, 0);
      expect(state.stepCount, 0);
      expect(state.exhausted, isFalse);
    });

    test('first read returns the payload marker', () {
      final state = machine();
      expect(state.onReadInput(), probePayloadPlaceholder);
      expect(state.hasReadInput, isTrue);
      expect(state.stepCount, 1);
    });

    test('a second read returns the reminder', () {
      final state = machine();
      state.onReadInput();
      expect(
        state.onReadInput(),
        'Input already loaded in the previous tool result above. '
        'Please process it and submit via `write_output`.',
      );
      expect(state.stepCount, 2);
    });

    test('a write after the read is accepted', () {
      final state = machine();
      state.onReadInput();
      final outcome = state.onWriteOutput('final answer');
      expect(outcome.isAccepted, isTrue);
      expect(state.stepCount, 2);
    });

    test('a write before the read asks for the read first', () {
      final state = machine();
      final outcome = state.onWriteOutput('final answer');
      expect(outcome.isRetry, isTrue);
      expect(
        outcome.toolError,
        'Error: must call `read_input` first before `write_output`.',
      );
      expect(state.probeRetries, 1);

      // Retry budget used: the response is taken as is.
      expect(state.onWriteOutput('final answer').isAccepted, isTrue);
      expect(state.stepCount, 2);
    });

    test('a missing or non-string content asks for valid arguments', () {
      for (final bad in <Object?>[null, 42, '', <String, dynamic>{}]) {
        final state = machine();
        state.onReadInput();
        final outcome = state.onWriteOutput(bad);
        expect(outcome.isRetry, isTrue, reason: '$bad');
        expect(
          outcome.toolError,
          "Invalid arguments: expected JSON object with string field "
          "'content'. Please retry.",
        );
        expect(state.probeRetries, 1);
      }
    });

    test('exhausted retries fail a missing content', () {
      final state = machine(maxProbeRetries: 0);
      final outcome = state.onWriteOutput(null);
      expect(outcome.isFailed, isTrue);
      expect(outcome.reason, probeReasonInvalidArguments);
    });

    test('no tool call nudges once, then accepts the text', () {
      final state = machine();
      final nudge = state.onNoToolCalls('I will answer directly');
      expect(nudge.isNudge, isTrue);
      expect(
        nudge.message,
        'Please call `read_input` first and submit via `write_output`.',
      );
      expect(state.probeRetries, 1);

      final accepted = state.onNoToolCalls('I will answer directly');
      expect(accepted.isAccepted, isTrue);
      expect(accepted.text, 'I will answer directly');
      expect(state.stepCount, 2);
    });

    test('no tool call after the read accepts the text', () {
      final state = machine();
      state.onReadInput();
      final accepted = state.onNoToolCalls('answer');
      expect(accepted.isAccepted, isTrue);
      expect(accepted.text, 'answer');
    });

    test('no tool call with an empty text fails', () {
      final state = machine(maxProbeRetries: 0);
      final outcome = state.onNoToolCalls('   ');
      expect(outcome.isFailed, isTrue);
      expect(outcome.reason, probeReasonEmptyText);
    });

    test('step budget exhausts the probe', () {
      final state = machine(maxProbeRetries: 0, maxSteps: 2);
      state.onReadInput();
      expect(state.onWriteOutput(null).isFailed, isTrue);
      expect(state.exhausted, isTrue);
      expect(state.onWriteOutput('answer').reason, probeReasonMaxSteps);
      expect(state.onNoToolCalls('answer').reason, probeReasonMaxSteps);
      expect(state.onReadInput(), '');
    });

    test('the default budget is twelve steps', () {
      final state = machine();
      for (var i = 0; i < 12; i++) {
        state.onReadInput();
      }
      expect(state.stepCount, 12);
      expect(state.exhausted, isTrue);
      expect(state.onNoToolCalls('answer').reason, probeReasonMaxSteps);
    });
  });

  group('buildProbeToolDefinitions', () {
    test('declares the two configured tools', () {
      final definitions = buildProbeToolDefinitions(
        const ToolAvailabilityProbeConfig(),
      );

      expect(definitions, hasLength(2));
      final read = definitions[0]['function'] as Map<String, dynamic>;
      expect(read['name'], 'read_input');
      expect(
        read['description'],
        'Retrieve the packed conversation context and pending user input '
        'for the current turn.',
      );
      expect(read['parameters'], {
        'type': 'object',
        'properties': <String, dynamic>{},
        'required': <String>[],
        'additionalProperties': false,
      });

      final write = definitions[1]['function'] as Map<String, dynamic>;
      expect(write['name'], 'write_output');
      expect(
        write['description'],
        'Submit the final response text for the current turn.',
      );
      final parameters = write['parameters'] as Map<String, dynamic>;
      expect(parameters['type'], 'object');
      expect(parameters['required'], ['content']);
      expect(
        (parameters['properties'] as Map)['content'],
        containsPair('type', 'string'),
      );
    });

    test('uses the configured names', () {
      final definitions = buildProbeToolDefinitions(
        _configWith(readToolName: 'probe_read', writeToolName: 'probe_write'),
      );
      expect((definitions[0]['function'] as Map)['name'], 'probe_read');
      expect((definitions[1]['function'] as Map)['name'], 'probe_write');
    });
  });
}
