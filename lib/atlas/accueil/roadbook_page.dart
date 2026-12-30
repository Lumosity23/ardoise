import 'package:flutter/material.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/accueil/light_markdown.dart';

/// Where the user stands in a course, what's next and what is ready.
class const RoadbookPage({super.key, required final String id})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Accueil.instance,
    builder: (context, _) {
      final book = Accueil.instance.roadbooks
          .where((book) => book.id == id)
          .firstOrNull;
      // its first line is its title
      final text = book?.text.replaceFirst(RegExp(r'^\s*#\s+.+\n?'), '');
      return Scaffold(
        appBar: AppBar(title: Text(book?.course ?? 'Roadbook')),
        body: book == null
            ? const Center(child: Text('Ce roadbook n’existe plus.'))
            : SingleChildScrollView(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Padding(
                      padding: const .all(24),
                      child: Column(
                        crossAxisAlignment: .stretch,
                        spacing: 20,
                        children: [
                          LightMarkdown(text!),
                          Text(
                            'Mis à jour ${inDays(book.changed, DateTime.now())}',
                            style: TextTheme.of(context).bodySmall?.copyWith(
                              color: ColorScheme.of(context).outline,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
      );
    },
  );
}
