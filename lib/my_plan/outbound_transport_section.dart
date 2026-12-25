import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'outbound_transport.dart';
import 'routing_strings.dart';

String _normalizePlanLabel(String raw) => switch (raw.trim()) {
  'XHTTP 直连' => '直连 REALITY',
  'XHTTP HTTPS' || 'XHTTP Cloudflare' || 'XHTTP CDN' || 'CF H2' => 'Cloudflare 加速 (H2)',
  'CF HTTP/3' => 'Cloudflare 加速 (H3)',
  'CF 优选' => 'Cloudflare 加速',
  _ => raw,
};

bool _isPlanSplit(MyPlanEntryPlan plan) =>
    plan.uploadSource != plan.downloadSource ||
    plan.uploadSource == 'remote_host' ||
    plan.downloadSource == 'remote_host';

bool _isPlanDirectXhttp(MyPlanEntryPlan plan) =>
    plan.protocol == 'xhttp' &&
    plan.uploadSource == 'direct' &&
    plan.downloadSource == 'direct';

bool _isPlanCfXhttp(MyPlanEntryPlan plan) =>
    plan.protocol == 'xhttp' &&
    (plan.uploadSource == 'cloudflare' || plan.uploadSource == 'cdn') &&
    (plan.downloadSource == 'cloudflare' || plan.downloadSource == 'cdn');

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
    final labels = {
      for (final plan in plans) plan.id: _normalizePlanLabel(plan.label),
    };
    final title = zh ? '入站连接方式' : 'Inbound method';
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

    final directPlans = [
      for (final plan in plans)
        if (entryPlanCategory(plan) == 'direct') plan,
    ];
    final relayPlans = [
      for (final plan in plans)
        if (entryPlanCategory(plan) == 'relay') plan,
    ];

    // 普通用户：极简 3 选 1，不暴露协议、Split 或优选细节。
    if (!advanced) {
      final matched = !isEntryPlanIntent(value.planId) && value.planId.isNotEmpty
          ? plans.where((p) => p.id == value.planId).firstOrNull
          : null;
      final simpleValue = value.directions != null
          ? (relayPlans.isNotEmpty ? entryPlanIntentRelay : entryPlanIntentAuto)
          : (value.planId.isEmpty || value.planId == entryPlanIntentAuto)
          ? entryPlanIntentAuto
          : isEntryPlanIntent(value.planId)
          ? value.planId
          : matched != null
          ? (entryPlanCategory(matched) == 'direct'
                ? entryPlanIntentDirect
                : entryPlanIntentRelay)
          : entryPlanIntentAuto;
      final simpleOptions = <String>[
        entryPlanIntentAuto,
        if (directPlans.isNotEmpty) entryPlanIntentDirect,
        if (relayPlans.isNotEmpty) entryPlanIntentRelay,
      ];
      return generateSection(
        items: [
          ListItem<String>.options(
            key: const Key('outbound_plan'),
            title: Text(title),
            options: simpleOptions,
            value: simpleValue,
            textBuilder: (id) => switch (id) {
              entryPlanIntentAuto => zh ? '自动推荐' : 'Recommended',
              entryPlanIntentDirect => zh ? '直连' : 'Direct',
              entryPlanIntentRelay => zh ? '中转' : 'Relay',
              _ => zh ? '自动推荐' : 'Recommended',
            },
            onChanged: (id) {
              if (id == entryPlanIntentAuto) {
                onChanged((
                  planId: plans.length > 1 ? entryPlanIntentAuto : '',
                  directions: null,
                ));
              } else {
                onChanged((planId: id, directions: null));
              }
            },
          ),
        ],
      );
    }

    // 高级用户：分层展示（自动推荐 / 其他直连协议 / XHTTP -> Split 开关 -> 直连或 Cloudflare 加速 / 上下行）。
    final xhttpPlans = [
      for (final plan in plans)
        if (plan.protocol == 'xhttp') plan,
    ];
    final nonXhttpPlans = [
      for (final plan in plans)
        if (plan.protocol != 'xhttp') plan,
    ];
    final xhttpDirect = [
      for (final plan in xhttpPlans)
        if (_isPlanDirectXhttp(plan)) plan,
    ];
    final xhttpCf = [
      for (final plan in xhttpPlans)
        if (_isPlanCfXhttp(plan)) plan,
    ];
    final xhttpSplit = [
      for (final plan in xhttpPlans)
        if (_isPlanSplit(plan)) plan,
    ];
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

    final currentPlan =
        !isEntryPlanIntent(value.planId) && value.planId.isNotEmpty
        ? plans.where((p) => p.id == value.planId).firstOrNull
        : null;
    final isXhttpMode =
        value.directions != null ||
        value.planId == entryPlanIntentDirect ||
        value.planId == entryPlanIntentRelay ||
        (currentPlan != null && currentPlan.protocol == 'xhttp');

    final primaryValue = isXhttpMode
        ? 'xhttp'
        : currentPlan != null
        ? 'plan:${currentPlan.id}'
        : '';

    final recommended = labels[defaultId];
    final autoLabel = recommended == null
        ? (zh ? '自动推荐' : 'Recommended')
        : '${zh ? '自动推荐' : 'Recommended'} · $recommended';

    final primaryOptions = <String>[
      '',
      if (xhttpPlans.isNotEmpty) 'xhttp',
      for (final plan in nonXhttpPlans) 'plan:${plan.id}',
    ];

    final splitAvailable = xhttpSplit.isNotEmpty || sources.isNotEmpty;
    final splitEnabled =
        value.directions != null ||
        (currentPlan != null && _isPlanSplit(currentPlan));

    final isCfSelected =
        value.planId == entryPlanIntentRelay ||
        (currentPlan != null && _isPlanCfXhttp(currentPlan));
    final nonSplitTarget = isCfSelected && xhttpCf.isNotEmpty
        ? 'cf'
        : xhttpDirect.isNotEmpty
        ? 'direct'
        : 'cf';

    return generateSection(
      items: [
        ListItem<String>.options(
          key: const Key('outbound_plan'),
          title: Text(title),
          options: primaryOptions,
          value: primaryOptions.contains(primaryValue) ? primaryValue : '',
          textBuilder: (opt) {
            if (opt == '') return autoLabel;
            if (opt == 'xhttp') return 'XHTTP';
            if (opt.startsWith('plan:')) {
              final id = opt.substring(5);
              return labels[id] ?? unavailable;
            }
            return autoLabel;
          },
          onChanged: (opt) {
            if (opt == '') {
              onChanged((planId: '', directions: null));
            } else if (opt == 'xhttp') {
              final first =
                  xhttpDirect.firstOrNull ??
                  xhttpCf.firstOrNull ??
                  xhttpPlans.first;
              onChanged((planId: first.id, directions: null));
            } else if (opt.startsWith('plan:')) {
              onChanged((planId: opt.substring(5), directions: null));
            }
          },
        ),
        if (isXhttpMode && xhttpPlans.isNotEmpty) ...[
          if (splitAvailable)
            ListItem.toggle(
              key: const Key('outbound_xhttp_split_toggle'),
              title: Text(zh ? '开启上下行分离 (Split)' : 'Split upload / download'),
              value: splitEnabled,
              onChanged: (enabled) {
                if (!enabled) {
                  final next =
                      xhttpDirect.firstOrNull ??
                      xhttpCf.firstOrNull ??
                      xhttpPlans.first;
                  onChanged((planId: next.id, directions: null));
                } else if (xhttpSplit.isNotEmpty) {
                  onChanged((planId: xhttpSplit.first.id, directions: null));
                } else if (sources.isNotEmpty) {
                  selectInbound(sources.first);
                }
              },
            ),
          if (!splitEnabled) ...[
            if (xhttpDirect.isNotEmpty && xhttpCf.isNotEmpty)
              ListItem<String>.options(
                key: const Key('outbound_xhttp_mode'),
                title: Text(zh ? '传输模式' : 'Transport'),
                options: const ['direct', 'cf'],
                value: nonSplitTarget,
                textBuilder: (mode) => mode == 'cf'
                    ? (zh ? 'Cloudflare 加速' : 'Cloudflare')
                    : (zh ? '直连' : 'Direct'),
                onChanged: (mode) {
                  if (mode == 'cf') {
                    onChanged((
                      planId: xhttpCf.length > 1
                          ? entryPlanIntentRelay
                          : xhttpCf.first.id,
                      directions: null,
                    ));
                  } else {
                    onChanged((
                      planId: xhttpDirect.length > 1
                          ? entryPlanIntentDirect
                          : xhttpDirect.first.id,
                      directions: null,
                    ));
                  }
                },
              ),
            if (nonSplitTarget == 'direct' && xhttpDirect.length > 1)
              ListItem<String>.options(
                key: const Key('outbound_xhttp_variant'),
                title: Text(zh ? '直连协议' : 'Direct protocol'),
                options: [
                  entryPlanIntentDirect,
                  for (final p in xhttpDirect) p.id,
                ],
                value:
                    value.planId == entryPlanIntentDirect ||
                        xhttpDirect.any((p) => p.id == value.planId)
                    ? value.planId
                    : entryPlanIntentDirect,
                textBuilder: (id) => id == entryPlanIntentDirect
                    ? (zh ? '自动（优先 H3）' : 'Auto (H3 first)')
                    : (labels[id] ?? id),
                onChanged: (id) => onChanged((planId: id, directions: null)),
              ),
            if (nonSplitTarget == 'cf' && xhttpCf.length > 1)
              ListItem<String>.options(
                key: const Key('outbound_xhttp_variant'),
                title: Text(zh ? '加速协议' : 'CF protocol'),
                options: [
                  entryPlanIntentRelay,
                  for (final p in xhttpCf) p.id,
                ],
                value:
                    value.planId == entryPlanIntentRelay ||
                        xhttpCf.any((p) => p.id == value.planId)
                    ? value.planId
                    : entryPlanIntentRelay,
                textBuilder: (id) => id == entryPlanIntentRelay
                    ? (zh ? '自动（优先 H3 + 自动优选）' : 'Auto (H3 + optimizer)')
                    : (labels[id] ?? id),
                onChanged: (id) => onChanged((planId: id, directions: null)),
              ),
          ],
          if (splitEnabled) ...[
            if (xhttpSplit.isNotEmpty)
              ListItem<String?>.options(
                key: const Key('outbound_split_preset'),
                title: Text(zh ? '分离方案' : 'Split route'),
                options: [
                  for (final p in xhttpSplit) p.id,
                  if (sources.isNotEmpty) null,
                ],
                value: value.directions == null ? value.planId : null,
                textBuilder: (id) => id == null
                    ? (zh ? '自定义上下行' : 'Custom directions')
                    : (labels[id] ?? unavailable),
                onChanged: (id) {
                  if (id == null) {
                    if (sources.isNotEmpty) selectInbound(sources.first);
                  } else {
                    onChanged((planId: id, directions: null));
                  }
                },
              ),
            if (value.directions case final directions?) ...[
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
    final label = upload ? (zh ? '上行来源' : 'Upload') : (zh ? '下行来源' : 'Download');
    final relay = allowed.any((plan) => plan.allowExternalRelay);
    String sourceLabel(MyPlanEntryPlan plan) {
      final path = switch (upload ? plan.uploadSource : plan.downloadSource) {
        'direct' => zh ? '本机' : 'Local',
        'remote_host' => zh ? '中转' : 'Relay',
        'cloudflare' => 'Cloudflare',
        'cdn' => 'CDN',
        _ => '',
      };
      return path.isEmpty
          ? _normalizePlanLabel(plan.label)
          : '${_normalizePlanLabel(plan.label)} / $path';
    }

    final labels = {
      for (final plan in allowed) plan.id: sourceLabel(plan),
    };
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
