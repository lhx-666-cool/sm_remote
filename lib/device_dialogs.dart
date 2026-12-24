import 'dart:async';

import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'device.dart';
import 'discovery.dart';

IconData deviceOsIcon(DeviceOs os) => switch (os) {
  DeviceOs.windows => Icons.window_rounded,
  DeviceOs.macos => Icons.laptop_mac_rounded,
  DeviceOs.linux => Icons.terminal_rounded,
  DeviceOs.android => Icons.tablet_android_rounded,
  DeviceOs.unknown => Icons.desktop_windows_outlined,
};

class AddDeviceDialog extends StatefulWidget {
  const AddDeviceDialog({
    required this.exists,
    required this.onSave,
    this.startScanImmediately = true,
    super.key,
  });

  final bool Function(String host, int port) exists;
  final Future<void> Function(Device) onSave;
  final bool startScanImmediately;

  @override
  State<AddDeviceDialog> createState() => _AddDeviceDialogState();
}

class _AddDeviceDialogState extends State<AddDeviceDialog> {
  static const _accent = AppColors.accent;
  static const _ink = AppColors.ink;
  static const _muted = AppColors.muted;

  final _host = TextEditingController();
  final _port = TextEditingController(text: '${Device.defaultPort}');
  final _name = TextEditingController();
  final _form = GlobalKey<FormState>();
  DeviceOs _os = DeviceOs.unknown;
  bool _saving = false;
  bool _scanning = false;
  List<DiscoveredHost> _discovered = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.startScanImmediately) {
      unawaited(_scan());
    }
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    try {
      final results = await LanDiscovery.scan();
      if (mounted) setState(() => _discovered = results);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _quickAdd(DiscoveredHost host) async {
    if (_saving || widget.exists(host.host, host.port)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final device = Device(
      name: host.name,
      host: host.host,
      port: host.port,
      os: host.os,
      macAddress: host.macAddress,
      lastSeenHostname: host.name,
    );
    try {
      await widget.onSave(device);
      if (mounted) Navigator.of(context).pop(device);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '保存失败：$e';
        });
      }
    }
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final host = Device.normalizeHost(_host.text);
    final port = Device.normalizePort(_port.text);
    final name = _name.text.trim();
    final device = Device(
      name: name.isEmpty ? host : name,
      hasCustomName: name.isNotEmpty,
      host: host,
      port: port,
      os: _os,
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(device);
      if (mounted) Navigator.of(context).pop(device);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '保存失败：${e is FormatException ? e.message : e}';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<Device>(
    canPop: !_saving,
    child: Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 620),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 12, 10),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '添加可控设备',
                      style: TextStyle(
                        color: _ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '重新扫描局域网',
                    onPressed: _scanning || _saving ? null : _scan,
                    icon: const Icon(Icons.radar_rounded, color: _accent),
                  ),
                  IconButton(
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, color: _muted),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xffe9eef2)),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Text(
                          '局域网发现',
                          style: TextStyle(
                            color: _muted,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (_scanning)
                          const SizedBox.square(
                            dimension: 13,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        const Spacer(),
                        if (!_scanning)
                          InkWell(
                            onTap: _saving ? null : _scan,
                            child: const Text(
                              '重新扫描',
                              style: TextStyle(
                                color: _accent,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_discovered.isEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xfff4f6f9),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _scanning
                              ? '正在搜索同一局域网内开启「本机被控」或 Sunshine 的电脑…'
                              : '未自动发现设备，请确认两台设备在同一局域网，或下方手动输入地址。',
                          style: const TextStyle(color: _muted, fontSize: 12.5),
                        ),
                      )
                    else
                      for (final item in _discovered)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _DiscoveredTile(
                            item: item,
                            added: widget.exists(item.host, item.port),
                            onTap: _saving ? null : () => _quickAdd(item),
                          ),
                        ),
                    const SizedBox(height: 16),
                    const Text(
                      '手动输入地址',
                      style: TextStyle(
                        color: _muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Form(
                      key: _form,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                flex: 3,
                                child: TextFormField(
                                  controller: _host,
                                  enabled: !_saving,
                                  autocorrect: false,
                                  keyboardType: TextInputType.url,
                                  textInputAction: TextInputAction.next,
                                  decoration: const InputDecoration(
                                    labelText: '主机地址',
                                    hintText: '192.168.1.20',
                                    filled: true,
                                    fillColor: Color(0xfff4f6f9),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.all(
                                        Radius.circular(12),
                                      ),
                                      borderSide: BorderSide.none,
                                    ),
                                  ),
                                  validator: (value) {
                                    try {
                                      final host = Device.normalizeHost(
                                        value ?? '',
                                      );
                                      final port =
                                          int.tryParse(_port.text.trim()) ??
                                          Device.defaultPort;
                                      return widget.exists(host, port)
                                          ? '此设备已在列表中'
                                          : null;
                                    } on FormatException catch (e) {
                                      return e.message;
                                    }
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 96,
                                child: TextFormField(
                                  controller: _port,
                                  enabled: !_saving,
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                  ],
                                  textInputAction: TextInputAction.next,
                                  onChanged: (_) => _form.currentState?.validate(),
                                  decoration: const InputDecoration(
                                    labelText: '端口',
                                    hintText: '47989',
                                    filled: true,
                                    fillColor: Color(0xfff4f6f9),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.all(
                                        Radius.circular(12),
                                      ),
                                      borderSide: BorderSide.none,
                                    ),
                                  ),
                                  validator: (value) {
                                    try {
                                      Device.normalizePort(value);
                                      return null;
                                    } on FormatException catch (e) {
                                      return e.message;
                                    }
                                  },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          TextFormField(
                            controller: _name,
                            enabled: !_saving,
                            textInputAction: TextInputAction.done,
                            decoration: const InputDecoration(
                              labelText: '设备名称（可选）',
                              hintText: '留空跟随被控端名称',
                              filled: true,
                              fillColor: Color(0xfff4f6f9),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.all(
                                  Radius.circular(12),
                                ),
                                borderSide: BorderSide.none,
                              ),
                            ),
                            onFieldSubmitted: (_) => _save(),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            '设备系统（影响图标与封面风格）',
                            style: TextStyle(color: _muted, fontSize: 12),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final os in const [
                                DeviceOs.unknown,
                                DeviceOs.windows,
                                DeviceOs.macos,
                                DeviceOs.linux,
                              ])
                                ChoiceChip(
                                  label: Text(os.label),
                                  avatar: Icon(deviceOsIcon(os), size: 16),
                                  selected: _os == os,
                                  onSelected: _saving
                                      ? null
                                      : (_) => setState(() => _os = os),
                                ),
                            ],
                          ),
                          if (_error != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Text(
                                _error!,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1, color: Color(0xffe9eef2)),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _accent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? '保存中…' : '添加设备'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _DiscoveredTile extends StatelessWidget {
  const _DiscoveredTile({
    required this.item,
    required this.added,
    required this.onTap,
  });

  final DiscoveredHost item;
  final bool added;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xfff4f7fc),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xffdfe8f6)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: added ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: added
                      ? const Color(0xffe3e8ee)
                      : const Color(0xff256bf4),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  deviceOsIcon(item.os),
                  color: Colors.white,
                  size: 19,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xff141c24),
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${item.port == Device.defaultPort ? item.host : '${item.host}:${item.port}'}${item.latencyMs != null ? ' · ${item.latencyMs}ms' : ''}',
                      style: const TextStyle(
                        color: Color(0xff64727e),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: added ? Colors.white : const Color(0xff256bf4),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  added ? '已添加' : '添加',
                  style: TextStyle(
                    color: added ? const Color(0xff64727e) : Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class RenameDeviceDialog extends StatefulWidget {
  const RenameDeviceDialog({required this.device, super.key});

  final Device device;

  @override
  State<RenameDeviceDialog> createState() => _RenameDeviceDialogState();
}

class _RenameDeviceDialogState extends State<RenameDeviceDialog> {
  final _name = GlobalKey<FormFieldState<String>>();

  void _save() {
    final field = _name.currentState!;
    if (field.validate()) Navigator.pop(context, field.value!.trim());
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('修改被控端名称'),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: TextFormField(
          key: _name,
          initialValue: widget.device.name,
          autofocus: true,
          selectAllOnFocus: true,
          decoration: InputDecoration(
            labelText: '显示名称',
            helperText: '仅在此控制端显示。\n跟随被控端时显示「${widget.device.defaultName}」',
            helperMaxLines: 3,
          ),
          validator: (value) =>
              value == null || value.trim().isEmpty ? '请输入显示名称' : null,
          onFieldSubmitted: (_) => _save(),
        ),
      ),
      actions: [
        if (widget.device.hasCustomName)
          TextButton(
            onPressed: () => Navigator.pop(context, ''),
            child: const Text('跟随被控端名称'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}

class EditDeviceDialog extends StatefulWidget {
  const EditDeviceDialog({
    required this.device,
    this.exists,
    super.key,
  });

  final Device device;
  final bool Function(String host, int port)? exists;

  @override
  State<EditDeviceDialog> createState() => _EditDeviceDialogState();
}

class _EditDeviceDialogState extends State<EditDeviceDialog> {
  late final _name = TextEditingController(text: widget.device.name);
  late final _port = TextEditingController(text: '${widget.device.port}');
  late final _mac = TextEditingController(text: widget.device.macAddress ?? '');
  late DeviceOs _os = widget.device.os;
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _name.dispose();
    _port.dispose();
    _mac.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('编辑设备信息'),
      content: SizedBox(
        width: 360,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(
                  labelText: '设备名称',
                  helperText: '修改后仅在此控制端显示',
                ),
                validator: (value) =>
                    value == null || value.trim().isEmpty ? '请输入设备名称' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _port,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: '服务端口（默认 47989）',
                  hintText: '47989',
                ),
                validator: (value) {
                  try {
                    final port = Device.normalizePort(value);
                    if (port != widget.device.port &&
                        widget.exists != null &&
                        widget.exists!(widget.device.host, port)) {
                      return '该地址与端口已存在';
                    }
                    return null;
                  } on FormatException catch (e) {
                    return e.message;
                  }
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _mac,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'MAC 地址（用于局域网唤醒 WoL）',
                  hintText: '例如 AA:BB:CC:DD:EE:FF，留空清除',
                ),
                validator: (value) {
                  try {
                    Device.normalizeMac(value);
                    return null;
                  } on FormatException catch (e) {
                    return e.message;
                  }
                },
              ),
              const SizedBox(height: 14),
              const Text(
                '系统类型',
                style: TextStyle(fontSize: 12, color: Color(0xff64727e)),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final os in DeviceOs.values)
                    if (os != DeviceOs.android || os == _os)
                      ChoiceChip(
                        label: Text(os.label),
                        avatar: Icon(deviceOsIcon(os), size: 16),
                        selected: _os == os,
                        onSelected: (_) => setState(() => _os = os),
                      ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            final mac = Device.normalizeMac(_mac.text);
            final port = Device.normalizePort(_port.text);
            final name = _name.text.trim();
            Navigator.pop(
              context,
              widget.device.copyWith(
                name: name == widget.device.name ? null : name,
                port: port,
                os: _os,
                macAddress: mac,
                clearMacAddress: mac == null,
              ),
            );
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class AddQuickAppDialog extends StatefulWidget {
  const AddQuickAppDialog({required this.existing, super.key});

  final List<QuickApp> existing;

  @override
  State<AddQuickAppDialog> createState() => _AddQuickAppDialogState();
}

class _AddQuickAppDialogState extends State<AddQuickAppDialog> {
  final _name = TextEditingController();
  final _label = TextEditingController();
  final _form = GlobalKey<FormState>();
  String _icon = 'app';

  static const _presets = [
    QuickApp(name: 'Terminal', label: '终端', icon: 'terminal'),
    QuickApp(name: 'Browser', label: '浏览器', icon: 'browser'),
    QuickApp(name: 'Files', label: '文件', icon: 'folder'),
    QuickApp(name: 'Steam', label: 'Steam', icon: 'game'),
  ];

  @override
  void dispose() {
    _name.dispose();
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('添加快速启动应用'),
      content: SizedBox(
        width: 360,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '应用名称需与被控电脑 Sunshine（或本机被控）发布的应用名一致',
                style: TextStyle(fontSize: 12, color: Color(0xff64727e)),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final preset in _presets)
                    ActionChip(
                      label: Text('${preset.label} (${preset.name})'),
                      onPressed: () {
                        _name.text = preset.name;
                        _label.text = preset.label;
                        setState(() => _icon = preset.icon);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(
                  labelText: '主机应用名',
                  hintText: '例如 Terminal 或 Steam',
                ),
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (text.isEmpty) return '请输入主机应用名';
                  if (widget.existing.any(
                    (e) => e.name.toLowerCase() == text.toLowerCase(),
                  )) {
                    return '已添加该应用';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _label,
                decoration: const InputDecoration(
                  labelText: '显示名称（可选）',
                  hintText: '留空使用应用名',
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            final name = _name.text.trim();
            final label = _label.text.trim();
            Navigator.pop(
              context,
              QuickApp(
                name: name,
                label: label.isEmpty ? name : label,
                icon: _icon,
              ),
            );
          },
          child: const Text('添加'),
        ),
      ],
    );
  }
}
