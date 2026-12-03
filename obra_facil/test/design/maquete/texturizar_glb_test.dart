// Texturas dos materiais da maquete (lib/design/maquete/gerador/texturas.dart
// e texturizar_glb.dart).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:obra_facil/design/maquete/gerador/gerador_maquete.dart';
import 'package:obra_facil/design/maquete/gerador/glb.dart';
import 'package:obra_facil/design/maquete/gerador/texturas.dart';
import 'package:obra_facil/design/maquete/gerador/texturizar_glb.dart';
import 'package:obra_facil/models/planta_obra.dart';

/// JSON e bloco binário de um glb, conferindo os tamanhos declarados.
(Map<String, dynamic>, Uint8List) _abrir(Uint8List glb) {
  final d = ByteData.sublistView(glb);
  expect(d.getUint32(0, Endian.little), 0x46546C67, reason: 'assinatura glTF');
  expect(d.getUint32(8, Endian.little), glb.length, reason: 'tamanho total');
  final tamJson = d.getUint32(12, Endian.little);
  expect(tamJson % 4, 0);
  final json = jsonDecode(utf8.decode(glb.sublist(20, 20 + tamJson))) as Map<String, dynamic>;
  final tamBin = d.getUint32(20 + tamJson, Endian.little);
  expect(d.getUint32(24 + tamJson, Endian.little), 0x004E4942, reason: 'bloco BIN');
  expect(28 + tamJson + tamBin, glb.length);
  final bin = glb.sublist(28 + tamJson, 28 + tamJson + tamBin);
  expect((json['buffers'] as List).single['byteLength'], tamBin);
  return (json, bin);
}

/// Confere um glb com textura: toda primitiva de material do catálogo tem
/// TEXCOORD_0 do mesmo tamanho da posição, o material liga cor e relevo, as
/// imagens são PNG e as vistas cabem no buffer.
void _confereTexturizado(Uint8List glb) {
  final (json, bin) = _abrir(glb);
  final materiais = (json['materials'] as List).cast<Map<String, dynamic>>();
  final accessors = (json['accessors'] as List).cast<Map<String, dynamic>>();
  final views = (json['bufferViews'] as List).cast<Map<String, dynamic>>();
  for (final v in views) {
    expect(((v['byteOffset'] as int?) ?? 0) + (v['byteLength'] as int), lessThanOrEqualTo(bin.length));
  }
  var comTextura = 0;
  for (final mesh in (json['meshes'] as List).cast<Map<String, dynamic>>()) {
    for (final p in (mesh['primitives'] as List).cast<Map<String, dynamic>>()) {
      final m = materiais[p['material'] as int];
      final atributos = p['attributes'] as Map<String, dynamic>;
      if (!CatalogoTexturas.usos.containsKey(m['name'])) {
        expect(atributos.containsKey('TEXCOORD_0'), isFalse, reason: '${m['name']}');
        continue;
      }
      comTextura++;
      final uv = accessors[atributos['TEXCOORD_0'] as int];
      expect(uv['type'], 'VEC2');
      expect(uv['componentType'], 5126);
      expect(uv['count'], accessors[atributos['POSITION'] as int]['count']);
    }
  }
  expect(comTextura, greaterThan(0));
  final texturas = (json['textures'] as List).cast<Map<String, dynamic>>();
  final imagens = (json['images'] as List).cast<Map<String, dynamic>>();
  for (final m in materiais) {
    final pbr = m['pbrMetallicRoughness'] as Map<String, dynamic>;
    final uso = CatalogoTexturas.usos[m['name']];
    if (uso == null) {
      expect(pbr.containsKey('baseColorTexture'), isFalse, reason: '${m['name']}');
      expect(m.containsKey('normalTexture'), isFalse, reason: '${m['name']}');
      continue;
    }
    if (!pbr.containsKey('baseColorTexture')) continue; // material sem peça
    expect((m['normalTexture'] as Map)['scale'], uso.relevo);
    for (final t in [pbr['baseColorTexture'], m['normalTexture']]) {
      final imagem = imagens[texturas[(t as Map)['index'] as int]['source'] as int];
      expect(imagem['mimeType'], 'image/png');
      final v = views[imagem['bufferView'] as int];
      final o = (v['byteOffset'] as int?) ?? 0;
      expect(bin.sublist(o, o + 8), [137, 80, 78, 71, 13, 10, 26, 10]);
    }
    final cor = (pbr['baseColorFactor'] as List).cast<num>();
    expect(cor.every((c) => c >= 0 && c <= 1), isTrue, reason: '${m['name']} $cor');
  }
}

