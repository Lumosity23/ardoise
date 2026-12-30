import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/prof/ardoise_pairing.dart';

void main() {
  final server = Uri.parse('https://ardoise.example');
  String? url(String pasted) =>
      ArdoisePairing.pairingUrl(server, pasted)?.toString();

  test('accepts the link, or only its code', () {
    const link = 'https://ardoise.example/entrer#aB3_-xyz';
    expect(url(' $link\n'), link);
    expect(url('aB3_-xyz'), link);
  });

  test('refuses anything else', () {
    expect(url(''), isNull);
    expect(url('https://autre.example/entrer#aB3xyz'), isNull);
    expect(url('https://ardoise.example/hall'), isNull);
    expect(url('https://ardoise.example/entrer'), isNull);
    expect(url('bonjour toi'), isNull);
  });
}
