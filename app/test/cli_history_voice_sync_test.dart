import 'package:aura_app/src/speech/voice_service.dart';
import 'package:aura_app/src/platform/mobile.dart';
import 'package:aura_app/src/widgets/cli_history_view.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Testo visibile dell'ultima risposta: la chat tiene anche una copia completa,
/// nascosta, per la dissolvenza finale; quella visibile è la più corta.
String visible(WidgetTester tester, String marker) {
  final texts = tester
      .widgetList<Text>(find.byType(Text))
      .map((t) => t.data ?? '')
      .where((t) => t.contains(marker))
      .toList()
    ..sort((a, b) => a.length.compareTo(b.length));
  return texts.isEmpty ? '' : texts.first;
}

void main() {
  const user = ChatMessage(role: 'user', content: 'Parla.');
  const line = 'Accesso negato. La griglia rimane sigillata.';
  const prefix = '[AVVISO]\n\n';

  Widget view(List<ChatMessage> history, ValueNotifier<VoiceReveal?> reveal) =>
      MaterialApp(
        home: Scaffold(
          body: CLIHistoryView(
            history: history,
            isLoading: false,
            currentLoadingMessage: '',
            loadingLogs: const [],
            voiceReveal: reveal,
          ),
        ),
      );

  testWidgets('sul telefono un segnale copre l\'attesa della voce',
      (tester) async {
    for (final mobile in [true, false]) {
      debugMobileLayoutOverride = mobile;
      addTearDown(() => debugMobileLayoutOverride = null);
      final reveal = ValueNotifier<VoiceReveal?>(
          const VoiceReveal(line: line, revealed: 0, done: false));
      await tester.pumpWidget(view(const [user], reveal));
      await tester.pumpWidget(view(
          const [user, ChatMessage(role: 'model', content: line)], reveal));
      await tester.pump();
      final wait = find.byKey(const Key('voice_wait'));
      expect(wait, mobile ? findsOneWidget : findsNothing);

      reveal.value = const VoiceReveal(line: line, revealed: 1, done: false);
      await tester.pump();
      expect(wait, findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('il testo segue la voce e compare tutto alla fine',
      (tester) async {
    final reveal = ValueNotifier<VoiceReveal?>(null);
    await tester.pumpWidget(view(const [user], reveal));

    reveal.value = const VoiceReveal(line: line, revealed: 0, done: false);
    await tester.pumpWidget(view(
        const [user, ChatMessage(role: 'model', content: '$prefix$line')],
        reveal));
    await tester.pump();
    expect(visible(tester, '[AVVISO]'), prefix,
        reason: 'il prefisso compare subito, la battuta aspetta la voce');

    reveal.value = const VoiceReveal(line: line, revealed: 15, done: false);
    await tester.pump();
    expect(visible(tester, '[AVVISO]'), '${prefix}Accesso negato.');

    reveal.value = const VoiceReveal(line: line, revealed: 15, done: true);
    await tester.pump();
    expect(visible(tester, '[AVVISO]'), '$prefix$line');

    // Conclusa la battuta, il testo resta intero anche se la voce riparte con altro.
    reveal.value = const VoiceReveal(line: 'Altro.', revealed: 0, done: false);
    await tester.pump();
    expect(visible(tester, '[AVVISO]'), '$prefix$line');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('senza voce attiva resta la macchina da scrivere',
      (tester) async {
    final reveal = ValueNotifier<VoiceReveal?>(
        const VoiceReveal(line: 'Vecchia.', revealed: 8, done: true));
    await tester.pumpWidget(view(const [user], reveal));
    await tester.pumpWidget(
        view(const [user, ChatMessage(role: 'model', content: line)], reveal));
    await tester.pump(const Duration(milliseconds: 100));
    expect(visible(tester, 'Acc').length, inInclusiveRange(1, line.length - 1));
    await tester.pump(const Duration(seconds: 2));
    expect(visible(tester, 'Acc'), line);
  });

  testWidgets(
      'una battuta diversa da quella pronunciata usa la macchina da scrivere',
      (tester) async {
    final reveal = ValueNotifier<VoiceReveal?>(const VoiceReveal(
        line: 'Testo non presente.', revealed: 0, done: false));
    await tester.pumpWidget(view(const [user], reveal));
    await tester.pumpWidget(
        view(const [user, ChatMessage(role: 'model', content: line)], reveal));
    await tester.pump(const Duration(milliseconds: 100));
    expect(visible(tester, 'Acc').length, lessThan(line.length));
    await tester.pump(const Duration(seconds: 2));
    expect(visible(tester, 'Acc'), line);
  });
}
