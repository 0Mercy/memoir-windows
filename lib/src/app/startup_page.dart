import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Both filesystem bootstrap and library unlock can fail independently.
/// No private file paths or plugin exceptions are sent to the UI.
class StartupPage extends StatelessWidget {
  const StartupPage({super.key, this.onRetry});
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final mac = Theme.of(context).platform == TargetPlatform.macOS;
    final failed = onRetry != null;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 370),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!failed)
                    const CupertinoActivityIndicator(radius: 13)
                  else
                    Icon(
                      CupertinoIcons.lock_shield,
                      size: 36,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  if (failed || mac) ...[
                    const SizedBox(height: 16),
                    Text(
                      failed
                          ? '暂时无法打开本地备忘录。原数据已保留，请检查设备解锁状态、存储空间和访问权限后重试。'
                          : '正在打开备忘录。如系统提示 Memoir 访问钥匙串，请核对应用名称并允许读取本机密钥。',
                      style: TextStyle(
                        height: 1.55,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  if (failed) ...[
                    const SizedBox(height: 12),
                    TextButton(onPressed: onRetry, child: const Text('重试')),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
