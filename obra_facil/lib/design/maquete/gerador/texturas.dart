// Texturas dos materiais da maquete, feitas em código (Dart puro, sem
// imagem no repositório): reboco, concreto, bloco cerâmico, madeira, pisos
// com rejunte, calçada, grama, granito e fibrocimento.
//
// Cada textura tem dois mapas que se repetem sem emenda:
// - o de detalhe (PNG cinza, gravado em RGB para qualquer decodificador
//   ler igual): a variação de tom da superfície. A
//   cor do material continua no `baseColorFactor` (ver [CatalogoTexturas]),
//   então o conjunto mantém as cores ajustadas contra as imagens de reserva;
// - o de relevo (normal map, PNG RGB): poros, grão, juntas, veio da madeira.
//
// Tudo é determinístico (mesma semente, mesmos bytes), para o glb gerado ser
// sempre igual para a mesma planta.

import 'dart:io' show ZLibCodec;
import 'dart:math' as math;
import 'dart:typed_data';

/// Uma textura pronta: os dois PNG e a média do detalhe em luz linear (o
/// fator de cor do material é dividido por ela, para a cor média não mudar).
class TexturaGerada {
  const TexturaGerada(this.nome, this.detalhePng, this.relevoPng, this.mediaLinear);

  final String nome;
  final Uint8List detalhePng;
  final Uint8List relevoPng;
  final double mediaLinear;
}

/// Como um material usa uma textura.
class UsoDeTextura {
  const UsoDeTextura(this.textura, this.metros, {this.relevo = 1.0});

  /// Nome da textura em [Texturas.nomes].
  final String textura;

  /// Quantos metros a textura cobre antes de repetir.
  final double metros;

  /// Força do relevo (normalScale do glTF).
  final double relevo;
}

/// Que material recebe que textura. Os nomes são os dos materiais do
/// `maquete.glb` e do gerador (MateriaisMaquete). Material fora daqui (os de
/// tema, vidro, metal, plástico, luz, móveis lisos) fica como está.
abstract final class CatalogoTexturas {
  static const usos = <String, UsoDeTextura>{
    'concreto': UsoDeTextura('concreto', 1.6, relevo: 0.8),
    'bloco_ceramico': UsoDeTextura('ceramica', 0.8, relevo: 0.9),
    'argamassa': UsoDeTextura('grao', 0.4, relevo: 0.8),
    'reboco': UsoDeTextura('reboco', 1.2, relevo: 0.9),
    'tinta': UsoDeTextura('reboco', 1.2, relevo: 0.35),
    'forro': UsoDeTextura('grao', 0.8, relevo: 0.25),
    'calcada': UsoDeTextura('calcada', 1.0, relevo: 1.0),
    'granito': UsoDeTextura('granito', 0.6, relevo: 0.2),
    'piso_porcelanato': UsoDeTextura('porcelanato', 1.2, relevo: 0.7),
    'piso_ceramica': UsoDeTextura('ceramica_piso', 0.9, relevo: 0.8),
    'azulejo': UsoDeTextura('ceramica_piso', 0.4, relevo: 0.6),
    'piso_garagem': UsoDeTextura('concreto', 2.0, relevo: 0.6),
    'piso_madeira': UsoDeTextura('pranchas', 1.2, relevo: 0.7),
    'grama': UsoDeTextura('grama', 0.8, relevo: 1.0),
    'madeira_pinus': UsoDeTextura('madeira', 0.8, relevo: 0.7),
    'madeira_cumaru': UsoDeTextura('madeira', 0.6, relevo: 0.6),
    'madeira_porta': UsoDeTextura('madeira', 0.6, relevo: 0.5),
    'madeira_clara': UsoDeTextura('madeira', 0.6, relevo: 0.5),
    'fibrocimento': UsoDeTextura('fibrocimento', 1.0, relevo: 0.6),
  };
}

/// As texturas, cada uma gerada só quando pedida e guardada (por isolate).
abstract final class Texturas {
  /// Lado das imagens, em pixels.
  static const int lado = 256;

  /// Onde o app guarda as texturas prontas (tool/texturizar_maquete.dart).
  static const pasta = 'assets/3d/texturas';

  /// Usa texturas já prontas (lidas dos assets) em vez de gerar.
  static void usar(Map<String, TexturaGerada> prontas) => _prontas.addAll(prontas);

  /// Nomes das texturas que existem.
  static Iterable<String> get nomes => _receitas.keys;

  static final Map<String, TexturaGerada> _prontas = {};

  /// A textura [nome] (ver [nomes]).
  static TexturaGerada de(String nome) => _prontas.putIfAbsent(nome, () {
        final fazer = _receitas[nome];
        if (fazer == null) throw ArgumentError.value(nome, 'nome', 'textura desconhecida');
        return _pronta(nome, fazer(lado));
      });

