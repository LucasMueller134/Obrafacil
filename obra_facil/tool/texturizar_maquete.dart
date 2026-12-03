// Põe as texturas no maquete.glb padrão (o mesmo que o app faz com a
// maquete gerada da planta) e grava as texturas prontas em
// assets/3d/texturas/ (o app lê de lá em vez de gerar no aparelho).
// Rodar de novo depois de regenerar o glb no Blender (ferramentas/maquete_3d)
// ou de mudar lib/design/maquete/gerador/texturas.dart:
//
//   dart tool/texturizar_maquete.dart
//
// Só usa bibliotecas do Dart (não precisa de Flutter nem de pub get). Se o glb
// já tiver as texturas, ele não muda. Por isso importa o lib/ por caminho.

// ignore_for_file: avoid_relative_lib_imports

import 'dart:convert';
import 'dart:io';

import '../lib/design/maquete/gerador/texturas.dart';
import '../lib/design/maquete/gerador/texturizar_glb.dart';

void main(List<String> args) {
  final pasta = Directory(Texturas.pasta)..createSync(recursive: true);
  final medias = <String, double>{};
  for (final nome in Texturas.nomes) {
    final t = Texturas.de(nome);
    File('${pasta.path}/${nome}_cor.png').writeAsBytesSync(t.detalhePng);
    File('${pasta.path}/${nome}_relevo.png').writeAsBytesSync(t.relevoPng);
    medias[nome] = double.parse(t.mediaLinear.toStringAsFixed(6));
  }
  File('${pasta.path}/texturas.json')
      .writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(medias)}\n');
  stdout.writeln('${pasta.path}: ${medias.length} texturas');

  final arquivo = File('assets/3d/maquete.glb');
  final antes = arquivo.readAsBytesSync();
  final depois = texturizarGlb(antes);
  if (identical(antes, depois)) {
    stdout.writeln('${arquivo.path}: já tem as texturas, nada a fazer');
    return;
  }
  arquivo.writeAsBytesSync(depois);
  stdout.writeln('${arquivo.path}: ${antes.length} -> ${depois.length} bytes');
}
