import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../../core/utils/memo_title.dart';
import '../domain/memo.dart';
import 'memo_actions.dart';

class RecentlyDeletedPage extends StatelessWidget {
  const RecentlyDeletedPage({
    super.key,
    required this.items,
    required this.onBack,
    required this.onRestore,
    required this.onPurge,
  });
  final List<Memo> items;
  final VoidCallback onBack;
  final ValueChanged<Memo> onRestore;
  final ValueChanged<Memo> onPurge;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final now = DateTime.now().toUtc();
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) onBack();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: '返回备忘录',
            onPressed: onBack,
            icon: const Icon(CupertinoIcons.chevron_back),
          ),
          title: const Text('最近删除'),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: items.isEmpty
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          CupertinoIcons.trash,
                          size: 46,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          '没有最近删除的备忘录',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '删除的备忘录会在这里保留 30 天',
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                      ],
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(18),
                      itemCount: items.length + 1,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return Padding(
                            padding: const EdgeInsets.only(left: 4, bottom: 16),
                            child: Text(
                              '备忘录将在删除 30 天后永久移除。恢复后会回到备忘录列表。',
                              style: TextStyle(
                                fontSize: 14,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          );
                        }
                        final memo = items[index - 1];
                        final text = memo.trashContent!;
                        final preview = memoPreview(text);
                        final days =
                            (memo.expiresAt.difference(now).inMilliseconds /
                                    Duration.millisecondsPerDay)
                                .ceil()
                                .clamp(1, 30);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Material(
                            color: colors.surface,
                            borderRadius: BorderRadius.circular(16),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 15, 12, 4),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    deriveMemoTitle(text),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (preview.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 5),
                                      child: Text(
                                        preview,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  const SizedBox(height: 12),
                                  const Divider(),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '剩余 $days 天',
                                          style: TextStyle(
                                            color: colors.onSurfaceVariant,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: () => onRestore(memo),
                                        child: const Text('恢复'),
                                      ),
                                      IconButton(
                                        tooltip: '永久删除',
                                        icon: Icon(
                                          CupertinoIcons.trash,
                                          size: 20,
                                          color: CupertinoColors.systemRed
                                              .resolveFrom(context),
                                        ),
                                        onPressed: () async {
                                          if (await confirmDelete(
                                                context,
                                                permanent: true,
                                              ) &&
                                              context.mounted) {
                                            onPurge(memo);
                                          }
                                        },
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
