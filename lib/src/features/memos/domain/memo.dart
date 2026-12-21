import '../../../core/utils/memo_title.dart';
import 'sync_meta.dart';
import 'package:uuid/uuid.dart';

typedef Placement = ({String noteId, String folderId, bool pinned});

String placementId(String noteId) =>
    const Uuid().v5(Namespace.url.value, 'memoir:placement:$noteId');

class Memo {
  static const welcomeContent = "欢迎使用 Memoir\n这是一条本地离线示例备忘录。";
  bool get isWelcome =>
      id == "seed-memo" && content == welcomeContent && syncMeta.version == 1;
  const Memo({
    required this.id,
    required this.title,
    required this.content,
    required this.updatedAt,
    required this.syncMeta,
    this.deleted = false,
    this.trashContent,
    this.conflict = false,
    this.folderName,
    this.placement,
  });

  final String id;
  final String title;
  final String content;
  final String updatedAt;
  final SyncMeta syncMeta;
  final bool deleted;
  // Older clients require deleted records to have an empty content field.
  // updatedAt is the deletion time until restored or purged.
  final String? trashContent;
  static const retention = Duration(days: 30);
  DateTime get expiresAt => DateTime.parse(updatedAt).toUtc().add(retention);
  bool expired(DateTime now) =>
      trashContent != null && !now.isBefore(expiresAt);
  final bool conflict;
  // Separate encrypted records prevent legacy text edits from losing filing
  // information. A deleted, empty compatibility envelope hides them on v1.
  final String? folderName;
  final Placement? placement;
  bool get isOrganization => folderName != null || placement != null;

  Map<String, Object?> get organizationJson => {
    if (folderName != null) 'folderName': folderName,
    if (placement case final p?)
      'placement': {
        'noteId': p.noteId,
        'folderId': p.folderId,
        'pinned': p.pinned,
      },
  };

  bool sameText(Memo other) =>
      deleted == other.deleted &&
      folderName == other.folderName &&
      placement == other.placement &&
      trashContent == other.trashContent &&
      (trashContent == null || updatedAt == other.updatedAt) &&
      content == other.content &&
      conflict == other.conflict;

  Memo copyWith({
    String? id,
    String? title,
    String? content,
    String? updatedAt,
    SyncMeta? syncMeta,
    bool? deleted,
    bool? conflict,
  }) => Memo(
    id: id ?? this.id,
    title: title ?? (content == null ? this.title : deriveMemoTitle(content)),
    content: content ?? this.content,
    updatedAt: updatedAt ?? this.updatedAt,
    syncMeta: syncMeta ?? this.syncMeta,
    deleted: deleted ?? this.deleted,
    trashContent: (deleted ?? this.deleted) ? trashContent : null,
    conflict: conflict ?? this.conflict,
    folderName: folderName,
    placement: placement,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'content': content,
    'updatedAt': updatedAt,
    'deleted': deleted,
    ...organizationJson,
    if (trashContent != null) 'trash': trashContent,
    'conflict': conflict,
    'syncMeta': syncMeta.toJson(),
  };

  factory Memo.fromJson(Map<String, dynamic> data) {
    final content = data['content'] as String;
    final updated = data['updatedAt'] as String;
    final id = data['id'] as String;
    final deleted = data['deleted'] as bool? ?? false;
    final trash = data['trash'] as String?;
    final folder = data['folderName'] as String?;
    final raw = data['placement'] as Map<String, dynamic>?;
    final Placement? placement = raw == null
        ? null
        : (
            noteId: raw['noteId'] as String,
            folderId: raw['folderId'] as String,
            pinned: raw['pinned'] as bool,
          );
    if ((folder != null || placement != null) && (!deleted || trash != null) ||
        folder != null && (folder.trim().isEmpty || placement != null) ||
        placement != null &&
            (placement.noteId.isEmpty || placementId(placement.noteId) != id)) {
      throw const FormatException('分类记录无效');
    }
    if (id.isEmpty ||
        DateTime.tryParse(updated) == null ||
        (deleted && content.isNotEmpty) ||
        (!deleted && trash != null)) {
      throw const FormatException('备忘录记录无效');
    }
    return Memo(
      id: id,
      title: deleted ? '' : deriveMemoTitle(content),
      content: content,
      updatedAt: updated,
      deleted: deleted,
      trashContent: trash,
      folderName: folder,
      placement: placement,
      conflict: data['conflict'] as bool? ?? false,
      syncMeta: SyncMeta.fromJson(data['syncMeta'] as Map<String, dynamic>),
    );
  }
}
