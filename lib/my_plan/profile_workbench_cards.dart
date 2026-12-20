import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

import 'profile_models.dart';
import 'profile_strings.dart';

class MyPlanProfileCapsule extends StatelessWidget {
  final MyPlanRoutingProfile profile;
  final bool selected;
  final String defaultLabel;
  final VoidCallback onTap;

  const MyPlanProfileCapsule({
    super.key,
    required this.profile,
    required this.selected,
    required this.defaultLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final bg = selected
        ? colorScheme.primaryContainer
        : colorScheme.surfaceContainerHigh;
    final fg = selected
        ? colorScheme.onPrimaryContainer
        : colorScheme.onSurface;
    return PressSurface(
      fill: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(
          color: selected
              ? colorScheme.primary
              : colorScheme.outlineVariant.withValues(alpha: 0.4),
          width: selected ? 1.4 : 1.0,
        ),
      ),
      clipsChild: true,
      onPressed: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            Text(
              profile.name,
              style: AppTextStyle.caption1
                  .of(context, emphasized: true)
                  .copyWith(color: fg),
            ),
            if (profile.isDefault)
              TonalChip(
                label: defaultLabel,
                color: colorScheme.surface,
                foregroundColor: colorScheme.primary,
              ),
            TonalChip(
              label: '${profile.rules.length}',
              color: selected
                  ? colorScheme.primary.withValues(alpha: 0.2)
                  : colorScheme.surfaceContainer,
              foregroundColor: fg,
            ),
          ],
        ),
      ),
    );
  }
}

class MyPlanRuleCapsuleCard extends StatelessWidget {
  final MyPlanRoutingProfileRule rule;
  final MyPlanProfileStrings strings;
  final String Function(String nodeId) nodeNameOf;
  final bool canMoveUp;
  final bool canMoveDown;
  final ValueChanged<bool> onToggle;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const MyPlanRuleCapsuleCard({
    super.key,
    required this.rule,
    required this.strings,
    required this.nodeNameOf,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onToggle,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onEdit,
    required this.onDelete,
  });

  ({Color bg, Color fg}) _actionColors(BuildContext context) {
    final cs = context.colorScheme;
    if (rule.action == 'DIRECT') {
      return (bg: cs.success.withValues(alpha: 0.2), fg: cs.success);
    }
    if (rule.action == 'REJECT') {
      return (bg: cs.error.withValues(alpha: 0.2), fg: cs.error);
    }
    if (rule.action.startsWith('AI-')) {
      return (bg: cs.tertiaryContainer, fg: cs.onTertiaryContainer);
    }
    if (rule.action.startsWith('node:')) {
      return (bg: cs.secondaryContainer, fg: cs.onSecondaryContainer);
    }
    return (bg: cs.primaryContainer, fg: cs.onPrimaryContainer);
  }

  Widget _actionButtonsRow(BuildContext context) {
    final cs = context.colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: ValueKey('my_plan_rule_up_${rule.id}'),
          padding: EdgeInsets.zero,
          style: ButtonStyle.from(
            fixedSize: const Size(28, 28),
            tapTargetSize: TapTargetSize.shrinkWrap,
          ),
          tooltip: strings.isZh ? '上移优先级' : 'Move Up',
          onPressed: canMoveUp ? onMoveUp : null,
          icon: const GlyphIcon(AppGlyphs.arrowUp, size: 16),
        ),
        IconButton(
          key: ValueKey('my_plan_rule_down_${rule.id}'),
          padding: EdgeInsets.zero,
          style: ButtonStyle.from(
            fixedSize: const Size(28, 28),
            tapTargetSize: TapTargetSize.shrinkWrap,
          ),
          tooltip: strings.isZh ? '下移优先级' : 'Move Down',
          onPressed: canMoveDown ? onMoveDown : null,
          icon: const GlyphIcon(AppGlyphs.arrowDown, size: 16),
        ),
        IconButton(
          key: ValueKey('my_plan_rule_edit_${rule.id}'),
          padding: EdgeInsets.zero,
          style: ButtonStyle.from(
            fixedSize: const Size(28, 28),
            tapTargetSize: TapTargetSize.shrinkWrap,
          ),
          tooltip: strings.isZh ? '编辑规则' : 'Edit',
          onPressed: onEdit,
          icon: const GlyphIcon(AppGlyphs.edit, size: 16),
        ),
        IconButton(
          key: ValueKey('my_plan_rule_delete_${rule.id}'),
          padding: EdgeInsets.zero,
          style: ButtonStyle.from(
            fixedSize: const Size(28, 28),
            tapTargetSize: TapTargetSize.shrinkWrap,
          ),
          tooltip: strings.isZh ? '删除规则' : 'Delete',
          onPressed: onDelete,
          icon: GlyphIcon(
            AppGlyphs.delete,
            size: 16,
            color: cs.error,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final actionColors = _actionColors(context);
    final actionText = strings.actionLabel(rule.action, nodeNameOf);

    return Opacity(
      opacity: rule.enabled ? 1.0 : 0.55,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 540;
          if (isCompact) {
            return DecorationListItem(
              onPressed: onEdit,
              title: Row(
                children: [
                  MetaChip(label: strings.ruleTypeChipLabel(rule.type)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      rule.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.subheadline
                          .of(context, emphasized: true)
                          .toJetBrainsMono,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Switch(
                    key: ValueKey('my_plan_rule_toggle_${rule.id}'),
                    value: rule.enabled,
                    onChanged: onToggle,
                  ),
                ],
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      TonalChip(
                        label: actionText,
                        color: actionColors.bg,
                        foregroundColor: actionColors.fg,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: rule.comment.isNotEmpty
                            ? Text(
                                rule.comment,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              )
                            : const SizedBox.shrink(),
                      ),
                      _actionButtonsRow(context),
                    ],
                  ),
                ],
              ),
            );
          }

          return DecorationListItem(
            onPressed: onEdit,
            title: Row(
              children: [
                MetaChip(label: strings.ruleTypeChipLabel(rule.type)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    rule.value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.subheadline
                        .of(context, emphasized: true)
                        .toJetBrainsMono,
                  ),
                ),
                const SizedBox(width: 8),
                TonalChip(
                  label: actionText,
                  color: actionColors.bg,
                  foregroundColor: actionColors.fg,
                ),
              ],
            ),
            subtitle: rule.comment.isNotEmpty
                ? Text(
                    rule.comment,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  )
                : null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                Switch(
                  key: ValueKey('my_plan_rule_toggle_${rule.id}'),
                  value: rule.enabled,
                  onChanged: onToggle,
                ),
                _actionButtonsRow(context),
              ],
            ),
          );
        },
      ),
    );
  }
}
