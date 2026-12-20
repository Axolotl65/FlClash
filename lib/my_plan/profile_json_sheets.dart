import 'dart:async';

import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'ports.dart';
import 'profile_models.dart';
import 'profile_strings.dart';

class MyPlanCreateProfileSheet extends StatefulWidget {
  final Set<String> existingSlugs;
  final MyPlanPortSettings currentPorts;

  const MyPlanCreateProfileSheet({
    super.key,
    required this.existingSlugs,
    required this.currentPorts,
  });

  @override
  State<MyPlanCreateProfileSheet> createState() =>
      _MyPlanCreateProfileSheetState();
}

class _MyPlanCreateProfileSheetState extends State<MyPlanCreateProfileSheet> {
  final _nameController = TextEditingController();
  final _slugController = TextEditingController();
  var _slugEditedManually = false;
  var _isDefault = false;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _slugController.dispose();
    super.dispose();
  }

  void _onNameChanged(String value) {
    if (!_slugEditedManually) {
      _slugController.text = suggestMyPlanProfileSlug(value);
    }
    if (_error != null) {
      setState(() => _error = null);
    }
  }

  void _handleSave() {
    final name = _nameController.text.trim();
    final slug = _slugController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请输入 Profile 名称');
      return;
    }
    final nameError = validateMyPlanProfileName(name);
    if (nameError != null) {
      setState(() => _error = nameError);
      return;
    }
    if (!isValidMyPlanProfileSlug(slug)) {
      setState(
        () => _error = 'Profile 标识（slug）仅支持小写字母、数字、连字符（-）或下划线（_）',
      );
      return;
    }
    if (widget.existingSlugs.contains(slug)) {
      setState(() => _error = '已存在标识为 "$slug" 的 Profile，请更换 slug');
      return;
    }
    final now = DateTime.now().toUtc();
    final created = MyPlanRoutingProfile(
      id: 'prof_${now.microsecondsSinceEpoch}',
      slug: slug,
      name: name,
      schemaVersion: myPlanProfileSchemaVersion,
      isDefault: _isDefault,
      rules: const [],
      portSettings: MyPlanProfilePortSettings.fromPortSettings(
        widget.currentPorts,
      ),
      createdAt: now,
      updatedAt: now,
    );
    Navigator.of(context).pop(created);
  }

  @override
  Widget build(BuildContext context) {
    final strings = myPlanProfileStrings(context);
    final isZh = strings.isZh;
    return FormPage(
      title: isZh ? '新建分流 Profile' : 'New Routing Profile',
      onSave: _handleSave,
      error: _error,
      children: [
        generateSection(
          items: [
            FormRow(
              title: isZh ? '配置名称' : 'Profile Name',
              trailing: FormRowTextField(
                key: const ValueKey('my_plan_create_profile_name'),
                controller: _nameController,
                hintText: isZh ? '如：公司研发环境' : 'e.g. Work Dev',
                textInputAction: TextInputAction.next,
                onChanged: _onNameChanged,
              ),
            ),
            FormRow(
              title: isZh ? '唯一标识 (slug)' : 'Slug',
              trailing: FormRowTextField(
                key: const ValueKey('my_plan_create_profile_slug'),
                controller: _slugController,
                hintText: 'work-dev',
                autocorrect: false,
                textInputAction: TextInputAction.done,
                onChanged: (_) {
                  _slugEditedManually = true;
                  if (_error != null) {
                    setState(() => _error = null);
                  }
                },
                onFieldSubmitted: (_) => _handleSave(),
              ),
            ),
            ListItem.toggle(
              title: Text(isZh ? '设为默认 Profile' : 'Set as Default'),
              value: _isDefault,
              onChanged: (value) => setState(() => _isDefault = value),
            ),
          ],
        ),
        Builder(
          builder: (bodyContext) =>
              SizedBox(height: bodyContext.bottomInset),
        ),
      ],
    );
  }
}

class MyPlanImportProfileJsonSheet extends StatefulWidget {
  const MyPlanImportProfileJsonSheet({super.key});

  @override
  State<MyPlanImportProfileJsonSheet> createState() =>
      _MyPlanImportProfileJsonSheetState();
}

class _MyPlanImportProfileJsonSheetState
    extends State<MyPlanImportProfileJsonSheet> {
  final _jsonController = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _jsonController.dispose();
    super.dispose();
  }

  Future<void> _pasteClipboard() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clip?.text;
    if (text != null && text.isNotEmpty && mounted) {
      _jsonController.text = text;
      setState(() => _error = null);
    }
  }

  void _handleImport() {
    try {
      final profile = MyPlanRoutingProfile.fromImportJsonString(
        _jsonController.text,
      );
      Navigator.of(context).pop(profile);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = myPlanProfileStrings(context);
    final isZh = strings.isZh;
    return FormPage(
      title: strings.importJson,
      onSave: _handleImport,
      error: _error,
      actions: [
        IconButtonData(
          glyph: AppGlyphs.paste,
          tooltip: isZh ? '从剪贴板粘贴' : 'Paste',
          onPressed: () => unawaited(_pasteClipboard()),
        ),
      ],
      children: [
        generateSection(
          last: true,
          footer: isZh
              ? '支持标准 schema_version=1 的 Profile JSON；缺省 Profile 或规则 id 将自动按规则生成并严格校验字段'
              : 'Supports schema_version=1 Profile JSON; missing Profile/rule id will be generated automatically.',
          items: [
            DecorationListItem(
              title: TextField(
                key: const ValueKey('my_plan_import_json_input'),
                controller: _jsonController,
                minLines: 8,
                maxLines: 16,
                keyboardType: TextInputType.multiline,
                autocorrect: false,
                style: AppTextStyle.footnote.of(context).toJetBrainsMono,
                onChanged: (_) {
                  if (_error != null) {
                    setState(() => _error = null);
                  }
                },
                decoration: const InputDecoration.collapsed(
                  border: NoInputBorder(),
                  hintText:
                      '{\n  "slug": "work",\n  "name": "办公分流",\n  "schema_version": 1,\n  "rules": []\n}',
                ),
              ),
            ),
          ],
        ),
        Builder(
          builder: (bodyContext) =>
              SizedBox(height: bodyContext.bottomInset),
        ),
      ],
    );
  }
}
