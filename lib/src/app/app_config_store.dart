import 'package:shared_preferences/shared_preferences.dart';
import 'package:secure_memo_app/src/app/app_config.dart';

typedef EditorPosition = ({String id, int offset, double scroll, bool open});

class AppConfigStore {
  AppConfigStore(this._preferences);

  static const String _envKey = 'app.cloudbase.env';
  static const String _regionKey = 'app.cloudbase.region';

  final SharedPreferences _preferences;

  static const _positionKey = 'editor.position.v1';
  EditorPosition? get editorPosition {
    final raw = _preferences.get(_positionKey);
    if (raw is! List || raw.length != 4 || raw.first is! String) return null;
    final offset = int.tryParse(raw[1].toString());
    final scroll = double.tryParse(raw[2].toString());
    if (offset == null ||
        offset < 0 ||
        scroll == null ||
        !scroll.isFinite ||
        scroll < 0) {
      return null;
    }
    return (
      id: raw.first as String,
      offset: offset,
      scroll: scroll,
      open: raw[3] == '1',
    );
  }

  Future<void> savePosition(EditorPosition position) async {
    if (position == editorPosition) return;
    final ok = await _preferences.setStringList(_positionKey, [
      position.id,
      position.offset.toString(),
      position.scroll.toString(),
      position.open ? '1' : '0',
    ]);
    if (!ok) throw StateError('无法记住编辑位置');
  }

  static const _widthKey = 'desktop.columnWidths.v1';

  ({double sidebar, double list})? get columnWidths {
    final raw = _preferences.get(_widthKey);
    if (raw is! List || raw.length != 2) return null;
    final side = double.tryParse(raw.first.toString());
    final list = double.tryParse(raw.last.toString());
    if (side == null ||
        list == null ||
        !side.isFinite ||
        !list.isFinite ||
        side <= 0 ||
        list <= 0) {
      return null;
    }
    return (sidebar: side, list: list);
  }

  Future<void> saveColumnWidths(({double sidebar, double list}) widths) async {
    final saved = await _preferences.setStringList(_widthKey, [
      widths.sidebar.toString(),
      widths.list.toString(),
    ]);
    if (!saved) throw StateError('无法保存栏宽');
  }

  Future<AppConfig> load() async {
    return AppConfig(
      cloudBaseEnv: _preferences.getString(_envKey) ?? '',
      cloudBaseRegion: _preferences.getString(_regionKey) ?? 'ap-shanghai',
    );
  }

  Future<void> save(AppConfig config) async {
    await _preferences.setString(_envKey, config.cloudBaseEnv);
    await _preferences.setString(_regionKey, config.cloudBaseRegion);
  }
}
