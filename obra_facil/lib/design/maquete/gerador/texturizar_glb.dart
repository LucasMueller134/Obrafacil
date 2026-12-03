// Põe textura nos materiais de construção de um glb: serve para a maquete
// gerada da planta e para o `maquete.glb` padrão (ferramenta em
// tool/texturizar_maquete.dart).
//
// Para cada primitiva cujo material está no [CatalogoTexturas]:
// - calcula as coordenadas de textura (TEXCOORD_0) por projeção em caixa: a
//   face que olha para cima ou para baixo usa (x, z); a que olha para os
//   lados usa (z, y) ou (x, y). Assim 1 m de parede tem o mesmo tamanho de
//   textura em qualquer lugar, sem precisar desembrulhar nada;
// - liga a textura de detalhe (baseColorTexture) e a de relevo
//   (normalTexture). O flutter_scene monta a base tangente pelas derivadas
//   na tela, então não precisa de TANGENT.
//
// O resto do arquivo (nós, nomes, extras, materiais de tema) fica igual.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'texturas.dart';

/// Devolve o glb com as texturas. Se já tiver (ou não houver material do
/// catálogo), devolve os mesmos bytes.
Uint8List texturizarGlb(Uint8List glb) {
  final dados = ByteData.sublistView(glb);
  if (glb.length < 20 || dados.getUint32(0, Endian.little) != 0x46546C67) {
    throw const FormatException('não é um glb');
  }
  final tamJson = dados.getUint32(12, Endian.little);
  if (dados.getUint32(16, Endian.little) != 0x4E4F534A) {
    throw const FormatException('glb sem o bloco JSON');
  }
  final json = jsonDecode(utf8.decode(glb.sublist(20, 20 + tamJson))) as Map<String, dynamic>;
  var bin = Uint8List(0);
  final inicioBin = 20 + tamJson;
  if (inicioBin + 8 <= glb.length && dados.getUint32(inicioBin + 4, Endian.little) == 0x004E4942) {
    final tamBin = dados.getUint32(inicioBin, Endian.little);
    bin = glb.sublist(inicioBin + 8, inicioBin + 8 + tamBin);
  }

  final asset = (json['asset'] as Map<String, dynamic>?) ?? {};
  final extrasAsset = asset['extras'];
  if (extrasAsset is Map && extrasAsset['texturas'] != null) return glb;

  final materiais = ((json['materials'] as List?) ?? const []).cast<Map<String, dynamic>>();
  // Índice do material -> uso de textura.
  final usos = <int, UsoDeTextura>{};
  for (final (i, m) in materiais.indexed) {
    final uso = CatalogoTexturas.usos[m['name']];
    final pbr = m['pbrMetallicRoughness'] as Map<String, dynamic>?;
    if (uso == null || (pbr != null && pbr['baseColorTexture'] != null)) continue;
    if (m['extensions'] is Map && (m['extensions'] as Map).containsKey('KHR_materials_unlit')) continue;
    usos[i] = uso;
  }
  final meshes = ((json['meshes'] as List?) ?? const []).cast<Map<String, dynamic>>();
  final usados = <int>{
    for (final mesh in meshes)
      for (final p in (mesh['primitives'] as List).cast<Map<String, dynamic>>())
        if (usos.containsKey(p['material']) && !(p['attributes'] as Map).containsKey('TEXCOORD_0'))
          p['material'] as int,
  };
  if (usados.isEmpty) return glb;

  final saida = BytesBuilder(copy: false)..add(bin);
  final accessors = ((json['accessors'] as List?) ?? []).cast<Map<String, dynamic>>();
  final bufferViews = ((json['bufferViews'] as List?) ?? []).cast<Map<String, dynamic>>();
  json['accessors'] = accessors;
  json['bufferViews'] = bufferViews;
  final binDados = ByteData.sublistView(bin);

  void alinhar() {
    final falta = (4 - saida.length % 4) % 4;
    if (falta > 0) saida.add(Uint8List(falta));
  }

  int vista(Uint8List bytes, {int? alvo}) {
    alinhar();
    bufferViews.add({
      'buffer': 0,
      'byteOffset': saida.length,
      'byteLength': bytes.length,
      if (alvo != null) 'target': alvo,
    });
    saida.add(bytes);
    return bufferViews.length - 1;
  }

  /// Lê um acessor VEC3 de float.
  Float32List vec3(int indice) {
    final a = accessors[indice];
    if (a['componentType'] != 5126 || a['type'] != 'VEC3' || a['bufferView'] == null) {
      throw FormatException('acessor $indice não é VEC3 de float');
    }
    final bv = bufferViews[a['bufferView'] as int];
    final passo = (bv['byteStride'] as int?) ?? 12;
    final inicio = ((bv['byteOffset'] as int?) ?? 0) + ((a['byteOffset'] as int?) ?? 0);
    final n = a['count'] as int;
    final v = Float32List(n * 3);
    for (var i = 0; i < n; i++) {
      final o = inicio + i * passo;
      v[i * 3] = binDados.getFloat32(o, Endian.little);
      v[i * 3 + 1] = binDados.getFloat32(o + 4, Endian.little);
      v[i * 3 + 2] = binDados.getFloat32(o + 8, Endian.little);
    }
    return v;
  }

  // Coordenadas por (posição, normal, metros): primitivas que dividem os
  // vértices dividem também as coordenadas.
  final coordenadas = <(int, int, double), int>{};
  int uv(int pos, int nor, double metros) => coordenadas.putIfAbsent((pos, nor, metros), () {
        final p = vec3(pos), n = vec3(nor);
        final total = p.length ~/ 3;
        final c = Float32List(total * 2);
        var minU = double.infinity, minV = double.infinity;
        var maxU = -double.infinity, maxV = -double.infinity;
        for (var i = 0; i < total; i++) {
          final (u, v) = projetar(
            p[i * 3], p[i * 3 + 1], p[i * 3 + 2],
            n[i * 3], n[i * 3 + 1], n[i * 3 + 2],
            metros,
          );
          c[i * 2] = u;
          c[i * 2 + 1] = v;
          minU = math.min(minU, u);
          minV = math.min(minV, v);
          maxU = math.max(maxU, u);
          maxV = math.max(maxV, v);
        }
        final bv = vista(c.buffer.asUint8List(), alvo: 34962);
        accessors.add({
          'bufferView': bv,
          'componentType': 5126,
          'count': total,
          'type': 'VEC2',
          if (total > 0) 'min': [minU, minV],
          if (total > 0) 'max': [maxU, maxV],
        });
        return accessors.length - 1;
      });

  for (final mesh in meshes) {
    for (final p in (mesh['primitives'] as List).cast<Map<String, dynamic>>()) {
      final uso = usos[p['material']];
      final atributos = p['attributes'] as Map<String, dynamic>;
      if (uso == null || atributos.containsKey('TEXCOORD_0')) continue;
      final pos = atributos['POSITION'], nor = atributos['NORMAL'];
      if (pos is! int || nor is! int) continue;
      atributos['TEXCOORD_0'] = uv(pos, nor, uso.metros);
    }
  }

  // Imagens e texturas: uma de detalhe e uma de relevo por textura usada.
  final images = ((json['images'] as List?) ?? []).cast<Map<String, dynamic>>();
  final samplers = ((json['samplers'] as List?) ?? []).cast<Map<String, dynamic>>();
  final textures = ((json['textures'] as List?) ?? []).cast<Map<String, dynamic>>();
  samplers.add({'magFilter': 9729, 'minFilter': 9987, 'wrapS': 10497, 'wrapT': 10497});
  final amostrador = samplers.length - 1;
  final daTextura = <String, (int, int, double)>{};
  (int, int, double) textura(String nome) => daTextura.putIfAbsent(nome, () {
        final t = Texturas.de(nome);
        int imagem(Uint8List png, String sufixo) {
          images.add({'bufferView': vista(png), 'mimeType': 'image/png', 'name': '${nome}_$sufixo'});
          textures.add({'source': images.length - 1, 'sampler': amostrador});
          return textures.length - 1;
        }

        return (imagem(t.detalhePng, 'cor'), imagem(t.relevoPng, 'relevo'), t.mediaLinear);
      });

  for (final i in usados) {
    final uso = usos[i]!;
    final m = materiais[i];
    final (cor, relevo, media) = textura(uso.textura);
    final pbr = (m['pbrMetallicRoughness'] as Map<String, dynamic>?) ?? <String, dynamic>{};
    m['pbrMetallicRoughness'] = pbr;
    final fator = ((pbr['baseColorFactor'] as List?) ?? const [1, 1, 1, 1]).map((e) => (e as num).toDouble()).toList();
    // A textura escurece em média `media`; o fator sobe na mesma proporção
    // (sem passar de 1 em nenhum canal, para não mudar o tom).
    final maior = math.max(fator[0], math.max(fator[1], fator[2]));
    final escala = math.min(1 / media, maior > 0 ? 1 / maior : 1.0);
    pbr['baseColorFactor'] = [fator[0] * escala, fator[1] * escala, fator[2] * escala, fator[3]];
    pbr['baseColorTexture'] = {'index': cor};
    m['normalTexture'] = {'index': relevo, 'scale': uso.relevo};
  }

  json['images'] = images;
  json['samplers'] = samplers;
  json['textures'] = textures;
  json['asset'] = asset
    ..['extras'] = {
      if (extrasAsset is Map) ...extrasAsset,
      'texturas': 1,
    };
  alinhar();
  final novoBin = saida.takeBytes();
  final buffers = ((json['buffers'] as List?) ?? []).cast<Map<String, dynamic>>();
  if (buffers.isEmpty) buffers.add({});
  buffers[0]['byteLength'] = novoBin.length;
  json['buffers'] = buffers;

  final texto = utf8.encode(jsonEncode(json));
  final preenchido = Uint8List((texto.length + 3) & ~3)
    ..fillRange(0, (texto.length + 3) & ~3, 0x20)
    ..setRange(0, texto.length, texto);
  final total = 12 + 8 + preenchido.length + 8 + novoBin.length;
  final cab = ByteData(28)
    ..setUint32(0, 0x46546C67, Endian.little)
    ..setUint32(4, 2, Endian.little)
    ..setUint32(8, total, Endian.little)
    ..setUint32(12, preenchido.length, Endian.little)
    ..setUint32(16, 0x4E4F534A, Endian.little);
  final cabBin = ByteData(8)
    ..setUint32(0, novoBin.length, Endian.little)
    ..setUint32(4, 0x004E4942, Endian.little);
  return (BytesBuilder(copy: false)
        ..add(cab.buffer.asUint8List(0, 20))
        ..add(preenchido)
        ..add(cabBin.buffer.asUint8List())
        ..add(novoBin))
      .takeBytes();
}

/// Coordenada de textura de um vértice pela projeção em caixa, em
/// repetições ([metros] por repetição). O eixo dominante da normal escolhe o
/// plano; nas paredes, v desce com a altura (a imagem fica de pé).
(double, double) projetar(double x, double y, double z, double nx, double ny, double nz, double metros) {
  final ax = nx.abs(), ay = ny.abs(), az = nz.abs();
  if (ay >= ax && ay >= az) return (x / metros, z / metros);
  if (ax >= az) return (z / metros, -y / metros);
  return (x / metros, -y / metros);
}
