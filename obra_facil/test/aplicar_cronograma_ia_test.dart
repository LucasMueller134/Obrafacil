import 'package:flutter_test/flutter_test.dart';
import 'package:obra_facil/models/models.dart';
import 'package:obra_facil/services/ia/aplicar_cronograma_ia.dart';
import 'package:obra_facil/services/ia/assistente_ia_servidor.dart';

CronogramaFaseModel _fase(String id, int ordem, String nome, DateTime ini, DateTime fim, int pct) =>
    CronogramaFaseModel(
        id: id, obraId: 'o1', nome: nome, ordem: ordem, dataInicio: ini, dataFim: fim, percentualConcluido: pct);

void main() {
  final existentes = [
    _fase('a', 0, 'Fundação', DateTime(2026, 3, 1), DateTime(2026, 3, 31), 100),
    _fase('b', 1, 'Cobertura', DateTime(2026, 7, 1), DateTime(2026, 10, 31), 80),
    _fase('c', 2, 'Instalações elétricas', DateTime(2026, 8, 1), DateTime(2026, 11, 20), 60),
    _fase('d', 3, 'Pintura', DateTime(2026, 12, 1), DateTime(2026, 12, 15), 0),
  ];

  test('lê a proposta do servidor e recusa formato errado', () {
    final p = PropostaCronograma.deJson({
      'fases': [
        {'ordem': 1, 'nome': 'Cobertura', 'inicio': '2026-11-10', 'fim': '2026-11-24'},
        {'ordem': 2, 'nome': 'Pintura', 'inicio': '2026-11-25', 'fim': '2026-12-04'},
      ],
    })!;
    expect(p.fases.map((f) => f.nome), ['Cobertura', 'Pintura']);
    expect(p.termino, DateTime(2026, 12, 4));
    expect(PropostaCronograma.deJson(null), isNull);
    expect(PropostaCronograma.deJson({'fases': []}), isNull);
    expect(PropostaCronograma.deJson({'fases': [{'nome': 'X', 'inicio': '2026-11-10', 'fim': '2026-11-01'}]}), isNull);
    expect(PropostaCronograma.deJson({'fases': [{'nome': '', 'inicio': '2026-11-10', 'fim': '2026-11-11'}]}), isNull);
  });

  test('casa pelo nome (sem acento), mantém o % e cria só a fase que falta', () {
    final proposta = PropostaCronograma([
      FasePropostaIa(ordem: 1, nome: 'cobertura', inicio: DateTime(2026, 11, 10), fim: DateTime(2026, 11, 24)),
      FasePropostaIa(ordem: 2, nome: 'Instalacoes eletricas', inicio: DateTime(2026, 11, 10), fim: DateTime(2026, 11, 19)),
      FasePropostaIa(ordem: 3, nome: 'Revestimentos', inicio: DateTime(2026, 11, 25), fim: DateTime(2026, 12, 4)),
      FasePropostaIa(ordem: 4, nome: 'Pintura', inicio: DateTime(2026, 12, 5), fim: DateTime(2026, 12, 11)),
    ]);
    final plano = planoCronograma(proposta, existentes, 'o1');
    expect(plano.atualizadas, 3);
    expect(plano.novas, 1);
    final porNome = {for (final f in plano.gravar) f.nome: f};
    expect(porNome.containsKey('Fundação'), isFalse, reason: 'fase que não mudou não é regravada');
    expect(porNome['Cobertura']!.id, 'b');
    expect(porNome['Cobertura']!.percentualConcluido, 80);
    expect(porNome['Cobertura']!.dataFim, DateTime(2026, 11, 24));
    expect(porNome['Instalações elétricas']!.id, 'c');
    expect(porNome['Revestimentos']!.id, '');
    expect(porNome['Revestimentos']!.percentualConcluido, 0);
    // ordem refeita pela data de início: Fundação 0, Cobertura 1, Elétrica 2, Revestimentos 3, Pintura 4
    expect(porNome['Revestimentos']!.ordem, 3);
    expect(porNome['Pintura']!.ordem, 4);
  });

  test('proposta igual ao que já existe não grava nada', () {
    final proposta = PropostaCronograma([
      FasePropostaIa(ordem: 1, nome: 'Pintura', inicio: DateTime(2026, 12, 1), fim: DateTime(2026, 12, 15)),
    ]);
    expect(planoCronograma(proposta, existentes, 'o1').vazio, isTrue);
  });
}
