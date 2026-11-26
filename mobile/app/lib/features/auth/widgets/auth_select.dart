import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/widgets/app_select.dart';
import 'auth_palette.dart';

/// Auth-styled [AppSelectStyle] matching `SignupFlow.module.css` + `AuthPalette`.
AppSelectStyle authSelectStyle(BuildContext context) {
  final colors = context.colors;
  final palette = AuthPalette.of(colors);
  final isDark = colors.isDark;
  final focusAccent = isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB);
  return AppSelectStyle(
    fill: palette.field,
    focusedFill: palette.fieldFocused,
    fillPressed: isDark ? const Color(0xFF3E3B4A) : const Color(0xFFDCE6EE),
    border: palette.fieldBorder,
    focusedBorder: focusAccent.withValues(alpha: isDark ? 0.72 : 0.68),
    invalidFill: palette.field,
    invalidBorder: AuthPalette.danger.withValues(alpha: 0.75),
    text: palette.text,
    placeholder: palette.placeholder,
    menuBg: isDark ? const Color(0xFF35333F) : const Color(0xFFF4F7FA),
    menuBorder: palette.fieldBorder,
    rowActive: isDark ? const Color(0xFF423F4D) : const Color(0xFFE6EEF4),
    searchBg: isDark ? const Color(0xFF3C3A47) : const Color(0xFFE6EEF4),
    focusRing: palette.focusRing,
    invalidRing: AuthPalette.invalidRing,
    errorText: palette.messageError,
    accent: focusAccent,
    height: 54,
    borderRadius: 18,
    borderless: true,
  );
}

/// Auth-kit dropdown wrapping [AppSelect] with [authSelectStyle].
class AuthSelect extends StatelessWidget {
  const AuthSelect({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    required this.placeholder,
    this.label,
    this.error,
    this.reserveMessage = false,
    this.enabled = true,
    this.searchable,
    this.placement = AppSelectPlacement.auto,
    this.semanticLabel,
    this.minMenuWidth = 140,
  });

  final String value;
  final List<AppSelectOption> options;
  final ValueChanged<String> onChanged;
  final String placeholder;
  final String? label;
  final String? error;
  final bool reserveMessage;
  final bool enabled;
  final bool? searchable;
  final AppSelectPlacement placement;
  final String? semanticLabel;
  final double minMenuWidth;

  @override
  Widget build(BuildContext context) {
    return AppSelect(
      value: value,
      options: options,
      onChanged: onChanged,
      placeholder: placeholder,
      label: label,
      error: error,
      reserveMessage: reserveMessage,
      enabled: enabled,
      searchable: searchable,
      placement: placement,
      style: authSelectStyle(context),
      semanticLabel: semanticLabel,
      minMenuWidth: minMenuWidth,
    );
  }
}
