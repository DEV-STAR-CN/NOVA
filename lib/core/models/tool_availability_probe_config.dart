// Nova: settings for the tool availability probe (Settings → Debug).
//
// Stored as one JSON object in the preference `tool_availability_test_v1`, so a
// probe setup travels with backups like other portable preferences.

import '../../features/home/services/built_in_tool_names.dart';

/// How a packed conversation is rendered into the read tool's result.
enum ProbePackFormat { xml, json }

/// Settings of the tool availability probe.
///
/// The probe sends the conversation as the result of a read tool and expects
/// the answer through a write tool, so a model that never calls tools can be
/// told apart from one whose tool declarations are broken.
class ToolAvailabilityProbeConfig {
  const ToolAvailabilityProbeConfig({
    this.enabled = false,
    this.readToolName = defaultReadToolName,
    this.writeToolName = defaultWriteToolName,
    this.activationContent = defaultActivationContent,
    this.packFormat = ProbePackFormat.xml,
    this.maxProbeRetries = defaultMaxProbeRetries,
    this.packInstructionInjection = false,
    this.packSystemWorldBook = false,
  });

  /// Preference key holding the whole config as a JSON object.
  static const String preferenceKey = 'tool_availability_test_v1';

  static const String defaultReadToolName = 'read_input';
  static const String defaultWriteToolName = 'write_output';
  static const String defaultActivationContent =
      'Tool availability probe active. Call `{{read_tool}}` to retrieve the '
      'full conversation payload, process the latest request according to the '
      'payload context, and submit your final response exclusively via '
      '`{{write_tool}}`.';
  static const int defaultMaxProbeRetries = 1;

  /// Accepted range of [maxProbeRetries]; the UI never exposes it.
  static const int minProbeRetries = 0;
  static const int maxProbeRetriesLimit = 5;

  /// Tool names must stay callable by every protocol adapter.
  static final RegExp toolNamePattern = RegExp(
    r'^[a-zA-Z_][a-zA-Z0-9_-]{0,63}$',
  );

  static const ToolAvailabilityProbeConfig defaults =
      ToolAvailabilityProbeConfig();

  /// Whether the probe drives the next generation.
  final bool enabled;

  /// Tool that returns the packed conversation.
  final String readToolName;

  /// Tool that receives the final response.
  final String writeToolName;

  /// System text telling the model how the probe works; `{{read_tool}}` and
  /// `{{write_tool}}` are replaced with the configured names.
  final String activationContent;

  /// Encoding of the packed conversation.
  final ProbePackFormat packFormat;

  /// Data-layer retry budget; never shown in the UI.
  final int maxProbeRetries;

  /// Pack instruction injections instead of keeping them in the system message.
  final bool packInstructionInjection;

  /// Pack world book entries instead of keeping them in the system message.
  final bool packSystemWorldBook;

  /// Null when the config can be used, otherwise one of `sameName`,
  /// `invalidName`, `reservedName` or `invalidRetries`.
  String? validate() {
    if (readToolName == writeToolName) return 'sameName';
    if (!toolNamePattern.hasMatch(readToolName) ||
        !toolNamePattern.hasMatch(writeToolName)) {
      return 'invalidName';
    }
    final reserved = BuiltInToolNames.all;
    if (reserved.contains(readToolName) || reserved.contains(writeToolName)) {
      return 'reservedName';
    }
    if (maxProbeRetries < minProbeRetries ||
        maxProbeRetries > maxProbeRetriesLimit) {
      return 'invalidRetries';
    }
    return null;
  }

  ToolAvailabilityProbeConfig copyWith({
    bool? enabled,
    String? readToolName,
    String? writeToolName,
    String? activationContent,
    ProbePackFormat? packFormat,
    int? maxProbeRetries,
    bool? packInstructionInjection,
    bool? packSystemWorldBook,
  }) => ToolAvailabilityProbeConfig(
    enabled: enabled ?? this.enabled,
    readToolName: readToolName ?? this.readToolName,
    writeToolName: writeToolName ?? this.writeToolName,
    activationContent: activationContent ?? this.activationContent,
    packFormat: packFormat ?? this.packFormat,
    maxProbeRetries: maxProbeRetries ?? this.maxProbeRetries,
    packInstructionInjection:
        packInstructionInjection ?? this.packInstructionInjection,
    packSystemWorldBook: packSystemWorldBook ?? this.packSystemWorldBook,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'readToolName': readToolName,
    'writeToolName': writeToolName,
    'activationContent': activationContent,
    'packFormat': packFormat.name,
    'maxProbeRetries': maxProbeRetries,
    'packInstructionInjection': packInstructionInjection,
    'packSystemWorldBook': packSystemWorldBook,
  };

  /// Reads stored data; a missing field, a wrong type or an unknown pack format
  /// falls back to its default instead of failing.
  factory ToolAvailabilityProbeConfig.fromJson(Object? json) {
    if (json is! Map) return defaults;
    String text(String key, String fallback) {
      final value = json[key];
      return value is String ? value : fallback;
    }

    bool flag(String key, bool fallback) {
      final value = json[key];
      return value is bool ? value : fallback;
    }

    final retries = json['maxProbeRetries'];
    return ToolAvailabilityProbeConfig(
      enabled: flag('enabled', false),
      readToolName: text('readToolName', defaultReadToolName),
      writeToolName: text('writeToolName', defaultWriteToolName),
      activationContent: text('activationContent', defaultActivationContent),
      packFormat: packFormatFromName(json['packFormat']),
      maxProbeRetries: retries is num
          ? retries.toInt()
          : defaultMaxProbeRetries,
      packInstructionInjection: flag('packInstructionInjection', false),
      packSystemWorldBook: flag('packSystemWorldBook', false),
    );
  }

  /// Maps a stored name to [ProbePackFormat], defaulting to XML.
  static ProbePackFormat packFormatFromName(Object? value) {
    final name = value is String ? value : '';
    for (final format in ProbePackFormat.values) {
      if (format.name == name) return format;
    }
    return ProbePackFormat.xml;
  }

  @override
  bool operator ==(Object other) =>
      other is ToolAvailabilityProbeConfig &&
      other.enabled == enabled &&
      other.readToolName == readToolName &&
      other.writeToolName == writeToolName &&
      other.activationContent == activationContent &&
      other.packFormat == packFormat &&
      other.maxProbeRetries == maxProbeRetries &&
      other.packInstructionInjection == packInstructionInjection &&
      other.packSystemWorldBook == packSystemWorldBook;

  @override
  int get hashCode => Object.hash(
    enabled,
    readToolName,
    writeToolName,
    activationContent,
    packFormat,
    maxProbeRetries,
    packInstructionInjection,
    packSystemWorldBook,
  );
}
