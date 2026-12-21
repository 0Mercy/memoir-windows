import 'dart:math';

import 'package:characters/characters.dart';

enum FieldKind {
  account('账号'),
  email('邮箱'),
  phone('手机号'),
  password('密码'),
  card('银行卡号'),
  url('登录网址'),
  text('文本'),
  number('数字'),
  secret('隐藏文本'),
  notes('备注');

  const FieldKind(this.label);
  final String label;

  bool get hidden => this == password || this == card || this == secret;
  bool get login => this == account || this == email || this == phone;
}

enum VaultTemplate {
  website('网站或 App', [FieldKind.account, FieldKind.password]),
  apple('Apple 账户', [FieldKind.account, FieldKind.password]),
  cloud('云服务', [FieldKind.account, FieldKind.password, FieldKind.url]),
  bank('银行卡', [FieldKind.card, FieldKind.text, FieldKind.phone]),
  email('邮箱', [FieldKind.email, FieldKind.password, FieldKind.url]),
  custom('自定义', []);

  const VaultTemplate(this.label, this.kinds);
  final String label;
  final List<FieldKind> kinds;

  String fieldLabel(FieldKind kind) => switch ((this, kind)) {
    (apple, FieldKind.account) => '邮箱或手机号',
    (bank, FieldKind.text) => '持卡人',
    _ => kind.label,
  };
}

class VaultField {
  const VaultField(this.kind, this.label, this.value);
  final FieldKind kind;
  final String label;
  final String value;

  Map<String, Object> toJson() => {
    'type': kind.name,
    'label': label,
    'value': value,
  };

  factory VaultField.fromJson(Map<String, dynamic> map) => VaultField(
    FieldKind.values.byName(map['type'] as String),
    map['label'] as String,
    map['value'] as String,
  );

  bool get valid =>
      label.trim().isNotEmpty &&
      label.length <= 80 &&
      value.isNotEmpty &&
      value.length <= 16384 &&
      !value.contains('\u0000') &&
      (kind != FieldKind.card || RegExp(r'^[0-9]{8,19}$').hasMatch(value));
}

class VaultEntry {
  VaultEntry({
    required this.id,
    required this.name,
    required this.alias,
    required this.template,
    required Iterable<VaultField> fields,
    this.favorite = false,
    this.importedCopy = false,
  }) : fields = List.unmodifiable(fields) {
    if (id.isEmpty ||
        id.length > 64 ||
        name.trim().isEmpty ||
        name.length > 120 ||
        alias.length > 80 ||
        this.fields.isEmpty ||
        this.fields.length > 40 ||
        !this.fields.every((f) => f.valid)) {
      throw const FormatException('无效的密码库记录');
    }
  }

  final String id;
  final String name;
  final String alias;
  final VaultTemplate template;
  final List<VaultField> fields;
  final bool favorite;
  final bool importedCopy;

  VaultEntry copyWith({String? id, bool? favorite, bool? importedCopy}) =>
      VaultEntry(
        id: id ?? this.id,
        name: name,
        alias: alias,
        template: template,
        favorite: favorite ?? this.favorite,
        importedCopy: importedCopy ?? this.importedCopy,
        fields: fields,
      );

  String get title => alias.isEmpty ? name : '$name · $alias';

  // Do not build a general-purpose search index from the decrypted JSON.
  bool matches(String query) {
    final term = query.trim().toLowerCase();
    bool hit(String text) => text.toLowerCase().contains(term);
    return term.isEmpty ||
        hit(name) ||
        hit(alias) ||
        hit(template.label) ||
        (importedCopy && hit('导入副本')) ||
        fields.any(
          (f) => (f.kind.login || f.kind == FieldKind.url) && hit(f.value),
        );
  }

  String get subtitle {
    if (template == VaultTemplate.bank) {
      final card = fields.where((f) => f.kind == FieldKind.card).firstOrNull;
      if (card != null) {
        return '••••  ${card.value.substring(card.value.length - 4)}';
      }
    }
    final login = fields.where((f) => f.kind.login).firstOrNull;
    if (login == null) return template.label;
    final chars = login.value.characters;
    if (chars.length <= 3) return '••••';
    return '${chars.first}•••${chars.last}';
  }

  Map<String, Object> toJson() => {
    'id': id,
    'favorite': favorite,
    if (importedCopy) 'importedCopy': true,
    'name': name,
    'alias': alias,
    'template': template.name,
    'fields': fields.map((f) => f.toJson()).toList(),
  };

  // Import uses these only for the lifetime of its in-memory set. The hash
  // never goes into a backup or log, and collisions require full equality.
  int get contentHash => Object.hash(
    name,
    alias,
    template,
    Object.hashAll(fields.map((f) => Object.hash(f.kind, f.label, f.value))),
  );

  bool sameContent(VaultEntry other) {
    if (name != other.name ||
        alias != other.alias ||
        template != other.template ||
        fields.length != other.fields.length) {
      return false;
    }
    for (var i = 0; i < fields.length; i++) {
      final a = fields[i], b = other.fields[i];
      if (a.kind != b.kind || a.label != b.label || a.value != b.value) {
        return false;
      }
    }
    return true;
  }

  factory VaultEntry.fromJson(Map<String, dynamic> map) => VaultEntry(
    id: map['id'] as String,
    name: map['name'] as String,
    alias: map['alias'] as String,
    template: VaultTemplate.values.byName(map['template'] as String),
    fields: (map['fields'] as List).cast<Map<String, dynamic>>().map(
      VaultField.fromJson,
    ),
    favorite: map['favorite'] as bool,
    importedCopy: map['importedCopy'] as bool? ?? false,
  );
}

String generatePassword({int length = 20, bool symbols = true}) {
  RangeError.checkValueInInterval(length, 12, 64);
  final random = Random.secure();
  final groups = [
    'abcdefghijkmnopqrstuvwxyz',
    'ABCDEFGHJKLMNPQRSTUVWXYZ',
    '23456789',
    if (symbols) '!@#%&*-_+=?',
  ];
  final alphabet = groups.join();
  while (true) {
    final value = List.generate(
      length,
      (_) => alphabet[random.nextInt(alphabet.length)],
    ).join();
    if (groups.every((group) => group.split('').any(value.contains))) {
      return value;
    }
  }
}
