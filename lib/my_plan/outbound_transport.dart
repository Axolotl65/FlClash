const entryPlanIntentAuto = '@auto';
const entryPlanIntentDirect = '@direct';
const entryPlanIntentRelay = '@relay';

bool isEntryPlanIntent(String id) =>
    id == entryPlanIntentAuto ||
    id == entryPlanIntentDirect ||
    id == entryPlanIntentRelay;

String entryPlanCategory(MyPlanEntryPlan plan) =>
    plan.uploadSource == 'direct' && plan.downloadSource == 'direct'
    ? 'direct'
    : 'relay';

typedef MyPlanEntryPlan = ({
  String id,
  String label,
  String inboundId,
  String protocol,
  bool allowCustomSources,
  bool allowExternalRelay,
  String uploadSource,
  String downloadSource,
});

typedef MyPlanTransportSource = ({String planId, String address, int port});

typedef MyPlanTransportDirections = ({
  String inboundId,
  MyPlanTransportSource upload,
  MyPlanTransportSource download,
});

typedef MyPlanOutboundTransport = ({
  String planId,
  MyPlanTransportDirections? directions,
});

const followEntryPlan = (planId: '', directions: null);

MyPlanTransportSource planSource(String id) =>
    (planId: id, address: '', port: 0);

extension MyPlanEntrySources on List<MyPlanEntryPlan> {
  List<MyPlanEntryPlan> get customSources => [
    for (final plan in this)
      if (plan.protocol == 'xhttp' &&
          plan.allowCustomSources &&
          plan.inboundId.isNotEmpty)
        plan,
  ];

  String? validateTransport(
    MyPlanOutboundTransport choice, {
    required bool zh,
  }) {
    final directions = choice.directions;
    if (directions == null) {
      if (choice.planId.isEmpty) return null;
      if (choice.planId == entryPlanIntentAuto) {
        return isNotEmpty ? null : (zh ? '原方案已不可用，请重新选择' : 'Select an available plan.');
      }
      if (choice.planId == entryPlanIntentDirect) {
        return any((plan) => entryPlanCategory(plan) == 'direct')
            ? null
            : (zh ? '当前节点暂无直连方案' : 'No direct plan available.');
      }
      if (choice.planId == entryPlanIntentRelay) {
        return any((plan) => entryPlanCategory(plan) == 'relay')
            ? null
            : (zh ? '当前节点暂无中转方案' : 'No relay plan available.');
      }
      if (any((plan) => plan.id == choice.planId)) {
        return null;
      }
      return zh ? '原方案已不可用，请重新选择' : 'Select an available plan.';
    }
    final allowed = customSources.where(
      (plan) => plan.inboundId == directions.inboundId,
    );
    for (final source in [directions.upload, directions.download]) {
      if (source.planId.isNotEmpty) {
        if (allowed.any((plan) => plan.id == source.planId)) continue;
        return zh ? '原来源已不可用，请重新选择' : 'Select an available source.';
      }
      if (!allowed.any((plan) => plan.allowExternalRelay)) {
        return zh
            ? '此入站未开放自有中转'
            : 'Personal relays are unavailable for this inbound.';
      }
      if (source.address.isEmpty ||
          source.address.contains(RegExp(r'[\s/@?#]')) ||
          source.port < 1 ||
          source.port > 65535) {
        return zh ? '请填写中转地址和有效端口' : 'Enter a relay host and a valid port.';
      }
    }
    return null;
  }
}

MyPlanEntryPlan readEntryPlan(Map json) => (
  id: json['id'] as String,
  label: json['label'] as String? ?? json['id'] as String,
  inboundId: json['inbound_id'] as String? ?? '',
  protocol: json['protocol'] as String,
  allowCustomSources: json['allow_custom_sources'] == true,
  allowExternalRelay: json['allow_external_relay'] == true,
  uploadSource: json['upload_source'] as String? ?? '',
  downloadSource: json['download_source'] as String? ?? '',
);

Map<String, Object> describeEntryPlan(MyPlanEntryPlan plan) => {
  'id': plan.id,
  'label': plan.label,
  'inbound_id': plan.inboundId,
  'protocol': plan.protocol,
  'allow_custom_sources': plan.allowCustomSources,
  'allow_external_relay': plan.allowExternalRelay,
  'upload_source': plan.uploadSource,
  'download_source': plan.downloadSource,
};

MyPlanOutboundTransport readOutboundTransport(Map json) {
  final id = json['entry_plan_id'] as String? ?? '';
  final directions = json['xhttp_directions'] as Map?;
  if (directions == null) return (planId: id, directions: null);
  if (id.isNotEmpty) throw const FormatException('Conflicting entry choices');
  MyPlanTransportSource source(Map raw) {
    final plan = raw['plan_id'] as String? ?? '';
    if (plan.isNotEmpty) return planSource(plan);
    return (
      planId: '',
      address: raw['address'] as String,
      port: raw['port'] as int,
    );
  }

  return (
    planId: '',
    directions: (
      inboundId: directions['inbound_id'] as String,
      upload: source(directions['upload'] as Map),
      download: source(directions['download'] as Map),
    ),
  );
}

Map<String, Object> encodeOutboundTransport(MyPlanOutboundTransport transport) {
  Map<String, Object> source(MyPlanTransportSource value) =>
      value.planId.isNotEmpty
      ? {'plan_id': value.planId}
      : {'address': value.address, 'port': value.port};
  return {
    if (transport.directions case final directions?)
      'xhttp_directions': {
        'inbound_id': directions.inboundId,
        'upload': source(directions.upload),
        'download': source(directions.download),
      }
    else if (transport.planId.isNotEmpty)
      'entry_plan_id': transport.planId,
  };
}
