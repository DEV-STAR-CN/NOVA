import 'package:Kelivo/core/models/tool_availability_probe_config.dart';
import 'package:Kelivo/core/services/logging/context_log_models.dart';
import 'package:Kelivo/core/utils/multimodal_input_utils.dart';
import 'package:Kelivo/features/home/services/tool_availability_probe.dart';
import 'package:Kelivo/features/home/services/tool_availability_probe_assembly.dart';
import 'package:Kelivo/features/home/services/tool_availability_probe_tools.dart';
import 'package:flutter_test/flutter_test.dart';

/// A prepared conversation: tagged system message, one plain turn, one
/// assistant turn and the current user turn carrying an image part and the
/// attachment side channel.
List<Map<String, dynamic>> conversation() {
  const persona = 'You are Nova.';
  const history = 'HISTORY';
  return <Map<String, dynamic>>[
    <String, dynamic>{
      'role': 'system',
      'content': '$history\n\n$persona',
      kelivoContextSegmentsKey: <Map<String, dynamic>>[
        <String, dynamic>{
          'source': ContextSource.chatHistory.wireName,
          'length': history.length,
        },
        <String, dynamic>{
          'source': ContextSource.systemPrompt.wireName,
          'length': '\n\n$persona'.length,
        },
      ],
    },
    <String, dynamic>{
      'role': 'user',
      'content': 'First question',
      multimodalInternalMediaPathsKey: <Map<String, dynamic>>[
        <String, dynamic>{'uri': r'C:\shots\photo.png'},
      ],
    },
    <String, dynamic>{'role': 'assistant', 'content': 'First answer'},
    <String, dynamic>{
      'role': 'user',
      'content': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'text', 'text': 'Latest question'},
        <String, dynamic>{
          'type': 'image_url',
          'image_url': <String, dynamic>{
            'url': 'data:image/png;base64,AAAIMAGEBYTES',
          },
        },
      ],
      multimodalInternalMediaPathsKey: <Map<String, dynamic>>[
        <String, dynamic>{'uri': '/home/nova/current.png'},
      ],
      multimodalInternalDocumentPathsKey: <Map<String, dynamic>>[
        <String, dynamic>{'uri': '/home/nova/report.pdf', 'name': 'report'},
      ],
    },
  ];
}

List<Map<String, dynamic>> baselineToolDefs() => <Map<String, dynamic>>[
  <String, dynamic>{
    'type': 'function',
    'function': <String, dynamic>{
      'name': 'search_web',
      'parameters': <String, dynamic>{'type': 'object'},
    },
  },
];

