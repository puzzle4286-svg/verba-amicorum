import 'package:flutter/material.dart';

import '../core/controller.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// Every letter opened so far, newest first.
class LettersScreen extends StatelessWidget {
  const LettersScreen({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final letters = controller.letters;
        if (letters.isEmpty) {
          return Center(
            child: Text(
              'No letters opened yet.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          );
        }
        final text = Theme.of(context).textTheme;
        final muted = Theme.of(context).colorScheme.onSurfaceVariant;
        return ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          itemCount: letters.length,
          itemBuilder: (context, i) {
            final l = letters[i];
            final name = l.content?.name ?? '';
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: EntryStrip(
                color: Color(contentColors[l.id % contentColors.length]),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(l.content?.message ?? "Couldn't be decrypted", style: text.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                      [if (name.isNotEmpty) name, dayLabel(l.openedAt)].join(' · '),
                      style: text.bodySmall?.copyWith(color: muted),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
