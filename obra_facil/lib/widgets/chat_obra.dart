import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:provider/provider.dart';

import '../design/design.dart';
import '../models/models.dart';
import '../services/firestore_service.dart';
import '../services/ia/aplicar_cronograma_ia.dart';
import '../services/ia/assistente_ia_servidor.dart';
import '../services/ia/perguntas_obra_service.dart';
import '../services/ia/resumo_obra_ia.dart';
import '../services/ia/voz_service.dart';
import '../utils/formatters.dart';
import 'texto_formatado.dart';

/// Conversa com o assistente da obra — usada pela equipe no relatório e
/// pelo cliente na área dele.
///
/// Em [modoCliente] a mesma IA responde só o que é de acompanhamento:
/// andamento, fases, materiais e previsão. Dinheiro fica fora, e não é só
/// a resposta que muda — quem monta os [dados] do cliente nem carrega os
/// lançamentos.
class ChatObra extends StatefulWidget {
  final DadosObraChat dados;
  final bool modoCliente;

  /// `dono`, `mestre` ou `cliente`: vai para a IA do servidor, que responde
  /// conforme o perfil. Sem ele: cliente no [modoCliente], senão dono.
  final String? perfil;

  /// A IA do servidor, que responde toda pergunta quando está ligada
  /// (analisa a obra, faz relatório, propõe cronograma). Sem endereço no
  /// build (IA_URL), fica desligada e o chat é só regras, offline. Se ela
  /// não responder (sem internet, servidor fora), as regras respondem.
  final AssistenteIaServidor? ia;

  /// Grava uma fase do cronograma (os testes trocam). Sem ele, usa o
  /// FirestoreService da árvore.
  final Future<void> Function(CronogramaFaseModel fase)? salvarFase;

  const ChatObra({
    super.key,
    required this.dados,
    this.modoCliente = false,
    this.perfil,
    this.ia,
    this.salvarFase,
  });

  @override
  State<ChatObra> createState() => _ChatObraState();
}

