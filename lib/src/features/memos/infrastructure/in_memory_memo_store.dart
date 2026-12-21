import '../domain/memo_repository.dart';

class InMemoryMemoStore extends MemoRepository {
  MemoLibrary _state = MemoLibrary();

  @override
  Future<T> access<T>(
    T Function(MemoLibrary) action, {
    required bool write,
  }) async {
    final copy = _state.copy();
    final value = action(copy);
    if (write) _state = copy;
    return value;
  }
}
