import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/phrase_snippet_provider.dart';

/// VARDİYA RAPORU kelime öneri çubuğu için kullanıcının tanımladığı
/// kısayol → tam metin listesini yönetir (ekle/düzenle/sil).
class PhraseSnippetsScreen extends ConsumerWidget {
  const PhraseSnippetsScreen({super.key});

  Future<void> _showEditDialog(
    BuildContext context,
    WidgetRef ref, {
    int? index,
    PhraseSnippet? existing,
  }) async {
    final keyController = TextEditingController(text: existing?.key ?? '');
    final phraseController = TextEditingController(
      text: existing?.phrase ?? '',
    );
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(existing == null ? 'Yeni Kısayol' : 'Kısayolu Düzenle'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: keyController,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Kısayol',
                hintText: 'örn. FLO',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: phraseController,
              textCapitalization: TextCapitalization.characters,
              maxLines: 3,
              minLines: 1,
              decoration: const InputDecoration(
                labelText: 'Tam Metin',
                hintText: 'örn. FLOOR PANELLER',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('İptal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Kaydet'),
          ),
        ],
      ),
    );

    if (result != true) return;
    final key = keyController.text.trim();
    final phrase = phraseController.text.trim();
    if (key.isEmpty || phrase.isEmpty) return;

    final notifier = ref.read(phraseSnippetProvider.notifier);
    final snippet = PhraseSnippet(key: key, phrase: phrase);
    if (index == null) {
      await notifier.add(snippet);
    } else {
      await notifier.updateAt(index, snippet);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snippets = ref.watch(phraseSnippetProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Kelime Önerileri')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showEditDialog(context, ref),
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'VARDİYA RAPORU açıkken, buradaki bir kısayolu yazmaya '
              'başladığınızda klavyenin üstünde tam metin önerisi çıkar. '
              'Aynı kısayola birden fazla tam metin tanımlarsanız hepsi '
              'ayrı öneri olarak gösterilir.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: snippets.isEmpty
                ? Center(
                    child: Text(
                      'Henüz kısayol eklenmedi',
                      style: theme.textTheme.bodyMedium,
                    ),
                  )
                : ListView.separated(
                    itemCount: snippets.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final snippet = snippets[index];
                      return ListTile(
                        title: Text(snippet.key),
                        subtitle: Text(snippet.phrase),
                        onTap: () => _showEditDialog(
                          context,
                          ref,
                          index: index,
                          existing: snippet,
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => ref
                              .read(phraseSnippetProvider.notifier)
                              .removeAt(index),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
