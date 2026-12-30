/// [text] without capitals nor accents, to compare what people write.
String plainText(String text) {
  const from = 'àâäéèêëîïôöùûüç', to = 'aaaeeeeiioouuuc';
  return [
    for (final c in text.toLowerCase().split(''))
      if (from.indexOf(c) case final i when i >= 0) to[i] else c,
  ].join();
}
