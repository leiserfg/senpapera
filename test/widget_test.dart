import 'package:flutter_test/flutter_test.dart';
import 'package:senpapera/main.dart';

void main() {
  testWidgets('shows the starter screen', (tester) async {
    await tester.pumpWidget(const SenpaperaApp());

    expect(find.text('Senpapera'), findsOneWidget);
    expect(find.text('Your new app starts here.'), findsOneWidget);
  });
}
