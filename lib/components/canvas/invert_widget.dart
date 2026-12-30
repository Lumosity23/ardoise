import 'package:flutter/material.dart';

class InvertWidget extends StatelessWidget {
  const new({super.key, this.invert = true, required this.child});

  final bool invert;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!invert) return child;
    return ColorFiltered(colorFilter: _invertFilter, child: child);
  }

  static const _invertFilter = ColorFilter.matrix(_invertMatrix);
  // Atlas: white becomes [ArdoiseTheme.slatePaper] instead of black, so that
  // images and thumbnails have the colour of the page. This is Saber's
  // inversion, squeezed between that colour and white.
  static const _r = 26.0, _g = 29.0, _b = 34.0;
  static const _kr = 1 - _r / 255, _kg = 1 - _g / 255, _kb = 1 - _b / 255;
  // dart format off
  static const _invertMatrix = <double>[
    _kr * (1 - 2 * lumaR), _kr * (  - 2 * lumaG), _kr * (  - 2 * lumaB), 0, 255,
    _kg * (  - 2 * lumaR), _kg * (1 - 2 * lumaG), _kg * (  - 2 * lumaB), 0, 255,
    _kb * (  - 2 * lumaR), _kb * (  - 2 * lumaG), _kb * (1 - 2 * lumaB), 0, 255,
                        0,                     0,                     0, 1,   0,
  ];
  // dart format on

  // Rec. 709 luma coefficients:
  // https://en.wikipedia.org/wiki/Luma_%28video%29
  static const lumaR = 0.2126;
  static const lumaG = 0.7152;
  static const lumaB = 0.0722;
}
