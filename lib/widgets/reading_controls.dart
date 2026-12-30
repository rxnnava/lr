import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_controller.dart';
import '../theme.dart';
import 'glass.dart';

class ReadingControls extends StatefulWidget {
  final AppController controller;
  final bool showTheme;

  const ReadingControls({super.key, required this.controller, this.showTheme = true});

  @override
  State<ReadingControls> createState() => _ReadingControlsState();
}

class _ReadingControlsState extends State<ReadingControls> {
  late final TextEditingController _hex;

  @override
  void initState() {
    super.initState();
    _hex = TextEditingController();
    final c = widget.controller.readerTextColor;
    if (c != null && widget.controller.readerTextColorCustom) {
      _hex.text = (c & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();
    }
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _applyHex() {
    var s = _hex.text.trim().replaceAll('#', '').replaceAll(' ', '');
    if (s.length == 3) s = s.split('').map((ch) => '$ch$ch').join();
    if (s.length == 6) s = 'FF$s';
    if (s.length != 8) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a 6-digit hex colour, for example 7A4A21.')));
      return;
    }
    final value = int.tryParse(s, radix: 16);
    if (value == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('That colour code is not valid hex.')));
      return;
    }
    widget.controller.setReaderTextColor(Color(value).toARGB32(), custom: true);
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _selectSwatch(Color color) {
    widget.controller.setReaderTextColor(color.toARGB32());
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.controller;
    final c = context.lc;
    final brightness = Theme.of(context).brightness;
    final swatches = <Color>[...kReaderSwatches, ...kReaderDarkSwatches];
    final unique = <int, Color>{};
    for (final col in swatches) {
      unique[col.toARGB32()] = col;
    }
    final currentColor = app.readerTextColor;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.showTheme) ...[
          _label(context, 'Reader theme'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: ReaderPalettes.all.map((p) {
              final active = app.readerTheme == p.id;
              final resolved = ReaderPalettes.resolve(p.id, brightness);
              return GlassChip(
                selected: active,
                onTap: () => app.setReaderTheme(p.id),
                padding: const EdgeInsets.fromLTRB(8, 7, 12, 7),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: resolved.bg,
                        border: Border.all(color: c.subtext.withValues(alpha: 0.3)),
                      ),
                      child: Text('A', style: TextStyle(color: resolved.text, fontWeight: FontWeight.w700, fontSize: 13)),
                    ),
                    const SizedBox(width: 7),
                    Text(p.name, style: TextStyle(fontSize: 13, fontWeight: active ? FontWeight.w700 : FontWeight.w500, color: active ? c.onAccent : c.text)),
                  ],
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 6),
          Text('Auto follows the app theme — dark mode uses Pure Black.', style: TextStyle(fontSize: 12, color: c.subtext, height: 1.35)),
          const SizedBox(height: 16),
        ],
        _label(context, 'Text colour'),
        Wrap(
          spacing: 9,
          runSpacing: 9,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _AutoSwatch(
              selected: currentColor == null,
              onTap: () => app.setReaderTextColor(null),
            ),
            for (final col in unique.values) _swatch(context, col, currentColor == col.toARGB32()),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _hex,
                maxLength: 7,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-F]'))],
                decoration: const InputDecoration(
                  prefixText: '# ',
                  hintText: 'Custom hex',
                  counterText: '',
                  isDense: true,
                ),
                onSubmitted: (_) => _applyHex(),
              ),
            ),
            const SizedBox(width: 8),
            SoftButton(label: 'Apply', icon: Icons.palette_outlined, onPressed: _applyHex),
          ],
        ),
        const SizedBox(height: 16),
        _label(context, 'Typeface'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: const [
            ('newsreader', 'Newsreader', 'Newsreader'),
            ('newyork', 'New York', 'New York'),
            ('system', 'System', null),
            ('georgia', 'Georgia', 'Georgia'),
            ('palatino', 'Palatino', 'Palatino'),
            ('menlo', 'Menlo', 'Menlo'),
          ].map((item) {
            final active = app.fontId == item.$1;
            return GlassChip(
              selected: active,
              onTap: () => app.setFont(item.$1),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Text(
                item.$2,
                style: TextStyle(
                  fontFamily: item.$3,
                  fontSize: 15,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? c.onAccent : c.text,
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        _slider(context, 'Text size', '${app.fontSize.round()} pt', app.fontSize, 13, 34, 42, app.setFontSize),
        _slider(context, 'Line spacing', app.lineHeight.toStringAsFixed(2), app.lineHeight, 1.2, 2.4, 24, app.setLineHeight),
        _slider(context, 'Page margins', '${app.horizontalMargin.round()} pt', app.horizontalMargin, 10, 56, 46, app.setHorizontalMargin),
        const SizedBox(height: 4),
        _toggle(context, 'Justify text', 'Align both edges', app.justify, app.setJustify),
        _toggle(context, 'Bold text', 'Heavier reading weight', app.boldText, app.setBoldText),
        _toggle(context, 'Auto-scroll with voice', 'Follow the spoken paragraph', app.autoScroll, app.setAutoScroll),
      ],
    );
  }

  Widget _swatch(BuildContext context, Color color, bool selected) {
    final c = context.lc;
    final dark = ThemeData.estimateBrightnessForColor(color) == Brightness.dark;
    return GestureDetector(
      onTap: () => _selectSwatch(color),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: selected ? c.accent : c.subtext.withValues(alpha: 0.35), width: selected ? 3 : 1),
        ),
        child: selected ? Icon(Icons.check_rounded, size: 18, color: dark ? Colors.white : Colors.black87) : null,
      ),
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: Text(text.toUpperCase(), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 0.9, color: context.lc.subtext)),
      );

  Widget _slider(BuildContext context, String title, String value, double current, double min, double max, int divisions, ValueChanged<double> onChanged) {
    final c = context.lc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(title, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: c.text))),
            Text(value, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.accent)),
          ],
        ),
        Slider(value: current.clamp(min, max), min: min, max: max, divisions: divisions, onChanged: onChanged),
        const SizedBox(height: 2),
      ],
    );
  }

  Widget _toggle(BuildContext context, String title, String subtitle, bool value, ValueChanged<bool> onChanged) {
    final c = context.lc;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: c.text)),
                Text(subtitle, style: TextStyle(fontSize: 12, color: c.subtext)),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _AutoSwatch extends StatelessWidget {
  final bool selected;
  final VoidCallback onTap;
  const _AutoSwatch({required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    return Tooltip(
      message: 'Automatic text colour',
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(colors: [Color(0xFF171A2B), Color(0xFFF7F2E7)]),
            border: Border.all(color: selected ? c.accent : c.subtext.withValues(alpha: 0.35), width: selected ? 3 : 1),
          ),
          child: Text('A', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: selected ? Colors.white : Colors.black54, shadows: const [Shadow(color: Colors.black54, blurRadius: 2)])),
        ),
      ),
    );
  }
}
