// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:clat_pacer/widgets/desktop_frame.dart';

void main() {
  const probe = Key('probe');

  Future<Size> pumpAt(WidgetTester tester, Size window) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => DesktopFrame(child: child!),
      home: const SizedBox.expand(key: probe),
    ));
    return tester.getSize(find.byKey(probe));
  }

  testWidgets('Windows: a wide window centres the app in a readable column',
      (tester) async {
    final size = await pumpAt(tester, const Size(1280, 720));
    expect(size.width, 760);
    expect(size.height, 720);
    final ctx = tester.element(find.byKey(probe));
    expect(MediaQuery.of(ctx).size.width, 760);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows: a narrow window uses the full width', (tester) async {
    final size = await pumpAt(tester, const Size(500, 720));
    expect(size.width, 500);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Android: never constrained, even on a wide tablet',
      (tester) async {
    final size = await pumpAt(tester, const Size(1280, 800));
    expect(size.width, 1280);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
