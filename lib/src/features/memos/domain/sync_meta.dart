class SyncMeta {
  const SyncMeta({
    required this.deviceId,
    required this.version,
    required this.pendingSync,
    required this.lastSyncedAt,
    this.remoteVersion = 0,
  });

  final String deviceId;
  final int version;
  final bool pendingSync;
  final String? lastSyncedAt;

  // Server revision on which this edit is based. Local edits do not advance it.
  final int remoteVersion;

  SyncMeta copyWith({
    String? deviceId,
    int? version,
    bool? pendingSync,
    String? lastSyncedAt,
    int? remoteVersion,
  }) => SyncMeta(
    deviceId: deviceId ?? this.deviceId,
    version: version ?? this.version,
    pendingSync: pendingSync ?? this.pendingSync,
    lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    remoteVersion: remoteVersion ?? this.remoteVersion,
  );

  Map<String, Object?> toJson() => {
    'deviceId': deviceId,
    'version': version,
    'pendingSync': pendingSync,
    'lastSyncedAt': lastSyncedAt,
    'remoteVersion': remoteVersion,
  };

  factory SyncMeta.fromJson(Map<String, dynamic> data) {
    final meta = SyncMeta(
      deviceId: data['deviceId'] as String,
      version: data['version'] as int,
      pendingSync: data['pendingSync'] as bool,
      lastSyncedAt: data['lastSyncedAt'] as String?,
      remoteVersion: data['remoteVersion'] as int? ?? 0,
    );
    if (meta.deviceId.isEmpty || meta.version < 1 || meta.remoteVersion < 0) {
      throw const FormatException('版本信息无效');
    }
    return meta;
  }
}
