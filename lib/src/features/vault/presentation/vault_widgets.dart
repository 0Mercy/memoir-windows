import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../domain/vault_entry.dart';
import '../domain/vault_ports.dart';

String safeVaultError(Object e) =>
    e is VaultException ? e.message : '操作未完成，请重试。';

void vaultMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..removeCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
}

Future<T?> vaultRoute<T>(
  BuildContext context,
  Widget page, {
  bool swipeBack = false,
}) {
  VaultPrivacy.of(context).reveal(null);
  FocusScope.of(context).unfocus();
  if (swipeBack && Theme.of(context).platform == TargetPlatform.iOS) {
    return Navigator.of(context).push<T>(
      CupertinoPageRoute<T>(allowSnapshotting: false, builder: (_) => page),
    );
  }
  return Navigator.of(context).push<T>(
    PageRouteBuilder<T>(
      pageBuilder: (_, _, _) => page,
      allowSnapshotting: false,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
    ),
  );
}

Future<bool> vaultConfirm(
  BuildContext context, {
  required String title,
  required String action,
  required String message,
}) async =>
    await showCupertinoDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, true),
            isDestructiveAction: true,
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

class VaultPrivacy extends InheritedWidget {
  const VaultPrivacy({
    super.key,
    required this.shown,
    required this.passwordRequired,
    required this.refresh,
    required this.reveal,
    required this.lock,
    required this.touch,
    required super.child,
  });
  final Object? shown;
  final bool passwordRequired;
  final VoidCallback refresh;
  final ValueChanged<Object?> reveal;
  final VoidCallback lock;
  final VoidCallback touch;
  static VaultPrivacy of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VaultPrivacy>()!;
  @override
  bool updateShouldNotify(VaultPrivacy old) =>
      !identical(shown, old.shown) || passwordRequired != old.passwordRequired;
}

class LockButton extends StatelessWidget {
  const LockButton({super.key});
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: VaultPrivacy.of(context).passwordRequired ? '立即锁定' : '收起密码库',
    icon: Icon(
      VaultPrivacy.of(context).passwordRequired
          ? CupertinoIcons.lock
          : CupertinoIcons.eye_slash,
      size: 21,
    ),
    onPressed: VaultPrivacy.of(context).lock,
  );
}

class VaultGroup extends StatelessWidget {
  const VaultGroup({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(15),
    clipBehavior: Clip.antiAlias,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const Divider(indent: 16),
          children[i],
        ],
      ],
    ),
  );
}

class VaultBadge extends StatelessWidget {
  const VaultBadge(this.template, {super.key, this.size = 40});
  final VaultTemplate template;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (template) {
      VaultTemplate.bank => (
        CupertinoIcons.creditcard_fill,
        const Color(0xff20885b),
      ),
      VaultTemplate.cloud => (
        CupertinoIcons.cloud_fill,
        const Color(0xff347ed7),
      ),
      VaultTemplate.website => (CupertinoIcons.globe, const Color(0xff5861cd)),
      VaultTemplate.apple => (
        CupertinoIcons.person_crop_circle_fill,
        const Color(0xff525259),
      ),
      VaultTemplate.email => (
        CupertinoIcons.envelope_fill,
        const Color(0xff008491),
      ),
      VaultTemplate.custom => (
        CupertinoIcons.square_grid_2x2_fill,
        const Color(0xff9b5bc5),
      ),
    };
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(size * .26),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.lerp(color, Colors.white, .19)!, color],
        ),
      ),
      child: Icon(icon, size: size * .57, color: Colors.white),
    );
  }
}

/// Nothing secret goes into the hint, label, autofill group or a restoration ID.
class VaultInput extends StatefulWidget {
  const VaultInput({
    super.key,
    required this.controller,
    required this.label,
    this.kind = FieldKind.text,
    this.hint,
    this.submit,
    this.autofocus = false,
    this.enabled = true,
    this.fixedMask = false,
  });
  final TextEditingController controller;
  final String label;
  final FieldKind kind;
  final String? hint;
  final VoidCallback? submit;
  final bool autofocus;
  final bool enabled;
  final bool fixedMask;
  @override
  State<VaultInput> createState() => _VaultInputState();
}

class _VaultInputState extends State<VaultInput> {
  final _token = Object();
  @override
  Widget build(BuildContext context) {
    final privacy = VaultPrivacy.of(context);
    final hidden = widget.kind.hidden;
    final visible = identical(_token, privacy.shown);
    final notes = widget.kind == FieldKind.notes;
    return TextField(
      controller: widget.controller,
      autofocus: widget.autofocus,
      enabled: widget.enabled,
      obscureText: hidden && !visible,
      enableSuggestions: false,
      autocorrect: false,
      enableIMEPersonalizedLearning: false,
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      autofillHints: null,
      enableInteractiveSelection: !hidden || !visible,
      onChanged: (_) => privacy.touch(),
      keyboardType: switch (widget.kind) {
        FieldKind.card || FieldKind.number => TextInputType.number,
        FieldKind.phone => TextInputType.phone,
        FieldKind.email => TextInputType.emailAddress,
        FieldKind.url => TextInputType.url,
        FieldKind.password || FieldKind.secret => TextInputType.visiblePassword,
        FieldKind.notes => TextInputType.multiline,
        _ => TextInputType.text,
      },
      minLines: notes ? 2 : 1,
      maxLines: notes ? 5 : 1,
      textInputAction: notes
          ? TextInputAction.newline
          : widget.submit == null
          ? TextInputAction.next
          : TextInputAction.done,
      onSubmitted: widget.submit == null ? null : (_) => widget.submit!(),
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint,
        filled: false,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
        suffixIcon: hidden && !widget.fixedMask
            ? IconButton(
                tooltip: '${visible ? '隐藏' : '显示'}${widget.label}',
                icon: Icon(
                  visible ? CupertinoIcons.eye_slash : CupertinoIcons.eye,
                  size: 20,
                ),
                onPressed: () => privacy.reveal(visible ? null : _token),
              )
            : null,
      ),
    );
  }
}

class VaultCaption extends StatelessWidget {
  const VaultCaption(
    this.text, {
    super.key,
    this.error = false,
    this.center = false,
  });
  final String text;
  final bool error;
  final bool center;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 5),
      child: Text(
        text,
        textAlign: center ? TextAlign.center : null,
        style: TextStyle(
          color: error ? colors.error : colors.onSurfaceVariant,
          fontSize: 13,
          height: 1.45,
        ),
      ),
    );
  }
}
