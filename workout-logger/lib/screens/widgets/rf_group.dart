// rf_group.dart — connected list groups: one rounded block, items split by thin gaps.

import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';

// ── RFGroup ──────────────────────────────────────────────────────────────────
class RFGroup extends StatelessWidget {
  const RFGroup({super.key, required this.children, this.color});

  final List<Widget> children;
  final Color? color;

  static const double _gap = 2;

  /// Corners for item [index] of [count]: full outside, tight where items join.
  static BorderRadius radiusFor(int index, int count) => BorderRadius.vertical(
    top: Radius.circular(index == 0 ? AppRadius.xl : AppRadius.join),
    bottom: Radius.circular(index == count - 1 ? AppRadius.xl : AppRadius.join),
  );

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, child) in children.indexed) ...[
        if (i > 0) const SizedBox(height: _gap),
        RFGroupSurface(
          borderRadius: radiusFor(i, children.length),
          color: color,
          child: child,
        ),
      ],
    ],
  );
}

// ── RFGroupSurface ───────────────────────────────────────────────────────────
class RFGroupSurface extends StatelessWidget {
  const RFGroupSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(AppRadius.xl)),
    this.color,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final Color? color;

  @override
  Widget build(BuildContext context) => Material(
    color: color ?? AppColors.glass2,
    borderRadius: borderRadius,
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}

// ── RFIconBadge ──────────────────────────────────────────────────────────────
class RFIconBadge extends StatelessWidget {
  const RFIconBadge({
    super.key,
    required this.icon,
    this.color,
    this.size = 40,
  });

  final IconData icon;

  /// Accent for categories that own a colour; defaults to the brand violet.
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: color?.withValues(alpha: 0.16) ?? AppColors.primaryContainer,
      shape: BoxShape.circle,
    ),
    child: Icon(icon, size: size / 2, color: color ?? AppColors.primarySoft),
  );
}

// ── RFListRow ────────────────────────────────────────────────────────────────
class RFListRow extends StatelessWidget {
  const RFListRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.iconColor,
    this.trailing,
    this.onTap,
    this.loading = false,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Color? iconColor;

  /// Replaces the default chevron shown on tappable rows.
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool loading;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(
      horizontal: AppSpacing.md,
      vertical: AppSpacing.xs,
    ),
    leading: icon == null ? null : RFIconBadge(icon: icon!, color: iconColor),
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle!),
    trailing: loading ? const RFSpinner() : trailing ?? _chevron,
    onTap: onTap,
  );

  Widget? get _chevron => onTap == null
      ? null
      : const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted);
}

// ── RFSwitchRow ──────────────────────────────────────────────────────────────
class RFSwitchRow extends StatelessWidget {
  const RFSwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.padding = EdgeInsets.zero,
  });

  final String title;
  final String? subtitle;
  final bool value;

  /// Null disables the row.
  final ValueChanged<bool>? onChanged;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => SwitchListTile(
    contentPadding: padding,
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle!),
    value: value,
    onChanged: onChanged,
  );
}

// ── RFSpinner ────────────────────────────────────────────────────────────────
class RFSpinner extends StatelessWidget {
  const RFSpinner({super.key, this.size = 18, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CircularProgressIndicator(strokeWidth: 2, color: color),
  );
}
