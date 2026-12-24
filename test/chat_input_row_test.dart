// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  /// The selection bar shows forward, favourite and reply side by side. They
  /// have to shrink on a narrow phone instead of overflowing.
  testWidgets('selection actions fit on a phone', (tester) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    Widget button(String label, IconData icon, {bool trailing = false}) =>
        Flexible(
          fit: FlexFit.loose,
          child: SizedBox(
            height: 56,
            child: TextButton(
              onPressed: () {},
              child: Row(
                mainAxisSize: .min,
                children: [
                  if (!trailing) ...[Icon(icon), Flexible(child: Text(label))],
                  if (trailing) ...[Flexible(child: Text(label)), Icon(icon)],
                ],
              ),
            ),
          ),
        );

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          bottomNavigationBar: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              button('Reenviar', Icons.keyboard_arrow_left_outlined),
              button('Favorito', Icons.star_outline),
              button('Responder', Icons.keyboard_arrow_right, trailing: true),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
