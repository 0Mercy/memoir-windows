import 'package:secure_memo_app/src/features/memos/domain/memo.dart';

abstract class MemoSyncAdapter {
  Future<void> pushMemo(Memo memo);
  Future<void> deleteMemo(String id);
}
