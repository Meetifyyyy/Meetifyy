import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/widgets/app_select.dart';
import 'auth_palette.dart';

/// Auth-styled [AppSelectStyle] matching `SignupFlow.module.css` + `AuthPalette`.
AppSelectStyle authSelectStyle(BuildContext context) {
  final colors = context.colors;
  final palette = AuthPalette.of(colors);
  final isDark = colors.isDark;
  return AppSelectStyle(
    fill: palette.field,
    fillPressed: isDark ? const Color(0xFF3E3B4A) : const Color(0xFFECEEF2),
    border: palette.fieldBorder,
    focusedBorder: AuthPalette.brand,
    invalidFill: AuthPalette.invalidFill,
    invalidBorder: AuthPalette.danger,
    text: palette.text,
    placeholder: palette.placeholder,
    menuBg: isDark ? const Color(0xFF35333F) : const Color(0xFFF4F5F7),
    menuBorder: palette.fieldBorder,
    rowActive: isDark ? const Color(0xFF423F4D) : const Color(0xFFE8E9EE),
    searchBg: isDark ? const Color(0xFF3C3A47) : const Color(0xFFECEEF2),
    focusRing: palette.focusRing,
    invalidRing: AuthPalette.invalidRing,
    errorText: palette.messageError,
    accent: AuthPalette.brand,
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
