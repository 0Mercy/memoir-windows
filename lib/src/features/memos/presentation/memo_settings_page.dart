import 'package:flutter/material.dart';

class MemoSettingsPage extends StatelessWidget {
  const MemoSettingsPage({
    super.key,
    required this.onBack,
    required this.pendingCount,
    required this.cloudBaseConfigured,
    required this.cloudBaseReady,
    required this.cloudBaseErrorMessage,
    required this.authLabel,
    required this.onCloudBaseAction,
    required this.isAuthenticated,
    required this.statusMessage,
    required this.showConfigForm,
    required this.envController,
    required this.regionController,
    required this.onSaveConfig,
    required this.onSyncNow,
    required this.isSyncing,
  });
  final VoidCallback onBack;
  final int pendingCount;
  final bool cloudBaseConfigured;
  final bool cloudBaseReady;
  final String? cloudBaseErrorMessage;
  final String authLabel;
  final VoidCallback onCloudBaseAction;
  final bool isAuthenticated;
  final String statusMessage;
  final bool showConfigForm;
  final TextEditingController envController;
  final TextEditingController regionController;
  final VoidCallback onSaveConfig;
  final VoidCallback onSyncNow;
  final bool isSyncing;
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: onBack),
        title: const Text('账户与同步'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            _AppMessageBar(message: statusMessage),
            const SizedBox(height: 16),
            _RuntimeStatusBar(
              cloudBaseConfigured: cloudBaseConfigured,
              cloudBaseReady: cloudBaseReady,
              isAuthenticated: isAuthenticated,
              pendingCount: pendingCount,
              isSyncing: isSyncing,
            ),
            const SizedBox(height: 14),
            if (!cloudBaseConfigured || !cloudBaseReady) ...<Widget>[
              _CloudBaseNotice(
                cloudBaseConfigured: cloudBaseConfigured,
                cloudBaseReady: cloudBaseReady,
                errorMessage: cloudBaseErrorMessage,
              ),
              const SizedBox(height: 14),
            ],
            FilledButton(
              onPressed: onCloudBaseAction,
              child: Text(cloudBaseConfigured ? authLabel : '配置 CloudBase'),
            ),
            if (showConfigForm)
              _CloudBaseConfigForm(
                envController: envController,
                regionController: regionController,
                onSave: onSaveConfig,
              ),
            OutlinedButton(
              onPressed: cloudBaseReady && isAuthenticated && !isSyncing
                  ? onSyncNow
                  : null,
              child: Text('立即同步 ($pendingCount)'),
            ),
          ],
        ),
      ),
    );
  }
}

class _AppMessageBar extends StatelessWidget {
  const _AppMessageBar({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8F5EE),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.info_outline, color: Colors.black54, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(message, style: const TextStyle(color: Colors.black54)),
          ),
        ],
      ),
    );
  }
}

class _RuntimeStatusBar extends StatelessWidget {
  const _RuntimeStatusBar({
    required this.cloudBaseConfigured,
    required this.cloudBaseReady,
    required this.isAuthenticated,
    required this.pendingCount,
    required this.isSyncing,
  });

  final bool cloudBaseConfigured;
  final bool cloudBaseReady;
  final bool isAuthenticated;
  final int pendingCount;
  final bool isSyncing;

  @override
  Widget build(BuildContext context) {
    final List<Widget> chips = <Widget>[
      _StatusChip(
        label: cloudBaseConfigured ? 'CloudBase 已配置' : 'CloudBase 未配置',
        active: cloudBaseConfigured,
      ),
      _StatusChip(
        label: cloudBaseReady ? '云端已就绪' : '云端未就绪',
        active: cloudBaseReady,
      ),
      _StatusChip(
        label: isAuthenticated ? '账号已登录' : '账号未登录',
        active: isAuthenticated,
      ),
      _StatusChip(
        label: isSyncing ? '同步进行中' : '待同步 $pendingCount 条',
        active: isSyncing || pendingCount == 0,
      ),
    ];

    return Wrap(spacing: 10, runSpacing: 10, children: chips);
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.active});

  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: active ? Colors.black : const Color(0xFFF1ECE3),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: active ? Colors.white : Colors.black54,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _CloudBaseNotice extends StatelessWidget {
  const _CloudBaseNotice({
    required this.cloudBaseConfigured,
    required this.cloudBaseReady,
    required this.errorMessage,
  });

  final bool cloudBaseConfigured;
  final bool cloudBaseReady;
  final String? errorMessage;

  @override
  Widget build(BuildContext context) {
    final String message = errorMessage != null && errorMessage!.isNotEmpty
        ? 'CloudBase 初始化失败：$errorMessage'
        : !cloudBaseConfigured
        ? 'CloudBase 还没有配置环境 ID，当前先以本地离线模式运行。'
        : 'CloudBase 初始化未完成，当前先以本地离线模式运行。';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF1ECE3),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.cloud_off, color: Colors.black54),
          const SizedBox(width: 12),
          Expanded(
            child: Text(message, style: const TextStyle(color: Colors.black54)),
          ),
        ],
      ),
    );
  }
}

class _CloudBaseConfigForm extends StatelessWidget {
  const _CloudBaseConfigForm({
    required this.envController,
    required this.regionController,
    required this.onSave,
  });

  final TextEditingController envController;
  final TextEditingController regionController;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.86),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'CloudBase 配置',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: envController,
            decoration: const InputDecoration(
              labelText: '环境 ID',
              hintText: '输入你的 CloudBase 环境 ID',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: regionController,
            decoration: const InputDecoration(
              labelText: '地域',
              hintText: '默认 ap-shanghai',
            ),
          ),
          const SizedBox(height: 14),
          FilledButton(onPressed: onSave, child: const Text('保存配置')),
        ],
      ),
    );
  }
}
