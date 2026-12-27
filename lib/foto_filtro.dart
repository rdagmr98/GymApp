import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Filtri di luce per le foto delle sharecard: accentuano le ombre, non toccano la forma del corpo.
/// La foto resta quella originale: il filtro si applica quando si disegna, quindi si cambia quando si vuole.
enum FiltroFoto {
  originale([]),
  definito([1.1, 0.12, 1.0, 0.0]),
  palestra([1.9, 0.4, 0.85, 0.35]),
  biancoNero([1.6, 0.35, 0.0, 0.2]);

  /// contrasto locale, ombre, colore, vignetta (gli stessi di assets/shaders/definizione.frag)
  final List<double> valori;
  const FiltroFoto(this.valori);
}

final _programma = ValueNotifier<ui.FragmentProgram?>(null);
Future<void>? _carica;

@visibleForTesting
Future<void> caricaFiltro() => _carica ??= ui.FragmentProgram.fromAsset('assets/shaders/definizione.frag').then<void>(
      (p) => _programma.value = p,
      onError: (Object e) => debugPrint('filtro foto: $e'), // resta il ripiego a colori
    );

ui.FragmentShader _shader(ui.FragmentProgram p, FiltroFoto f, {required bool vivo}) {
  final s = p.fragmentShader();
  for (final (i, v) in [...f.valori, vivo ? 1.0 : 0.0].indexed) {
    s.setFloat(i + 2, v);
  }
  return s;
}

/// Senza shader (web, motori vecchi): solo contrasto e colore, il contrasto locale non si può fare.
ColorFilter _ripiego(FiltroFoto f) {
  final k = 1 + f.valori[1] * 0.7, t = -28 * f.valori[1] * k, s = f.valori[2];
  List<double> riga(int c) => [
        for (final (i, l) in const [0.299, 0.587, 0.114].indexed) k * (l * (1 - s) + (i == c ? s : 0)),
        0,
        t,
      ];
  return ColorFilter.matrix([...riga(0), ...riga(1), ...riga(2), 0, 0, 0, 1, 0]);
}

/// Il filtro sull'anteprima della fotocamera.
class AnteprimaFiltrata extends StatelessWidget {
  final FiltroFoto filtro;
  final Widget child;
  const AnteprimaFiltrata({super.key, required this.filtro, required this.child});

  @override
  Widget build(BuildContext context) {
    caricaFiltro();
    return ValueListenableBuilder(
      valueListenable: _programma,
      builder: (_, p, _) => ImageFiltered(
        enabled: filtro != FiltroFoto.originale,
        imageFilter: filtro == FiltroFoto.originale
            ? ui.ImageFilter.blur()
            : p != null && ui.ImageFilter.isShaderFilterSupported
                ? ui.ImageFilter.shader(_shader(p, filtro, vivo: true))
                : _ripiego(filtro),
        child: child,
      ),
    );
  }
}

/// La foto a tutto campo (ritagliata per riempire) con il filtro.
class FotoFiltrata extends StatefulWidget {
  final Uint8List foto;
  final FiltroFoto filtro;
  const FotoFiltrata(this.foto, this.filtro, {super.key});

  @override
  State<FotoFiltrata> createState() => _FotoFiltrataState();
}

class _FotoFiltrataState extends State<FotoFiltrata> {
  ui.Image? _img;

  @override
  void initState() {
    super.initState();
    caricaFiltro();
    _apri();
  }

  @override
  void didUpdateWidget(FotoFiltrata old) {
    super.didUpdateWidget(old);
    if (!identical(old.foto, widget.foto)) _apri();
  }

  Future<void> _apri() async {
    final foto = widget.foto;
    try {
      final codec = await ui.instantiateImageCodec(foto);
      final img = (await codec.getNextFrame()).image;
      codec.dispose();
      if (!mounted || !identical(foto, widget.foto)) return img.dispose();
      final vecchia = _img;
      setState(() => _img = img);
      vecchia?.dispose();
    } catch (e) {
      debugPrint('foto: $e');
    }
  }

  @override
  void dispose() {
    _img?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: _programma,
        builder: (_, p, _) {
          final img = _img;
          final piana = Image.memory(widget.foto, fit: BoxFit.cover, gaplessPlayback: true);
          if (widget.filtro == FiltroFoto.originale) return piana;
          if (p == null || img == null) return ColorFiltered(colorFilter: _ripiego(widget.filtro), child: piana);
          return CustomPaint(painter: _FotoPainter(img, widget.filtro, p));
        },
      );
}

class _FotoPainter extends CustomPainter {
  final ui.Image img;
  final FiltroFoto filtro;
  final ui.FragmentProgram programma;
  const _FotoPainter(this.img, this.filtro, this.programma);

  @override
  void paint(Canvas canvas, Size size) {
    final foto = Size(img.width.toDouble(), img.height.toDouble());
    final piena = foto * (size.width / foto.width > size.height / foto.height ? size.width / foto.width : size.height / foto.height);
    canvas.clipRect(Offset.zero & size);
    canvas.translate((size.width - piena.width) / 2, (size.height - piena.height) / 2);
    final s = _shader(programma, filtro, vivo: false)
      ..setFloat(0, piena.width)
      ..setFloat(1, piena.height)
      ..setImageSampler(0, img);
    canvas.drawRect(Offset.zero & piena, Paint()..shader = s);
  }

  @override
  bool shouldRepaint(_FotoPainter o) => o.img != img || o.filtro != filtro || o.programma != programma;
}
