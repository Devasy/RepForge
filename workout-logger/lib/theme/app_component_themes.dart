// Material 3 Expressive component themes, so stock widgets match the RF kit.

import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';

class AppComponentThemes {
  const AppComponentThemes._();

  static const _label = TextStyle(
    fontFamily: 'Geist',
    fontSize: 14,
    fontWeight: FontWeight.w600,
  );
  static const _buttonPadding = EdgeInsets.symmetric(
    horizontal: 24,
    vertical: 14,
  );
  static const _buttonSize = Size(48, 48);

  static ThemeData apply(ThemeData base) => base.copyWith(
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        disabledBackgroundColor: AppColors.glass3,
        disabledForegroundColor: AppColors.textFaint,
        elevation: 0,
        minimumSize: _buttonSize,
        padding: _buttonPadding,
        shape: const StadiumBorder(),
        textStyle: _label,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        disabledBackgroundColor: AppColors.glass3,
        disabledForegroundColor: AppColors.textFaint,
        minimumSize: _buttonSize,
        padding: _buttonPadding,
        shape: const StadiumBorder(),
        textStyle: _label,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.primarySoft,
        disabledForegroundColor: AppColors.textFaint,
        side: const BorderSide(color: AppColors.glassBorderStrong),
        minimumSize: _buttonSize,
        padding: _buttonPadding,
        shape: const StadiumBorder(),
        textStyle: _label,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.primarySoft,
        disabledForegroundColor: AppColors.textFaint,
        shape: const StadiumBorder(),
        textStyle: _label,
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: AppColors.primary,
      foregroundColor: Colors.white,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppRadius.xl)),
      ),
      extendedTextStyle: _label,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: AppColors.cardHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppRadius.sheet)),
      ),
      titleTextStyle: TextStyle(
        fontFamily: 'Geist',
        color: AppColors.textPrimary,
        fontSize: 20,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
      ),
      contentTextStyle: TextStyle(
        fontFamily: 'Geist',
        color: AppColors.textSoft,
        fontSize: 14,
        height: 1.45,
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      modalElevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.sheet),
        ),
      ),
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: AppColors.cardHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppRadius.lg)),
      ),
      iconColor: AppColors.textSoft,
      textStyle: TextStyle(
        fontFamily: 'Geist',
        color: AppColors.textPrimary,
        fontSize: 14,
      ),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: AppColors.textSoft,
      selectedColor: AppColors.primarySoft,
      selectedTileColor: AppColors.primaryContainer,
      titleTextStyle: TextStyle(
        fontFamily: 'Geist',
        color: AppColors.textPrimary,
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
      subtitleTextStyle: TextStyle(
        fontFamily: 'Geist',
        color: AppColors.textSoft,
        fontSize: 12,
      ),
    ),
    expansionTileTheme: const ExpansionTileThemeData(
      shape: Border(),
      collapsedShape: Border(),
      iconColor: AppColors.primarySoft,
      collapsedIconColor: AppColors.textMuted,
      textColor: AppColors.textPrimary,
      collapsedTextColor: AppColors.textPrimary,
    ),
    switchTheme: _switchTheme,
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      side: const BorderSide(color: AppColors.textMuted, width: 2),
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: AppColors.primary,
      inactiveTrackColor: AppColors.primaryContainer,
      thumbColor: AppColors.primary,
      activeTickMarkColor: Colors.transparent,
      inactiveTickMarkColor: AppColors.textFaint,
      valueIndicatorColor: AppColors.cardHigh,
      valueIndicatorTextStyle: TextStyle(
        fontFamily: 'Geist',
        color: AppColors.textPrimary,
        fontSize: 12,
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.primarySoft,
      linearTrackColor: AppColors.primaryContainer,
      linearMinHeight: 4,
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.full)),
    ),
  );

  static final _switchTheme = SwitchThemeData(
    thumbColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return AppColors.textFaint;
      return states.contains(WidgetState.selected)
          ? Colors.white
          : AppColors.textMuted;
    }),
    trackColor: WidgetStateProperty.resolveWith((states) {
      if (!states.contains(WidgetState.selected)) return AppColors.glass3;
      return states.contains(WidgetState.disabled)
          ? AppColors.primaryContainer
          : AppColors.primary;
    }),
    trackOutlineColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.selected)
          ? Colors.transparent
          : AppColors.glassBorderStrong,
    ),
    thumbIcon: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.selected)
          ? const Icon(Icons.check_rounded, color: AppColors.primary)
          : null,
    ),
  );
}