void main() {
  test('projeção em caixa: chão usa (x, z), paredes usam a altura em v', () {
    expect(projetar(2, 0, 4, 0, 1, 0, 2), (1.0, 2.0));
    expect(projetar(2, 3, 4, 1, 0, 0, 1), (4.0, -3.0));
    expect(projetar(2, 3, 4, 0, 0, -1, 1), (2.0, -3.0));
  });

  test('cada textura tem 256 px, repete sem emenda e escurece pouco', () {
    for (final nome in Texturas.nomes) {
      final t = Texturas.de(nome);
      expect(t.mediaLinear, inInclusiveRange(0.4, 1.0), reason: nome);
      for (final png in [t.detalhePng, t.relevoPng]) {
        final imagem = img.decodePng(png)!;
        expect((imagem.width, imagem.height), (Texturas.lado, Texturas.lado));
        // A diferença entre a última coluna e a primeira (a emenda) não é
        // maior que a maior diferença entre colunas vizinhas dentro da imagem
        // (onde pode haver rejunte, junta de tábua etc.).
        double diferenca(int a, int b, {bool linhas = false}) {
          var soma = 0.0;
          for (var i = 0; i < Texturas.lado; i++) {
            final p = linhas ? imagem.getPixel(i, a) : imagem.getPixel(a, i);
            final q = linhas ? imagem.getPixel(i, b) : imagem.getPixel(b, i);
            soma += (p.r - q.r).abs() + (p.g - q.g).abs() + (p.b - q.b).abs();
          }
          return soma / Texturas.lado;
        }

        for (final linhas in [false, true]) {
          var maior = 0.0;
          for (var c = 0; c < Texturas.lado - 1; c++) {
            final d = diferenca(c, c + 1, linhas: linhas);
            if (d > maior) maior = d;
          }
          expect(diferenca(Texturas.lado - 1, 0, linhas: linhas), lessThanOrEqualTo(maior * 1.1 + 2),
              reason: '$nome (${linhas ? 'linhas' : 'colunas'})');
        }
      }
    }
  });

  test('as texturas dos assets são as que o código gera', () {
    final medias = jsonDecode(File('${Texturas.pasta}/texturas.json').readAsStringSync()) as Map<String, dynamic>;
    expect(medias.keys.toSet(), Texturas.nomes.toSet());
    for (final nome in Texturas.nomes) {
      final t = Texturas.de(nome);
      const aviso = 'rode dart tool/texturizar_maquete.dart';
      expect((medias[nome] as num).toDouble(), closeTo(t.mediaLinear, 1e-4), reason: '$nome: $aviso');
      for (final (sufixo, png) in [('cor', t.detalhePng), ('relevo', t.relevoPng)]) {
        final a = img.decodePng(File('${Texturas.pasta}/${nome}_$sufixo.png').readAsBytesSync())!.getBytes();
        final b = img.decodePng(png)!.getBytes();
        expect(a.length, b.length, reason: '$nome $sufixo: $aviso');
        // Até 1 de diferença: seno e potência podem arredondar diferente em
        // outra máquina.
        var maior = 0;
        for (var i = 0; i < a.length; i++) {
          final d = (a[i] - b[i]).abs();
          if (d > maior) maior = d;
        }
        expect(maior, lessThanOrEqualTo(1), reason: '$nome $sufixo: $aviso');
      }
    }
  });

  test('maquete gerada da planta sai com textura, e texturizar de novo não muda nada', () {
    final planta = PlantaObra.fromMap(
        jsonDecode(File('assets/plantas/casa_7x20.json').readAsStringSync()) as Map<String, dynamic>);
    final m = GeradorMaquete.gerar(planta, interior: true);
    final cru = escreverGlb(m.modelo);
    final glb = texturizarGlb(cru);
    expect(glb.length, greaterThan(cru.length));
    _confereTexturizado(glb);
    expect(identical(texturizarGlb(glb), glb), isTrue);
    // Os nós (e o que o plano mexe por nome) são os mesmos.
    final (antes, _) = _abrir(cru);
    final (depois, _) = _abrir(glb);
    expect(depois['nodes'], antes['nodes']);
  });

  test('o maquete.glb do app já está com as texturas', () {
    final glb = File('assets/3d/maquete.glb').readAsBytesSync();
    expect(identical(texturizarGlb(glb), glb), isTrue,
        reason: 'rode dart tool/texturizar_maquete.dart depois de regenerar o glb');
    _confereTexturizado(glb);
  });
}
