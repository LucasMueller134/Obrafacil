import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:obra_facil/models/models.dart';
import 'package:obra_facil/services/ia/assistente_ia_servidor.dart';
import 'package:obra_facil/widgets/chat_obra.dart';

import 'avaliacao/obra_exemplo.dart';

/// IA do servidor de mentira: guarda o que recebeu e devolve uma resposta.
class _IaFalsa extends AssistenteIaServidor {
  final RespostaIa? resposta;
  final perguntas = <String>[];
  final perfis = <String>[];
  final obras = <Map<String, Object?>>[];

  _IaFalsa(this.resposta) : super(url: 'https://ia.teste', token: () async => 'tk');

  @override
  Future<RespostaIa?> perguntar(
      {required String pergunta,
      required String perfil,
      required Map<String, Object?> obra,
      List<Map<String, String>> historico = const []}) async {
    perguntas.add(pergunta);
    perfis.add(perfil);
    obras.add(obra);
    return resposta;
  }
}

Future<void> _perguntar(WidgetTester tester, String texto) async {
  await tester.enterText(find.byType(TextField), texto);
  await tester.testTextInput.receiveAction(TextInputAction.send);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));

  Widget tela(ChatObra chat) => MaterialApp(home: Scaffold(body: chat));

  testWidgets('com a IA ligada, a pergunta vai para a IA do servidor', (tester) async {
    final ia = _IaFalsa(const RespostaIa('A IA respondeu com os dados da obra.'));
    await tester.pumpWidget(tela(ChatObra(dados: obraExemplo(), perfil: 'mestre', ia: ia)));
    await _perguntar(tester, 'qual a cor preferida do encanador zxq?');
    expect(ia.perguntas, ['qual a cor preferida do encanador zxq?']);
    expect(ia.perfis, ['mestre']);
    expect(find.text('A IA respondeu com os dados da obra.'), findsOneWidget);
  });

  testWidgets('até o que as regras entendem vai para a IA (100% IA)', (tester) async {
    final ia = _IaFalsa(const RespostaIa('A obra está em 48%, com a alvenaria atrasada.'));
    await tester.pumpWidget(tela(ChatObra(dados: obraExemplo(), ia: ia)));
    await _perguntar(tester, 'como está a obra?');
    expect(ia.perguntas, ['como está a obra?']);
    expect(find.text('A obra está em 48%, com a alvenaria atrasada.'), findsOneWidget);
  });

  testWidgets('IA fora do ar: as regras respondem', (tester) async {
    final ia = _IaFalsa(null);
    await tester.pumpWidget(tela(ChatObra(dados: obraExemplo(), ia: ia)));
    await _perguntar(tester, 'como está a obra?');
    expect(ia.perguntas, hasLength(1));
    expect(find.textContaining('Analisando a obra'), findsNothing);
    expect(find.textContaining('Casa Moura'), findsWidgets);
  });

  testWidgets('a resposta da IA sai formatada (negrito e lista)', (tester) async {
    final ia = _IaFalsa(const RespostaIa('**Resumo:** tudo certo\n\n- comprar cimento\n1. aprovar gastos'));
    await tester.pumpWidget(tela(ChatObra(dados: obraExemplo(), ia: ia)));
    await _perguntar(tester, 'faz um relatório');
    expect(find.text('Resumo: tudo certo'), findsOneWidget);
    expect(find.text('comprar cimento'), findsOneWidget);
    expect(find.text('aprovar gastos'), findsOneWidget);
    expect(find.textContaining('**'), findsNothing);
  });

  RespostaIa comCronograma() => RespostaIa('Montei a proposta.',
      cronograma: PropostaCronograma([
        FasePropostaIa(ordem: 1, nome: 'alvenaria', inicio: DateTime(2026, 11, 10), fim: DateTime(2026, 11, 20)),
        FasePropostaIa(ordem: 2, nome: 'Limpeza final', inicio: DateTime(2027, 3, 20), fim: DateTime(2027, 3, 25)),
      ]));

  testWidgets('cronograma da IA: o dono confirma e as fases são gravadas', (tester) async {
    final ia = _IaFalsa(comCronograma());
    final gravadas = <CronogramaFaseModel>[];
    await tester.pumpWidget(tela(ChatObra(
        dados: obraExemplo(), ia: ia, salvarFase: (f) async => gravadas.add(f))));
    await _perguntar(tester, 'monta um cronograma');
    expect(find.text('Cronograma proposto'), findsOneWidget);
    await tester.ensureVisible(find.text('Aplicar no cronograma'));
    await tester.tap(find.text('Aplicar no cronograma'));
    await tester.pumpAndSettle();
    expect(find.text('Aplicar no cronograma?'), findsOneWidget);
    expect(gravadas, isEmpty, reason: 'nada grava antes de confirmar');
    await tester.tap(find.text('Aplicar'));
    await tester.pumpAndSettle();
    final alvenaria = gravadas.singleWhere((f) => f.id == 'f2');
    expect(alvenaria.nome, 'Alvenaria');
    expect(alvenaria.percentualConcluido, 85);
    expect(alvenaria.dataInicio, DateTime(2026, 11, 10));
    expect(gravadas.singleWhere((f) => f.id.isEmpty).nome, 'Limpeza final');
    expect(find.text('Aplicado no cronograma'), findsOneWidget);
  });

  testWidgets('cronograma da IA: cancelar não grava nada', (tester) async {
    final gravadas = <CronogramaFaseModel>[];
    await tester.pumpWidget(tela(ChatObra(
        dados: obraExemplo(), ia: _IaFalsa(comCronograma()), salvarFase: (f) async => gravadas.add(f))));
    await _perguntar(tester, 'monta um cronograma');
    await tester.ensureVisible(find.text('Aplicar no cronograma'));
    await tester.tap(find.text('Aplicar no cronograma'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(gravadas, isEmpty);
    expect(find.text('Aplicar no cronograma'), findsOneWidget);
  });

  testWidgets('cliente não recebe o botão de aplicar cronograma', (tester) async {
    await tester.pumpWidget(tela(ChatObra(
        dados: obraExemplo(cliente: true), modoCliente: true, ia: _IaFalsa(comCronograma()))));
    await _perguntar(tester, 'monta um cronograma');
    expect(find.text('Montei a proposta.'), findsOneWidget);
    expect(find.text('Aplicar no cronograma'), findsNothing);
  });

  testWidgets('cliente: o resumo que vai para a IA não tem dinheiro', (tester) async {
    final ia = _IaFalsa(const RespostaIa('ok'));
    await tester.pumpWidget(tela(ChatObra(dados: obraExemplo(cliente: true), modoCliente: true, ia: ia)));
    await _perguntar(tester, 'qual a cor preferida do encanador zxq?');
    expect(ia.perfis, ['cliente']);
    final texto = ia.obras.single.toString();
    expect(texto.contains(r'R$'), isFalse, reason: texto);
  });
}
