import 'package:flutter/material.dart';

/// Mostra o texto da IA com a formatação simples que ela usa: títulos
/// (`#`, `##`), **negrito**, listas com `-`, `*` ou `•`, listas numeradas e
/// linha divisória (`---`). Sem pacote de markdown: só o que o chat precisa.
class TextoFormatado extends StatelessWidget {
  final String texto;
  final TextStyle estilo;

  const TextoFormatado(this.texto, {super.key, required this.estilo});

  @override
  Widget build(BuildContext context) {
    final linhas = texto.replaceAll('\r', '').split('\n');
    final filhos = <Widget>[];
    var vazia = false;
    for (final bruta in linhas) {
      final l = bruta.trimRight();
      if (l.trim().isEmpty) {
        if (filhos.isNotEmpty && !vazia) filhos.add(const SizedBox(height: 6));
        vazia = true;
        continue;
      }
      vazia = false;
      final t = l.trimLeft();
      final titulo = RegExp(r'^(#{1,4})\s+(.*)$').firstMatch(t);
      final item = RegExp(r'^[-*•]\s+(.*)$').firstMatch(t);
      final numero = RegExp(r'^(\d{1,2})[.)]\s+(.*)$').firstMatch(t);
      if (RegExp(r'^(-{3,}|\*{3,}|_{3,})$').hasMatch(t)) {
        filhos.add(Divider(height: 12, color: estilo.color?.withValues(alpha: 0.3)));
      } else if (titulo != null) {
        final nivel = titulo.group(1)!.length;
        filhos.add(Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 2),
          child: _linha(titulo.group(2)!.replaceAll('**', ''),
              estilo.copyWith(fontWeight: FontWeight.w700, fontSize: (estilo.fontSize ?? 15) + (nivel == 1 ? 2 : 1))),
        ));
      } else if (item != null || numero != null) {
        final marcador = item != null ? '•' : '${numero!.group(1)}.';
        final corpo = item != null ? item.group(1)! : numero!.group(2)!;
        final recuo = (l.length - t.length).clamp(0, 8) * 4.0;
        filhos.add(Padding(
          padding: EdgeInsets.only(left: recuo, top: 1, bottom: 1),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: item != null ? 14 : 20, child: Text(marcador, style: estilo)),
              Expanded(child: _linha(corpo, estilo)),
            ],
          ),
        ));
      } else {
        filhos.add(_linha(t, estilo));
      }
    }
    if (filhos.length == 1) return filhos.single;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: filhos);
  }

  /// Uma linha com trechos em **negrito**. Sem negrito, é um Text comum.
  static Widget _linha(String s, TextStyle estilo) {
    if (!s.contains('**')) return Text(s, style: estilo);
    final partes = s.split('**');
    // Número ímpar de ** (negrito aberto e não fechado): mostra como veio.
    if (partes.length.isEven) return Text(s.replaceAll('**', ''), style: estilo);
    return Text.rich(TextSpan(style: estilo, children: [
      for (var i = 0; i < partes.length; i++)
        if (partes[i].isNotEmpty)
          TextSpan(text: partes[i], style: i.isOdd ? const TextStyle(fontWeight: FontWeight.w700) : null),
    ]));
  }
}