  static final Map<String, _Mapas Function(int)> _receitas = {
    'reboco': _reboco,
    'grao': _grao,
    'concreto': _concreto,
    'ceramica': _ceramica,
    'madeira': _madeira,
    'porcelanato': (n) => _placas(n, porLado: 2, junta: 1.2, marmore: true, semente: 31),
    'ceramica_piso': (n) => _placas(n, porLado: 2, junta: 1.6, marmore: false, semente: 37),
    'calcada': _calcada,
    'pranchas': _pranchas,
    'grama': _grama,
    'granito': _granito,
    'fibrocimento': _fibrocimento,
  };
}

/// Altura (0 a 1) e detalhe de tom (0 a 1, sRGB) de cada pixel, mais a força
/// do relevo em pixels de inclinação por unidade de altura.
class _Mapas {
  _Mapas(this.altura, this.detalhe, this.forca);
  final Float64List altura;
  final Float64List detalhe;
  final double forca;
}

TexturaGerada _pronta(String nome, _Mapas m) {
  final n = Texturas.lado;
  final cinza = Uint8List(n * n * 3);
  var soma = 0.0;
  for (var i = 0; i < n * n; i++) {
    final c = (m.detalhe[i].clamp(0.0, 1.0) * 255).round();
    cinza[i * 3] = cinza[i * 3 + 1] = cinza[i * 3 + 2] = c;
    soma += _linear(c / 255);
  }
  final rgb = Uint8List(n * n * 3);
  for (var y = 0; y < n; y++) {
    for (var x = 0; x < n; x++) {
      double h(int dx, int dy) => m.altura[((y + dy) % n) * n + (x + dx) % n];
      // Sobel, com a borda dando a volta (a textura repete).
      final gx = (h(1, -1) + 2 * h(1, 0) + h(1, 1)) - (h(-1 + n, -1) + 2 * h(-1 + n, 0) + h(-1 + n, 1));
      final gy = (h(-1, 1) + 2 * h(0, 1) + h(1, 1)) - (h(-1, -1 + n) + 2 * h(0, -1 + n) + h(1, -1 + n));
      var nx = -gx / 8 * m.forca;
      var ny = gy / 8 * m.forca;
      var nz = 1.0;
      final l = math.sqrt(nx * nx + ny * ny + nz * nz);
      nx /= l;
      ny /= l;
      nz /= l;
      final i = (y * n + x) * 3;
      rgb[i] = ((nx * 0.5 + 0.5) * 255).round();
      rgb[i + 1] = ((ny * 0.5 + 0.5) * 255).round();
      rgb[i + 2] = ((nz * 0.5 + 0.5) * 255).round();
    }
  }
  return TexturaGerada(nome, png(n, n, cinza, canais: 3), png(n, n, rgb, canais: 3), soma / (n * n));
}