class _ChatObraState extends State<ChatObra>
    with AutomaticKeepAliveClientMixin {
  final _campoCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final _voz = VozService();
  late final AssistenteIaServidor _ia = widget.ia ?? AssistenteIaServidor();
  bool _ouvindoVoz = false;

  /// Propostas de cronograma já aplicadas e a que está sendo gravada.
  final _aplicadas = <MensagemChat>{};
  MensagemChat? _aplicando;

  bool get _podeAplicar => !widget.modoCliente && (widget.perfil ?? 'dono') != 'cliente';

  late final List<MensagemChat> _mensagens = [
    MensagemChat(
      _ia.ligado
          ? (widget.modoCliente
              ? 'Olá! Sou o assistente da ${widget.dados.obra.nome}. Pergunte '
                  'o que quiser sobre o andamento: em que fase está, o que '
                  'foi feito, o que vem agora e quando fica pronta. Também '
                  'faço um relatório da obra para você. 👷'
              : 'Oi! Sou o assistente da ${widget.dados.obra.nome}. Analiso '
                  'a obra com os dados reais: digo o que está atrasado, o que '
                  'vai faltar e os próximos passos, faço relatório completo e '
                  'monto um cronograma sob medida, que você aplica com um '
                  'toque. Pode perguntar do seu jeito. 👷')
          : (widget.modoCliente
              ? 'Olá! Sou o assistente da ${widget.dados.obra.nome}. Pergunte '
                  'à vontade sobre o andamento: em que fase está, o que foi '
                  'feito no canteiro, quais materiais estão sendo usados e '
                  'quando deve ficar pronto. 👷'
              : 'Oi! Sou o assistente da ${widget.dados.obra.nome}. Pode '
                  'perguntar do seu jeito — "como está a obra?", "quando acaba '
                  'o cimento?", "quanto gastei essa semana?" — que eu respondo '
                  'com os dados reais, sem internet. Erro de digitação não me '
                  'assusta. 👷'),
      deUsuario: false,
      sugestoes: _ia.ligado
          ? (widget.modoCliente ? _sugestoesIaCliente : _sugestoesIa)
          : (widget.modoCliente
              ? PerguntasObraService.sugestoesCliente
              : PerguntasObraService.sugestoesIniciais),
    ),
  ];

  static const _sugestoesIa = [
    'Quais os próximos passos?',
    'Faz um relatório completo da obra',
    'Monta um cronograma para terminar no prazo',
    'Vai estourar o orçamento?',
  ];
  static const _sugestoesIaCliente = [
    'Como está a obra?',
    'Quando fica pronta?',
    'Faz um relatório da obra para mim',
  ];

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    // Saiu da tela falando: o microfone não fica aberto.
    if (_ouvindoVoz) unawaited(_voz.cancelar());
    _campoCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _enviar(String texto) {
    final pergunta = texto.trim();
    if (pergunta.isEmpty) return;
    final historico = [
      for (final m in _mensagens.skip(1).where((m) => !m.pensando).toList().reversed.take(6).toList().reversed)
        {'role': m.deUsuario ? 'user' : 'assistant', 'content': m.texto},
    ];
    if (!_ia.ligado) {
      final resposta = _dasRegras(pergunta);
      setState(() {
        _mensagens.add(MensagemChat(pergunta, deUsuario: true));
        _mensagens.add(MensagemChat(resposta.texto, deUsuario: false, sugestoes: resposta.sugestoes));
        _campoCtrl.clear();
      });
      _rolarParaOFim();
      return;
    }
    final pensando = MensagemChat(
        widget.modoCliente ? 'Olhando a obra…' : 'Analisando a obra…',
        deUsuario: false,
        pensando: true);
    setState(() {
      _mensagens.add(MensagemChat(pergunta, deUsuario: true));
      _mensagens.add(pensando);
      _campoCtrl.clear();
    });
    unawaited(_perguntarIa(pergunta, pensando, historico));
    _rolarParaOFim();
  }

  RespostaObra _dasRegras(String pergunta) =>
      PerguntasObraService.responder(pergunta, widget.dados, modoCliente: widget.modoCliente);

  /// A IA do servidor responde com o resumo da obra. Se ela falhar (sem
  /// internet, servidor fora), as regras do aparelho respondem.
  Future<void> _perguntarIa(
      String pergunta, MensagemChat pensando, List<Map<String, String>> historico) async {
    final ia = await _ia.perguntar(
      pergunta: pergunta,
      perfil: widget.perfil ?? (widget.modoCliente ? 'cliente' : 'dono'),
      obra: resumoObraParaIa(widget.dados, modoCliente: widget.modoCliente),
      historico: historico,
    );
    final indice = _mensagens.indexOf(pensando);
    if (!mounted || indice < 0) return;
    final regras = ia == null ? _dasRegras(pergunta) : null;
    setState(() {
      _mensagens[indice] = ia != null
          ? MensagemChat(ia.texto,
              deUsuario: false, cronograma: _podeAplicar ? ia.cronograma : null)
          : MensagemChat(regras!.texto, deUsuario: false, sugestoes: regras.sugestoes);
    });
    _rolarParaOFim();
  }

  /// Aplica a proposta de cronograma da IA, depois de a pessoa confirmar.
  Future<void> _aplicarCronograma(MensagemChat msg) async {
    final proposta = msg.cronograma;
    if (proposta == null || _aplicando != null) return;
    final obra = widget.dados.obra;
    final plano = planoCronograma(proposta, widget.dados.cronograma, obra.id);
    if (plano.vazio) {
      mostrarAviso(context, 'O cronograma já está assim.');
      setState(() => _aplicadas.add(msg));
      return;
    }
    final partes = [
      if (plano.atualizadas > 0) '${plano.atualizadas} ${plano.atualizadas == 1 ? 'fase muda' : 'fases mudam'} de data',
      if (plano.novas > 0) '${plano.novas} ${plano.novas == 1 ? 'fase nova entra' : 'fases novas entram'}',
    ];
    final termino = proposta.termino;
    final aviso = termino.isAfter(obra.previsaoTermino)
        ? '\n\nAtenção: a proposta termina em ${Formatters.data(termino)}, depois do término '
            'previsto da obra (${Formatters.data(obra.previsaoTermino)}).'
        : '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Aplicar no cronograma?'),
        content: Text('${partes.isEmpty ? 'A ordem das fases muda' : partes.join(' e ')}. '
            'O andamento (%) de cada fase continua o mesmo e nenhuma fase é '
            'apagada.$aviso'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Aplicar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final salvar = widget.salvarFase ?? context.read<FirestoreService>().salvarFase;
    setState(() => _aplicando = msg);
    try {
      for (final f in plano.gravar) {
        await salvar(f);
      }
      if (!mounted) return;
      unawaited(Tato.confirmar());
      setState(() => _aplicadas.add(msg));
      mostrarAviso(context, 'Cronograma atualizado.');
    } catch (_) {
      if (!mounted) return;
      unawaited(Tato.erro());
      mostrarAviso(context, 'Não deu para gravar o cronograma agora. Tente de novo.');
    } finally {
      if (mounted) setState(() => _aplicando = null);
    }
  }

  void _rolarParaOFim() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  /// Pergunta por voz, no aparelho. [online] só quando o usuário escolheu
  /// o reconhecimento do Google depois de ver que falta o pacote offline.
  Future<void> _falar({bool online = false}) async {
    if (_ouvindoVoz) {
      await _voz.parar();
      setState(() => _ouvindoVoz = false);
      return;
    }
    final ok = await _voz.inicializar();
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Microfone indisponível — verifique a permissão.')));
      return;
    }
    setState(() => _ouvindoVoz = true);
    await _voz.ouvir(
      (texto, finalizou) {
        if (!mounted) return;
        setState(() {
          _campoCtrl.text = texto;
          if (finalizou) _ouvindoVoz = false;
        });
      },
      online: online,
      // Sem estes dois, um erro do reconhecedor deixava o botão em
      // "ouvindo" para sempre.
      onErro: (erro) {
        if (!mounted) return;
        unawaited(Tato.erro());
        mostrarAviso(
          context,
          erro.mensagem,
          rotuloAcao: 'Usar online do Google',
          aoDesfazer: erro.ofereceOnline ? () => _falar(online: true) : null,
        );
      },
      onFim: () {
        if (mounted) setState(() => _ouvindoVoz = false);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final c = context.cores;
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            controller: _scrollCtrl,
            padding: const EdgeInsets.fromLTRB(
                Espaco.margem, Espaco.e16, Espaco.margem, Espaco.e8),
            itemCount: _mensagens.length,
            itemBuilder: (_, i) {
              final msg = _mensagens[i];
              return _Bolha(
                msg: msg,
                mostrarSugestoes: i == _mensagens.length - 1,
                onSugestao: _enviar,
                aplicada: _aplicadas.contains(msg),
                aplicando: identical(_aplicando, msg),
                onAplicar: msg.cronograma != null && _podeAplicar
                    ? () => unawaited(_aplicarCronograma(msg))
                    : null,
              )
                  .animate()
                  .fadeIn(duration: context.duracao(Movimento.medio))
                  .slideY(
                      begin: 0.08,
                      end: 0,
                      duration: context.duracao(Movimento.medio));
            },
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: c.papel,
            border: Border(top: BorderSide(color: c.grade, width: Traco.fino)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  Espaco.e12, Espaco.e8, Espaco.e12, Espaco.e8),
              child: Row(
                children: [
                  BotaoIcone(
                    icone: _ouvindoVoz ? Icons.stop : Icons.mic_none,
                    rotulo: _ouvindoVoz ? 'Parar' : 'Perguntar por voz',
                    tamanho: Alvo.opcao,
                    estilo: _ouvindoVoz
                        ? EstiloBotaoIcone.marca
                        : EstiloBotaoIcone.contorno,
                    aoTocar: _falar,
                  ),
                  const SizedBox(width: Espaco.e8),
                  Expanded(
                    child: TextField(
                      controller: _campoCtrl,
                      textInputAction: TextInputAction.send,
                      textCapitalization: TextCapitalization.sentences,
                      onSubmitted: _enviar,
                      decoration: InputDecoration(
                        hintText:
                            _ouvindoVoz ? 'Ouvindo…' : 'Pergunte sobre a obra…',
                      ),
                    ),
                  ),
                  const SizedBox(width: Espaco.e8),
                  BotaoIcone(
                    icone: Icons.send,
                    rotulo: 'Enviar',
                    tamanho: Alvo.opcao,
                    estilo: EstiloBotaoIcone.principal,
                    aoTocar: () => _enviar(_campoCtrl.text),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class MensagemChat {
  final String texto;
  final bool deUsuario;
  final List<String> sugestoes;

  /// Cronograma proposto pela IA nesta resposta (mostra o botão Aplicar).
  final PropostaCronograma? cronograma;

  /// Aviso de "pensando" enquanto a IA responde (não vai no histórico).
  final bool pensando;

  const MensagemChat(this.texto,
      {required this.deUsuario, this.sugestoes = const [], this.cronograma, this.pensando = false});
}

class _Bolha extends StatelessWidget {
  final MensagemChat msg;
  final bool mostrarSugestoes;
  final void Function(String) onSugestao;
  final VoidCallback? onAplicar;
  final bool aplicada;
  final bool aplicando;

  const _Bolha({
    required this.msg,
    required this.mostrarSugestoes,
    required this.onSugestao,
    this.onAplicar,
    this.aplicada = false,
    this.aplicando = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.cores;
    final bolha = Container(
      constraints:
          BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
      padding: const EdgeInsets.symmetric(
          horizontal: Espaco.e12, vertical: Espaco.e8 + 2),
      decoration: BoxDecoration(
        color: msg.deUsuario ? c.grafite : c.folha,
        border: msg.deUsuario
            ? null
            : Border.all(color: c.traco, width: Traco.fino),
        borderRadius: Raio.cantoPequeno,
      ),
      child: msg.deUsuario
          ? Text(
              msg.texto,
              style: Tipografia.corpo.copyWith(color: c.sobreGrafite, height: 1.4),
            )
          : msg.pensando
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: c.marca),
                    ),
                    const SizedBox(width: Espaco.e8),
                    Flexible(
                      child: Text(msg.texto,
                          style: Tipografia.corpo.copyWith(color: c.grafite2, height: 1.4)),
                    ),
                  ],
                )
              : TextoFormatado(
                  msg.texto,
                  estilo: Tipografia.corpo.copyWith(color: c.grafite, height: 1.4),
                ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: Espaco.e12),
      child: Column(
        crossAxisAlignment:
            msg.deUsuario ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment:
                msg.deUsuario ? MainAxisAlignment.end : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!msg.deUsuario) ...[
                ExcludeSemantics(
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration:
                        BoxDecoration(color: c.marca, shape: BoxShape.circle),
                    child: Icon(Icons.engineering_outlined,
                        size: 20, color: c.sobreMarca),
                  ),
                ),
                const SizedBox(width: Espaco.e8),
              ],
              Flexible(child: bolha),
            ],
          ),
          if (msg.cronograma != null && onAplicar != null)
            Padding(
              padding: const EdgeInsets.only(top: Espaco.e8, left: 40),
              child: _PropostaCronograma(
                proposta: msg.cronograma!,
                aplicada: aplicada,
                aplicando: aplicando,
                onAplicar: onAplicar!,
              ),
            ),
          if (mostrarSugestoes && msg.sugestoes.isNotEmpty)
            Padding(
              padding:
                  EdgeInsets.only(top: Espaco.e8, left: msg.deUsuario ? 0 : 40),
              child: Wrap(
                spacing: Espaco.e8,
                runSpacing: Espaco.e8,
                children: [
                  for (final s in msg.sugestoes)
                    ActionChip(
                      label: Text(s,
                          style: Tipografia.apoio.copyWith(color: c.grafite)),
                      avatar: Icon(Icons.bolt, size: 18, color: c.marcaTexto),
                      onPressed: () => onSugestao(s),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// As fases que a IA propôs, com as datas, e o botão para aplicar.
class _PropostaCronograma extends StatelessWidget {
  final PropostaCronograma proposta;
  final bool aplicada;
  final bool aplicando;
  final VoidCallback onAplicar;

  const _PropostaCronograma({
    required this.proposta,
    required this.aplicada,
    required this.aplicando,
    required this.onAplicar,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.cores;
    return Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
      padding: const EdgeInsets.all(Espaco.e12),
      decoration: BoxDecoration(
        color: c.papel,
        border: Border.all(color: c.traco, width: Traco.fino),
        borderRadius: Raio.cantoPequeno,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Cronograma proposto',
              style: Tipografia.apoio.copyWith(color: c.grafite, fontWeight: FontWeight.w700)),
          const SizedBox(height: Espaco.e8),
          for (final f in proposta.fases)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                      child: Text(f.nome, style: Tipografia.apoio.copyWith(color: c.grafite))),
                  const SizedBox(width: Espaco.e8),
                  Text('${Formatters.dataCurta(f.inicio)} a ${Formatters.dataCurta(f.fim)}',
                      style: Tipografia.apoio.copyWith(color: c.grafite2)),
                ],
              ),
            ),
          const SizedBox(height: Espaco.e8),
          BotaoContorno(
            rotulo: aplicada ? 'Aplicado no cronograma' : 'Aplicar no cronograma',
            icone: aplicada ? Icons.check : Icons.event_available_outlined,
            expandir: true,
            carregando: aplicando,
            aoTocar: aplicada || aplicando ? null : onAplicar,
          ),
        ],
      ),
    );
  }
}
