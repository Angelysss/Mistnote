import 'package:flutter/material.dart';

import 'dsh/accent.dart';
import 'dsh/dsh_glyphs.dart';
import 'dsh/glass.dart';
import 'dsh/palette.dart';
import 'dsh/semantic_colors.dart';
import 'dsh/surfaces.dart';
import 'dsh/typography.dart';

export 'dsh/dsh_glyphs.dart';
export 'dsh/glass.dart';
export 'dsh/semantic_colors.dart';
export 'dsh/surfaces.dart';
export 'dsh/typography.dart';

ThemeData mistTheme(bool dark) {
  const accent = AppAccent.mist;
  final scheme = dark ? DshPalette.darkScheme(accent) : DshPalette.lightScheme(accent);
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    iconTheme: IconThemeData(color: scheme.onSurface),
    textTheme: AppType.withGlyphLocale(
      AppType.textTheme,
      const Locale('zh', 'CN'),
    ).apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface),
    extensions: [
      dark ? DshSurfaces.dark(accent) : DshSurfaces.light(accent),
      dark ? DshColors.dark : DshColors.light,
    ],
    dividerTheme: DividerThemeData(color: scheme.onSurface.withValues(alpha: .11), thickness: .5, space: .5),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.onSurface.withValues(alpha: .055),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

// Corner glows and neutral gradient extracted from the default DSH Go backdrop.
class Mist extends StatelessWidget {
  final Widget child;
  const Mist({super.key, required this.child});
  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _Backdrop(DshSurfaces.of(context)), child: child);
}

class _Backdrop extends CustomPainter {
  final DshSurfaces s;
  _Backdrop(this.s);
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [s.backdropTop, s.backdropBottom],
        ).createShader(rect),
    );
    void glow(Offset pos, double r, Color color) {
      final bounds = Rect.fromCircle(center: pos, radius: size.longestSide * r);
      canvas.drawRect(
        rect,
        Paint()..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)]).createShader(bounds),
      );
    }

    glow(Offset(size.width * .92, 0), .62, s.glowPrimary);
    glow(Offset(0, size.height), .55, s.glowSecondary);
  }

  @override
  bool shouldRepaint(_Backdrop old) => s != old.s;
}

Widget tool(IconData icon, String label, VoidCallback? action, {bool mirror = false, double size = 23}) =>
    IconButton(
      tooltip: label,
      icon: Transform.flip(
        flipX: mirror,
        child: Icon(icon, size: size),
      ),
      onPressed: action,
    );
Widget capsule(Widget child, {bool circle = false}) => GlassSurface(
  tier: GlassTier.chrome,
  // Small clipped backdrop filters can leave a horizontal sampling seam on
  // Android GPUs. Use the DSH chrome tint, rim and shadow without resampling.
  blur: false,
  stadium: !circle,
  circle: circle,
  child: Material(type: MaterialType.transparency, child: child),
);
Widget group(List<Widget> children) => GlassSurface(
  borderRadius: BorderRadius.circular(20),
  child: Material(
    type: MaterialType.transparency,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, w) in children.indexed) ...[if (i != 0) const Divider(indent: 16, endIndent: 16), w],
      ],
    ),
  ),
);

Widget choice(
  IconData icon,
  String label,
  VoidCallback onTap, {
  VoidCallback? onLongPress,
  String? detail,
  bool danger = false,
  bool selected = false,
}) => ListTile(
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
  leading: Icon(icon, size: 22),
  horizontalTitleGap: 12,
  title: Text(
    label,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
  ),
  textColor: danger ? const Color(0xffee5952) : null,
  iconColor: danger ? const Color(0xffee5952) : null,
  subtitle: detail == null ? null : Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis),
  trailing: selected
      ? Builder(builder: (c) => Icon(DshGlyphs.check, color: Theme.of(c).colorScheme.primary))
      : null,
  onTap: onTap,
  onLongPress: onLongPress,
);

Future<T?> sheet<T>(BuildContext context, WidgetBuilder content) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Colors.transparent,
  barrierColor: Colors.black.withValues(alpha: .46),
  elevation: 0,
  builder: (c) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
    child: _sheetBody(c, content),
  ),
);

// This menu has no input fields. Keep it at the bottom of the window while
// Android closes the IME. Its position must never depend on the IME height.
Future<T?> actionSheet<T>(BuildContext context, WidgetBuilder content) {
  FocusManager.instance.primaryFocus?.unfocus();
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: .46),
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 130),
    pageBuilder: (c, animation, secondary) => SafeArea(
      bottom: false,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Material(
            type: MaterialType.transparency,
            child: GestureDetector(
              onVerticalDragEnd: (drag) {
                if ((drag.primaryVelocity ?? 0) > 180) Navigator.maybePop(c);
              },
              child: _sheetBody(c, content, actions: true),
            ),
          ),
        ),
      ),
    ),
  );
}

Widget _sheetBody(BuildContext context, WidgetBuilder content, {bool actions = false}) => GlassSurface(
  blur: actions ? false : null,
  tier: GlassTier.sheet,
  borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
  child: SafeArea(
    top: false,
    maintainBottomViewPadding: actions,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 9, 16, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              height: 4,
              width: 52,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .32),
                borderRadius: BorderRadius.circular(9),
              ),
            ),
          ),
          const SizedBox(height: 18),
          content(context),
        ],
      ),
    ),
  ),
);

Future<String?> askName(
  BuildContext context,
  String title, {
  String initial = '',
  bool markdown = true,
}) async {
  final ctrl = TextEditingController(text: initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
  String? error;
  final answer = await sheet<String>(
    context,
    (c) => StatefulBuilder(
      builder: (c, update) {
        void submit() {
          var name = ctrl.text.trim();
          if (markdown) {
            name = name.replaceFirst(RegExp(r'(\.(md|markdown))+$', caseSensitive: false), '').trim();
          }
          if (name.isEmpty || name.startsWith('.') || RegExp(r'[\\/:*?"<>|\x00-\x1F]').hasMatch(name)) {
            update(() => error = '请使用有效名称，不含路径或特殊字符');
            return;
          }
          Navigator.pop(c, name);
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(c).textTheme.titleLarge),
            const SizedBox(height: 16),
            TextField(
              controller: ctrl,
              autofocus: true,
              onSubmitted: (_) => submit(),
              decoration: InputDecoration(hintText: markdown ? '文件名' : '文件夹名称', errorText: error),
            ),
            const SizedBox(height: 14),
            FilledButton(onPressed: submit, child: const Text('确定')),
          ],
        );
      },
    ),
  );
  // The closing route can still build during its exit animation.
  Future.delayed(const Duration(milliseconds: 500), ctrl.dispose);
  return answer;
}

void notice(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(text)));
}
