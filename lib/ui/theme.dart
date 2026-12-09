import 'package:material_ui/material_ui.dart';

/// Warna tema SATSET: latar hampir hitam, aksen cyan, tombol gradasi
/// teal ke ungu.
class SatsetColors {
  const SatsetColors._();

  static const Color background = Color(0xFF0E1015);
  static const Color surface = Color(0xFF171B24);
  static const Color surfaceLight = Color(0xFF1F2531);
  static const Color border = Color(0xFF2A3140);
  static const Color cyan = Color(0xFF22D3EE);
  static const Color teal = Color(0xFF14B8A6);
  static const Color purple = Color(0xFF8B5CF6);
  static const Color textPrimary = Color(0xFFF3F6FB);
  static const Color textSecondary = Color(0xFF9AA7BB);
  static const Color danger = Color(0xFFF87171);
  static const Color success = Color(0xFF34D399);
  static const Color logBackground = Color(0xFF0A0C10);
}

const double kRadius = 12;

ThemeData buildSatsetTheme() {
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(kRadius),
    borderSide: const BorderSide(color: SatsetColors.border),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: SatsetColors.background,
    colorScheme: const ColorScheme.dark(
      primary: SatsetColors.cyan,
      secondary: SatsetColors.purple,
      surface: SatsetColors.surface,
      onSurface: SatsetColors.textPrimary,
      error: SatsetColors.danger,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: SatsetColors.background,
      foregroundColor: SatsetColors.textPrimary,
      elevation: 0,
    ),
    cardTheme: CardThemeData(
      color: SatsetColors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadius),
        side: const BorderSide(color: SatsetColors.border),
      ),
      margin: EdgeInsets.zero,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: SatsetColors.surfaceLight,
      labelStyle: const TextStyle(color: SatsetColors.textSecondary),
      hintStyle: const TextStyle(color: SatsetColors.textSecondary),
      border: border,
      enabledBorder: border,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(kRadius),
        borderSide: const BorderSide(color: SatsetColors.cyan, width: 1.5),
      ),
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: SatsetColors.cyan,
      linearTrackColor: SatsetColors.surfaceLight,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: SatsetColors.surfaceLight,
      contentTextStyle: const TextStyle(color: SatsetColors.textPrimary),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadius),
      ),
    ),
    dividerTheme: const DividerThemeData(color: SatsetColors.border),
  );
}

/// Tombol utama gradasi teal ke ungu, teks putih.
class GradientButton extends StatelessWidget {
  const GradientButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(kRadius),
          gradient: enabled
              ? const LinearGradient(
                  colors: <Color>[SatsetColors.teal, SatsetColors.purple],
                )
              : null,
          color: enabled ? null : SatsetColors.surfaceLight,
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(kRadius),
          onTap: onPressed,
          child: Container(
            constraints: const BoxConstraints(minHeight: 50),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (icon != null) ...<Widget>[
                  Icon(
                    icon,
                    size: 20,
                    color: enabled
                        ? Colors.white
                        : SatsetColors.textSecondary,
                  ),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: enabled
                          ? Colors.white
                          : SatsetColors.textSecondary,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Tombol sekunder garis tepi.
class SecondaryButton extends StatelessWidget {
  const SecondaryButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.danger = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final color = !enabled
        ? SatsetColors.textSecondary
        : (danger ? SatsetColors.danger : SatsetColors.cyan);
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: icon == null ? const SizedBox.shrink() : Icon(icon, size: 20),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        side: BorderSide(
          color: enabled ? color : SatsetColors.border,
        ),
        minimumSize: const Size(0, 50),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadius),
        ),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Kartu seksi dengan judul opsional.
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    this.title,
    required this.child,
  });

  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (title != null) ...<Widget>[
              Text(
                title!,
                style: const TextStyle(
                  color: SatsetColors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
            ],
            child,
          ],
        ),
      ),
    );
  }
}

class DropdownOption<T> {
  const DropdownOption(this.value, this.label);

  final T value;
  final String label;
}

/// Dropdown preset dengan label di atasnya, gaya sama dengan TextField.
class LabeledDropdown<T> extends StatelessWidget {
  const LabeledDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final T value;
  final List<DropdownOption<T>> options;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          label,
          style: const TextStyle(
            color: SatsetColors.textSecondary,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          decoration: BoxDecoration(
            color: SatsetColors.surfaceLight,
            borderRadius: BorderRadius.circular(kRadius),
            border: Border.all(color: SatsetColors.border),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              value: value,
              isExpanded: true,
              dropdownColor: SatsetColors.surfaceLight,
              iconEnabledColor: SatsetColors.cyan,
              style: const TextStyle(
                color: SatsetColors.textPrimary,
                fontSize: 15,
              ),
              items: options
                  .map(
                    (option) => DropdownMenuItem<T>(
                      value: option.value,
                      child: Text(
                        option.label,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: onChanged == null
                  ? null
                  : (T? newValue) {
                      if (newValue != null) {
                        onChanged!(newValue);
                      }
                    },
            ),
          ),
        ),
      ],
    );
  }
}

/// Baris label dan nilai yang sejajar, untuk kartu info.
class InfoRow extends StatelessWidget {
  const InfoRow({
    super.key,
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: const TextStyle(
                color: SatsetColors.textSecondary,
                fontSize: 14,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: SatsetColors.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Kotak pesan error atau tips.
class MessageBox extends StatelessWidget {
  const MessageBox({
    super.key,
    required this.message,
    this.isError = true,
  });

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final color = isError ? SatsetColors.danger : SatsetColors.cyan;
    return Container(
      decoration: BoxDecoration(
        color: SatsetColors.surfaceLight,
        borderRadius: BorderRadius.circular(kRadius),
        border: Border.all(color: color),
      ),
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            isError ? Icons.error_outline : Icons.lightbulb_outline,
            color: color,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: SatsetColors.textPrimary,
                fontSize: 14,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
