import '../../models/models.dart';
import 'assistente_ia_servidor.dart';

/// O que muda no cronograma da obra quando a pessoa aplica a proposta da IA.
class PlanoCronograma {
  /// Fases a gravar: as que mudaram (mesmo id) e as novas (id vazio).
  final List<CronogramaFaseModel> gravar;
  final int atualizadas;
  final int novas;

  const PlanoCronograma(this.gravar, {required this.atualizadas, required this.novas});

  bool get vazio => gravar.isEmpty;
}

/// Junta a [proposta] da IA com as fases que a obra já tem.
///
/// - Fase com o mesmo nome (sem diferença de maiúscula ou acento) só troca as
///   datas: o andamento (%) e as observações ficam.
/// - Fase que a obra não tem entra nova, com 0%.
/// - Nenhuma fase é apagada: o que a proposta não cita fica como está.
/// - A ordem de todas é refeita pela data de início, para a lista e a
///   maquete seguirem a sequência nova.
PlanoCronograma planoCronograma(
    PropostaCronograma proposta, List<CronogramaFaseModel> existentes, String obraId) {
  final porNome = {for (final f in existentes) _chave(f.nome): f};
  final todas = <({CronogramaFaseModel fase, CronogramaFaseModel? antes, int desempate})>[];
  final usadas = <String>{};
  var atualizadas = 0;
  var novas = 0;

  for (final p in proposta.fases) {
    final antes = porNome[_chave(p.nome)];
    if (antes != null) {
      usadas.add(antes.id);
      final mudou = !_mesmoDia(antes.dataInicio, p.inicio) || !_mesmoDia(antes.dataFim, p.fim);
      if (mudou) atualizadas++;
      todas.add((fase: antes.copyWith(dataInicio: p.inicio, dataFim: p.fim), antes: antes, desempate: antes.ordem));
    } else {
      novas++;
      todas.add((
        fase: CronogramaFaseModel(
            id: '', obraId: obraId, nome: p.nome, ordem: 0, dataInicio: p.inicio, dataFim: p.fim),
        antes: null,
        desempate: 1000 + p.ordem,
      ));
    }
  }
  for (final f in existentes) {
    if (!usadas.contains(f.id)) todas.add((fase: f, antes: f, desempate: f.ordem));
  }

  todas.sort((a, b) {
    final c = a.fase.dataInicio.compareTo(b.fase.dataInicio);
    return c != 0 ? c : a.desempate.compareTo(b.desempate);
  });

  final gravar = <CronogramaFaseModel>[];
  for (var i = 0; i < todas.length; i++) {
    final x = todas[i];
    final fase = x.fase.copyWith(ordem: i);
    final antes = x.antes;
    if (antes == null ||
        antes.ordem != i ||
        !_mesmoDia(antes.dataInicio, fase.dataInicio) ||
        !_mesmoDia(antes.dataFim, fase.dataFim)) {
      gravar.add(fase);
    }
  }
  return PlanoCronograma(gravar, atualizadas: atualizadas, novas: novas);
}

bool _mesmoDia(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

const _acentos = {
  'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'é': 'e', 'ê': 'e', 'è': 'e', 'í': 'i', 'î': 'i',
  'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ç': 'c',
};

String _chave(String nome) {
  final b = StringBuffer();
  for (final c in nome.toLowerCase().trim().split('')) {
    b.write(_acentos[c] ?? c);
  }
  return b.toString().replaceAll(RegExp(r'\s+'), ' ');
}
