import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vellum/ui/theme/rustic.dart';
import 'package:vellum/ui/theme/vellum_theme.dart';

/// Headings and table-of-contents rows must fit on small phones with large
/// text. Any overflow fails the test.
void main() {
  for (final width in [280.0, 360.0]) {
    for (final scale in [1.0, 1.3, 1.6, 2.0]) {
      testWidgets('fit at ${width.toInt()}px wide, text x$scale', (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          theme: buildVellumTheme('amber'),
          home: MediaQuery(
            data: MediaQueryData(size: Size(width, 900), textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: ListView(children: [
                for (final (t, n) in [('Continue Listening', '12'), ('A Very Long Series Name That Goes On', '1234'), ('Sci-Fi', '3')])
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
                    child: GiltHeading(t, note: n, leading: const Icon(Icons.arrow_back_ios_new_rounded, size: 15)),
                  ),
                const Padding(padding: EdgeInsets.fromLTRB(18, 16, 18, 10), child: GiltHeading('Listening Party')),
                for (final (t, d) in [('Chapter 1', '12:04'), ('The Boy Who Lived and Then Some More Words Here', '1:02:33'), ('Epilogue', '10:23:45'), ('X', '')])
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    leading: Text('120', style: vellumTabularStyle),
                    title: ContentsLine(title: t, time: d, isCurrent: false),
                  ),
              ]),
            ),
          ),
        ));
      });
    }
  }
}