double _linear(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();

// ---------------------------------------------------------------- ruído

/// Ruído de valor que repete: a grade tem [px] x [py] células na textura
/// inteira, então a borda direita casa com a esquerda.
class _Ruido {
  const _Ruido(this.semente);
  final int semente;

  double _h(int x, int y) {
    var k = (x * 73856093) ^ (y * 19349663) ^ (semente * 83492791);
    k = (k ^ (k >> 13)) * 1274126177;
    k = k ^ (k >> 16);
    return (k & 0xFFFF) / 0xFFFF;
  }

  /// Valor em (u, v), com u e v de 0 a 1.
  double valor(double u, double v, int px, [int? py]) {
    final qy = py ?? px;
    final x = u * px, y = v * qy;
    final x0 = x.floor(), y0 = y.floor();
    final fx = _suave(x - x0), fy = _suave(y - y0);
    int wx(int i) => i % px;
    int wy(int i) => i % qy;
    final a = _h(wx(x0), wy(y0)), b = _h(wx(x0 + 1), wy(y0));
    final c = _h(wx(x0), wy(y0 + 1)), d = _h(wx(x0 + 1), wy(y0 + 1));
    return (a + (b - a) * fx) + ((c + (d - c) * fx) - (a + (b - a) * fx)) * fy;
  }

  /// Soma de [oitavas] camadas, cada uma com o dobro de células e metade
  /// da força. Resultado de 0 a 1.
  double fbm(double u, double v, int px, int oitavas, [int? py]) {
    var soma = 0.0, forca = 1.0, total = 0.0;
    var qx = px, qy = py ?? px;
    for (var o = 0; o < oitavas; o++) {
      soma += valor(u, v, qx, qy) * forca;
      total += forca;
      forca *= 0.5;
      qx *= 2;
      qy *= 2;
    }
    return soma / total;
  }

  /// Número de 0 a 1 para uma célula inteira (tom de cada placa ou tábua).
  double celula(int i, int j) => _h(i * 7 + 3, j * 13 + 5);

  static double _suave(double t) => t * t * (3 - 2 * t);
}

_Mapas _cada(int n, double forca, (double, double) Function(double u, double v) f) {
  final altura = Float64List(n * n), detalhe = Float64List(n * n);
  for (var y = 0; y < n; y++) {
    for (var x = 0; x < n; x++) {
      final (h, d) = f((x + 0.5) / n, (y + 0.5) / n);
      altura[y * n + x] = h;
      detalhe[y * n + x] = d;
    }
  }
  return _Mapas(altura, detalhe, forca);
}

// ---------------------------------------------------------------- receitas

/// Reboco desempenado: grão de areia e manchas largas e suaves.
_Mapas _reboco(int n) {
  const r = _Ruido(11);
  return _cada(n, 2.2, (u, v) {
    final grao = r.fbm(u, v, 32, 3);
    final mancha = r.fbm(u, v, 3, 3);
    return (grao * 0.8 + mancha * 0.2, 0.86 + 0.08 * mancha + 0.06 * grao);
  });
}

/// Grão fino (argamassa, forro).
_Mapas _grao(int n) {
  const r = _Ruido(13);
  return _cada(n, 1.6, (u, v) {
    final g = r.fbm(u, v, 48, 3);
    return (g, 0.88 + 0.12 * g);
  });
}

/// Concreto: manchas da forma, poros (bolhas de ar) e grão.
_Mapas _concreto(int n) {
  const r = _Ruido(17);
  return _cada(n, 2.6, (u, v) {
    final mancha = r.fbm(u, v, 4, 4);
    final grao = r.fbm(u, v, 64, 2);
    final p = r.valor(u, v, 96);
    final poro = p > 0.9 ? (p - 0.9) * 10 : 0.0;
    return (
      0.55 * grao + 0.45 * mancha - 0.8 * poro,
      0.8 + 0.16 * mancha + 0.04 * grao - 0.25 * poro,
    );
  });
}

/// Face do bloco cerâmico: barro com grão e pintas escuras de queima.
_Mapas _ceramica(int n) {
  const r = _Ruido(19);
  return _cada(n, 2.0, (u, v) {
    final grao = r.fbm(u, v, 24, 3);
    final queima = r.fbm(u, v, 4, 3);
    final p = r.valor(u, v, 80);
    final pinta = p > 0.88 ? (p - 0.88) * 8 : 0.0;
    return (grao - 0.3 * pinta, 0.8 + 0.14 * queima + 0.06 * grao - 0.15 * pinta);
  });
}

/// Madeira: veio ao longo de v (na parede e na porta, de pé), com anéis.
_Mapas _madeira(int n) {
  const r = _Ruido(23);
  return _cada(n, 1.8, (u, v) {
    final veio = r.fbm(u, v, 48, 3, 2);
    final fibra = r.fbm(u, v, 128, 2, 4);
    final torcao = r.fbm(u, v, 2, 2);
    final anel = math.pow(0.5 + 0.5 * math.sin(2 * math.pi * (u * 7 + 0.35 * torcao)), 3).toDouble();
    return (0.5 * veio + 0.3 * fibra + 0.2 * anel, 0.8 + 0.1 * veio + 0.04 * fibra - 0.12 * anel + 0.06);
  });
}

/// Placas com rejunte: [porLado] x [porLado] placas por textura, junta de
/// [junta] pixels, tom de cada placa um pouco diferente e, no porcelanato,
/// um veio leve de mármore.
_Mapas _placas(int n, {required int porLado, required double junta, required bool marmore, required int semente}) {
  final r = _Ruido(semente);
  return _cada(n, 3.0, (u, v) {
    final pu = u * porLado, pv = v * porLado;
    final i = pu.floor(), j = pv.floor();
    // Distância à junta mais próxima, em pixels.
    final lado = n / porLado;
    final du = math.min(pu - i, i + 1 - pu) * lado;
    final dv = math.min(pv - j, j + 1 - pv) * lado;
    final dj = math.min(du, dv);
    final emJunta = (dj / junta).clamp(0.0, 1.0);
    final tom = (r.celula(i, j) - 0.5) * 0.06;
    final veio = marmore ? (0.5 + 0.5 * math.sin(2 * math.pi * (u * 3 + v * 2 + 2.5 * r.fbm(u, v, 4, 4)))) : 0.0;
    final placa = 0.95 + tom - 0.03 * veio * veio * veio + 0.02 * r.fbm(u, v, 32, 2);
    return (emJunta, 0.62 + (placa - 0.62) * emJunta);
  });
}

/// Calçada de placas de concreto de 50 cm.
_Mapas _calcada(int n) {
  const r = _Ruido(29);
  final placas = _placas(n, porLado: 2, junta: 2.0, marmore: false, semente: 29);
  for (var y = 0; y < n; y++) {
    for (var x = 0; x < n; x++) {
      final i = y * n + x;
      final g = r.fbm((x + 0.5) / n, (y + 0.5) / n, 48, 3);
      placas.altura[i] = placas.altura[i] * 0.8 + g * 0.2 * placas.altura[i];
      placas.detalhe[i] = placas.detalhe[i] * (0.9 + 0.1 * g);
    }
  }
  return placas;
}

/// Piso de tábuas: 8 réguas na textura, cada uma em tábuas de meia textura,
/// desencontradas, com tom próprio e veio ao longo de u.
_Mapas _pranchas(int n) {
  const r = _Ruido(41);
  const reguas = 8;
  return _cada(n, 2.4, (u, v) {
    final fila = (v * reguas).floor();
    final desloca = r.celula(fila, 1);
    final pu = (u + desloca) * 2;
    final tabua = pu.floor();
    final dEmV = math.min(v * reguas - fila, fila + 1 - v * reguas) * n / reguas;
    final dEmU = math.min(pu - tabua, tabua + 1 - pu) * n / 2;
    final junta = (math.min(dEmV, dEmU) / 1.2).clamp(0.0, 1.0);
    final tom = (r.celula(tabua % 2, fila) - 0.5) * 0.14;
    final veio = r.fbm(u, v, 2, 3, 64);
    return (junta * (0.8 + 0.2 * veio), (0.84 + tom + 0.1 * veio) * (0.7 + 0.3 * junta));
  });
}

/// Grama: tufos em vários tamanhos.
_Mapas _grama(int n) {
  const r = _Ruido(43);
  return _cada(n, 3.0, (u, v) {
    final fino = r.fbm(u, v, 64, 2);
    final tufo = r.fbm(u, v, 8, 3);
    return (fino, 0.66 + 0.2 * tufo + 0.14 * fino);
  });
}

/// Granito: pintas claras e escuras.
_Mapas _granito(int n) {
  const r = _Ruido(47);
  return _cada(n, 0.6, (u, v) {
    final a = r.valor(u, v, 128), b = r.valor(u, v, 96);
    final claro = a > 0.8 ? 1.0 : 0.0;
    final escuro = b > 0.75 ? 1.0 : 0.0;
    return (r.fbm(u, v, 32, 2), 0.7 + 0.3 * claro - 0.2 * escuro + 0.05 * r.fbm(u, v, 8, 2));
  });
}

/// Telha de fibrocimento: grão e escorridos de chuva no sentido da queda.
_Mapas _fibrocimento(int n) {
  const r = _Ruido(53);
  return _cada(n, 1.4, (u, v) {
    final grao = r.fbm(u, v, 48, 2);
    final escorrido = r.fbm(u, v, 24, 3, 2);
    final mancha = r.fbm(u, v, 3, 3);
    return (grao, 0.84 + 0.08 * mancha + 0.08 * escorrido * (0.6 + 0.4 * grao));
  });
}

// ---------------------------------------------------------------- PNG

/// PNG sem perdas (8 bits; 1 canal = cinza, 3 = RGB), filtro "Sub" em
/// cada linha (comprime bem o ruído suave).
Uint8List png(int largura, int altura, Uint8List pixels, {required int canais}) {
  final linha = largura * canais;
  final cru = Uint8List((linha + 1) * altura);
  for (var y = 0; y < altura; y++) {
    final o = y * (linha + 1);
    cru[o] = 1; // Sub
    for (var x = 0; x < linha; x++) {
      final atual = pixels[y * linha + x];
      final esquerda = x >= canais ? pixels[y * linha + x - canais] : 0;
      cru[o + 1 + x] = (atual - esquerda) & 0xFF;
    }
  }
  final saida = BytesBuilder(copy: false)..add(const [137, 80, 78, 71, 13, 10, 26, 10]);
  void bloco(String tipo, List<int> dados) {
    final t = tipo.codeUnits;
    final tam = ByteData(4)..setUint32(0, dados.length);
    saida
      ..add(tam.buffer.asUint8List())
      ..add(t)
      ..add(dados);
    final crc = ByteData(4)..setUint32(0, _crc32([...t, ...dados]));
    saida.add(crc.buffer.asUint8List());
  }

  final cabecalho = ByteData(13)
    ..setUint32(0, largura)
    ..setUint32(4, altura)
    ..setUint8(8, 8)
    ..setUint8(9, canais == 1 ? 0 : 2)
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);
  bloco('IHDR', cabecalho.buffer.asUint8List());
  bloco('IDAT', ZLibCodec(level: 9).encode(cru));
  bloco('IEND', const []);
  return saida.takeBytes();
}

final List<int> _tabelaCrc = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int _crc32(List<int> dados) {
  var c = 0xFFFFFFFF;
  for (final b in dados) {
    c = _tabelaCrc[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}
