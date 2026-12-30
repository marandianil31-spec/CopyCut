
import 'package:flutter_test/flutter_test.dart';
import 'package:copycut/main.dart';

void main() {
  testWidgets('CopyCut app launches correctly', (WidgetTester tester) async {
    await tester.pumpWidget(const CopyCutApp());

    expect(find.text('CopyCut'), findsOneWidget);
    expect(
      find.text('One Tap. Automatic Editing.'),
      findsOneWidget,
    );
    expect(find.text('SELECT VIDEO'), findsOneWidget);
  });
}
