import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'outbound_transport.dart';
import 'routing_strings.dart';

class OutboundTransportSection extends StatelessWidget {
  const OutboundTransportSection({
    super.key,
    required this.plans,
    required this.defaultId,
    required this.fixedId,
    required this.advanced,
    required this.value,
    required this.onChanged,
  });

  final List<MyPlanEntryPlan> plans;
  final String defaultId;
  final String fixedId;
  final bool advanced;
  final MyPlanOutboundTransport value;
  final ValueChanged<MyPlanOutboundTransport> onChanged;

  @override
  Widget build(BuildContext context) {
    final zh = myPlanRoutingStrings(context).isZh;
    final labels = {for (final plan in plans) plan.id: plan.label};
    final title = zh ? '传输方案' : 'Transport plan';
    final unavailable = zh ? '暂无可用方案' : 'No available plans';
    if (fixedId.isNotEmpty || plans.isEmpty) {
      return generateSection(
        items: [
          ListItem(
            title: Text(title),
            subtitle: Text(
              labels.containsKey(fixedId)
                  ? '${zh ? '管理员指定' : 'Fixed'} · ${labels[fixedId]}'
                  : unavailable,
            ),
          ),
        ],
      );
    }
    final recommended = labels[defaultId];
    final follow = recommended == null
        ? (zh ? '跟随默认' : 'Default')
        : '${zh ? '跟随推荐' : 'Recommended'} · $recommended';
    final custom = zh ? '自定义上下行' : 'Customize directions';
    final directions = value.directions;
    final sources = plans.customSources;
    final inbounds = <String, MyPlanEntryPlan>{};
    for (final plan in sources) {
      inbounds.putIfAbsent(plan.inboundId, () => plan);
    }
    void selectInbound(MyPlanEntryPlan plan) {
      final source = planSource(plan.id);
      onChanged((
        planId: '',
        directions: (
          inboundId: plan.inboundId,
          upload: source,
          download: source,
        ),
      ));
    }

    return generateSection(
      items: [
        ListItem<String?>.options(
          key: const Key('outbound_plan'),
          title: Text(title),
          options: [
            '',
            ...labels.keys,
            if (advanced && sources.isNotEmpty) null,
          ],
          value: directions == null ? value.planId : null,
          textBuilder: (id) => switch (id) {
            null => custom,
            '' => follow,
            _ => labels[id] ?? (zh ? '需要重新选择' : 'Choose again'),
          },
          onChanged: (id) {
            if (id == null) {
              if (directions == null) selectInbound(sources.first);
            } else {
              onChanged((planId: id, directions: null));
            }
          },
        ),
        if (directions != null && advanced) ...[
          if (inbounds.length > 1 ||
              !inbounds.containsKey(directions.inboundId) &&
                  inbounds.isNotEmpty)
            ListItem<String>.options(
              key: const Key('outbound_inbound'),
              title: Text(zh ? '入站' : 'Inbound'),
              options: inbounds.keys.toList(),
              value: directions.inboundId,
              textBuilder: (id) => inbounds[id]?.label ?? unavailable,
              onChanged: (id) {
                if (id != directions.inboundId) selectInbound(inbounds[id]!);
              },
            ),
          if (inbounds.containsKey(directions.inboundId))
            for (final upload in [true, false])
              ..._directionRows(zh, directions, upload, [
                for (final plan in sources)
                  if (plan.inboundId == directions.inboundId) plan,
              ]),
        ],
      ],
    );
  }

  List<Widget> _directionRows(
    bool zh,
    MyPlanTransportDirections directions,
    bool upload,
    List<MyPlanEntryPlan> allowed,
  ) {
    final source = upload ? directions.upload : directions.download;
    final key = upload ? 'upload' : 'download';
    final label = upload ? (zh ? '上传' : 'Upload') : (zh ? '下载' : 'Download');
    final relay = allowed.any((plan) => plan.allowExternalRelay);
    String sourceLabel(MyPlanEntryPlan plan) {
      final path = switch (upload ? plan.uploadSource : plan.downloadSource) {
        'direct' => zh ? '本机' : 'Local',
        'remote_host' => zh ? '中转' : 'Relay',
        'cloudflare' => 'Cloudflare',
        'cdn' => 'CDN',
        _ => '',
      };
      return path.isEmpty ? plan.label : '${plan.label} · $path';
    }

    final labels = {for (final plan in allowed) plan.id: sourceLabel(plan)};
    void change(MyPlanTransportSource next) {
      onChanged((
        planId: '',
        directions: (
          inboundId: directions.inboundId,
          upload: upload ? next : directions.upload,
          download: upload ? directions.download : next,
        ),
      ));
    }

    return [
      ListItem<String>.options(
        key: Key('outbound_${key}_source'),
        title: Text(label),
        options: [...labels.keys, if (relay) ''],
        value: source.planId,
        textBuilder: (id) => id.isEmpty && relay
            ? (zh ? '自有中转' : 'Personal relay')
            : labels[id] ?? (zh ? '需要重新选择' : 'Choose again'),
        onChanged: (id) {
          if (source.planId != id) change(planSource(id));
        },
      ),
      if (source.planId.isEmpty && relay) ...[
        FormRow(
          title: zh ? '中转地址' : 'Relay host',
          trailing: FormRowTextField(
            key: Key('outbound_${key}_address'),
            initialValue: source.address,
            hintText: zh ? '域名或 IP' : 'Host or IP',
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (address) => change((
              planId: '',
              address: address.trim(),
              port: source.port,
            )),
          ),
        ),
        FormRow(
          title: zh ? '端口' : 'Port',
          trailing: FormRowTextField(
            key: Key('outbound_${key}_port'),
            initialValue: source.port == 0 ? '' : source.port.toString(),
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(5),
            ],
            onChanged: (port) => change((
              planId: '',
              address: source.address,
              port: int.tryParse(port) ?? 0,
            )),
          ),
        ),
      ],
    ];
  }
}
