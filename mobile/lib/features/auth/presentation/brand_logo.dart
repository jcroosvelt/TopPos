import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

/// Logo TopPos vectoriel (source : docs/brand/logo.svg).
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.height = 72});

  final double height;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'TopPos',
      image: true,
      child: SvgPicture.asset(
        'assets/brand/logo.svg',
        height: height,
        excludeFromSemantics: true,
      ),
    );
  }
}
