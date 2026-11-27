// Nova: the two tool declarations of the tool availability probe. Shape follows
// the chat context reader so every protocol adapter handles them the same way.

import '../../../core/models/tool_availability_probe_config.dart';

/// Declares the read tool (returns the packed conversation) and the write tool
/// (receives the final response), named as configured.
List<Map<String, dynamic>> buildProbeToolDefinitions(
  ToolAvailabilityProbeConfig config,
) => <Map<String, dynamic>>[
  <String, dynamic>{
    'type': 'function',
    'function': <String, dynamic>{
      'name': config.readToolName,
      'description':
          'Retrieve the packed conversation context and pending user input '
          'for the current turn.',
      'parameters': <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{},
        'required': <String>[],
        'additionalProperties': false,
      },
    },
  },
  <String, dynamic>{
    'type': 'function',
    'function': <String, dynamic>{
      'name': config.writeToolName,
      'description': 'Submit the final response text for the current turn.',
      'parameters': <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'content': <String, dynamic>{
            'type': 'string',
            'description': 'The final response text for the current turn.',
          },
        },
        'required': <String>['content'],
        'additionalProperties': false,
      },
    },
  },
];