void main() {
  const config = ToolAvailabilityProbeConfig();
  final enabled = config.copyWith(enabled: true);

  test('a disabled probe leaves the prepared request untouched', () {
    final messages = conversation();
    final baselineMessages = conversation();
    final tools = baselineToolDefs();
    final baselineTools = baselineToolDefs();

    final assembly = applyToolAvailabilityProbe(
      apiMessages: messages,
      toolDefs: tools,
      config: config,
    );

    expect(assembly, isNull);
    expect(messages, baselineMessages);
    expect(tools, baselineTools);
  });

  test('an invalid config leaves the prepared request untouched', () {
    final messages = conversation();
    final baselineMessages = conversation();
    final tools = baselineToolDefs();
    final baselineTools = baselineToolDefs();

    // Same read and write name: validate() reports `sameName`.
    final assembly = applyToolAvailabilityProbe(
      apiMessages: messages,
      toolDefs: tools,
      config: enabled.copyWith(writeToolName: 'read_input'),
    );

    expect(assembly, isNull);
    expect(messages, baselineMessages);
    expect(tools, baselineTools);
  });

  test('an enabled probe sends one activation turn and packs the rest', () {
    final messages = conversation();
    final tools = baselineToolDefs();
    final currentMedia = messages.last[multimodalInternalMediaPathsKey];

    final assembly = applyToolAvailabilityProbe(
      apiMessages: messages,
      toolDefs: tools,
      config: enabled,
    );

    expect(assembly, isNotNull);
    expect(messages, assembly!.apiMessages);
    expect(messages, hasLength(2));
    expect(messages.first['role'], 'system');
    // The separator belongs to the kept segment, so the original text survives.
    expect(messages.first['content'], '\n\nYou are Nova.');
    expect(messages.last['role'], 'user');
    expect(messages.last['content'], buildActivationContent(enabled));
    // The current turn keeps its attachments on the activation message.
    expect(messages.last[multimodalInternalMediaPathsKey], same(currentMedia));
    expect(
      (messages.last[multimodalInternalDocumentPathsKey] as List).single,
      containsPair('uri', '/home/nova/report.pdf'),
    );

    expect(tools, hasLength(baselineToolDefs().length + 2));
    expect(
      tools.sublist(baselineToolDefs().length),
      buildProbeToolDefinitions(enabled),
    );

    final payload = assembly.payload;
    // Every text turn of the conversation reaches the payload in order.
    expect(payload, contains('First question'));
    expect(payload, contains('First answer'));
    expect(payload, contains('Latest question'));
    // The packed system segment travels as its own message.
    expect(payload, contains('role="system"'));
    expect(payload, contains('HISTORY'));
    expect(
      payload.indexOf('HISTORY'),
      lessThan(payload.indexOf('First question')),
    );
    // Tool calls, reasoning and media never reach the payload.
    expect(payload, isNot(contains('image_url')));
    expect(payload, isNot(contains('AAAIMAGEBYTES')));
    // An older turn only leaves a readable note of what was attached.
    expect(payload, contains('[Attachment: photo.png]'));
    expect(payload, isNot(contains('[Attachment: current.png]')));
  });

  test('a fully packed system message is dropped instead of sent empty', () {
    final messages = <Map<String, dynamic>>[
      <String, dynamic>{
        'role': 'system',
        'content': 'WORLD BOOK ONLY',
        kelivoContextSegmentsKey: <Map<String, dynamic>>[
          <String, dynamic>{
            'source': ContextSource.worldBook.wireName,
            'length': 'WORLD BOOK ONLY'.length,
          },
        ],
      },
      <String, dynamic>{'role': 'user', 'content': 'Hi'},
    ];

    final assembly = buildProbeAssembly(
      apiMessages: messages,
      config: enabled.copyWith(packSystemWorldBook: true),
    );

    expect(assembly.apiMessages, hasLength(1));
    expect(assembly.apiMessages.single['role'], 'user');
    expect(assembly.payload, contains('WORLD BOOK ONLY'));
  });

  test('a message without segment tags keeps its whole system text', () {
    final messages = <Map<String, dynamic>>[
      <String, dynamic>{'role': 'system', 'content': 'Plain persona'},
      <String, dynamic>{'role': 'user', 'content': 'Hi'},
    ];

    final assembly = buildProbeAssembly(apiMessages: messages, config: enabled);

    expect(assembly.apiMessages.first['content'], 'Plain persona');
    expect(assembly.payload, isNot(contains('Plain persona')));
  });

  test('packing keeps the configured format', () {
    final assembly = buildProbeAssembly(
      apiMessages: conversation(),
      config: enabled.copyWith(packFormat: ProbePackFormat.json),
    );

    final decoded = assembly.payload;
    expect(decoded, startsWith('{"messages":'));
    expect(decoded, contains('"role":"user"'));
    expect(decoded, contains('First answer'));
  });

  test('only text parts survive a multipart message', () {
    expect(
      probeMessageText(<Map<String, dynamic>>[
        <String, dynamic>{'type': 'text', 'text': 'one'},
        <String, dynamic>{
          'type': 'image_url',
          'image_url': <String, dynamic>{},
        },
        <String, dynamic>{'type': 'text', 'text': 'two'},
        <String, dynamic>{'type': 'reasoning', 'text': 'thinking'},
      ]),
      'onetwo',
    );
    expect(probeMessageText('plain'), 'plain');
    expect(probeMessageText(null), isEmpty);
  });

  test('the activation turn keeps the keys the providers read', () {
    // Side-channel names parsed by NativeInputAttachments.build.
    expect(multimodalInternalMediaPathsKey, '_kelivo_media_paths');
    expect(multimodalInternalDocumentPathsKey, '_kelivo_document_paths');
  });
}
