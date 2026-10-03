import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../data/models/inknote_model.dart' as model;
import '../../providers/note_providers.dart';
import '../../services/reminder_service.dart';

/// "Hatırlatmaya Ekle" alt paneli (madde 2): notun mevcut hatırlatmalarını
/// listeler (görüntüle/iptal et) ve yeni bir tane eklemeyi sağlar
/// (15 dk / 30 dk / 1 saat / özel tarih-saat).
Future<void> showReminderSheet(
  BuildContext context,
  model.InknoteModel note,
) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ReminderSheet(note: note),
  );
}

class _ReminderSheet extends ConsumerStatefulWidget {
  final model.InknoteModel note;

  const _ReminderSheet({required this.note});

  @override
  ConsumerState<_ReminderSheet> createState() => _ReminderSheetState();
}

class _ReminderSheetState extends ConsumerState<_ReminderSheet> {
  bool _busy = false;

  model.InknoteModel get _note {
    // Güncel not listesinden oku ki bir önceki eklemeden sonra liste tazelensin.
    final notes = ref.watch(notesProvider);
    return notes.where((n) => n.id == widget.note.id).firstOrNull ??
        widget.note;
  }

  Future<void> _createReminder(DateTime triggerAt) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final granted = await ReminderService.instance
          .requestNotificationPermission();
      if (!granted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Hatırlatma için bildirim izni gerekiyor.'),
            ),
          );
        }
        return;
      }
      // Reddedilse bile devam ediyoruz: hatırlatma yine de oluşturulur,
      // sadece OS'un "tam zamanlı" garantisi olmadan (birkaç dk gecikebilir).
      await ReminderService.instance.ensureExactAlarmPermission();

      final note = _note;
      final notificationId = ReminderService.nextNotificationId();
      final reminder = model.ReminderData(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        triggerAt: triggerAt,
        createdAt: DateTime.now(),
        notificationId: notificationId,
      );

      await ReminderService.instance.schedule(
        notificationId: notificationId,
        triggerAt: triggerAt,
        noteId: note.id,
        title: note.title.trim().isEmpty ? 'Inkflow Hatırlatma' : note.title,
        body: 'Notu görüntülemek için dokunun',
      );

      note.reminders.add(reminder);
      note.updatedAt = DateTime.now();
      ref.read(notesProvider.notifier).updateNote(note);
      ref.read(activeNoteProvider.notifier).setNote(note);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Hatırlatma ayarlandı: ${DateFormat('d MMM yyyy, HH:mm').format(triggerAt)}',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelReminder(model.ReminderData reminder) async {
    await ReminderService.instance.cancel(reminder.notificationId);
    final note = _note;
    note.reminders.removeWhere((r) => r.id == reminder.id);
    note.updatedAt = DateTime.now();
    ref.read(notesProvider.notifier).updateNote(note);
    ref.read(activeNoteProvider.notifier).setNote(note);
  }

  Future<void> _pickCustomDateTime() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365 * 3)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now.add(const Duration(minutes: 15))),
    );
    if (time == null || !mounted) return;
    final triggerAt = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    if (triggerAt.isBefore(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Geçmiş bir zaman seçilemez.')),
      );
      return;
    }
    await _createReminder(triggerAt);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final note = _note;
    final reminders = [...note.reminders]
      ..sort((a, b) => a.triggerAt.compareTo(b.triggerAt));
    final dateFormat = DateFormat('d MMM yyyy, HH:mm');

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 12),
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.colorScheme.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text('Hatırlatmalar', style: theme.textTheme.titleMedium),
            ),
            if (reminders.isNotEmpty) ...[
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: reminders.length,
                  itemBuilder: (context, index) {
                    final r = reminders[index];
                    final isPast = r.triggerAt.isBefore(DateTime.now());
                    return ListTile(
                      leading: Icon(
                        isPast
                            ? Icons.notifications_none
                            : Icons.alarm_rounded,
                        color: isPast
                            ? theme.colorScheme.onSurfaceVariant
                            : theme.colorScheme.primary,
                      ),
                      title: Text(dateFormat.format(r.triggerAt)),
                      subtitle: isPast ? const Text('Geçti') : null,
                      trailing: IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: 'İptal et',
                        onPressed: () => _cancelReminder(r),
                      ),
                    );
                  },
                ),
              ),
              const Divider(height: 1),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                'Yeni hatırlatma',
                style: theme.textTheme.labelLarge,
              ),
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: const Text('15 dk sonra'),
                onTap: () => _createReminder(
                  DateTime.now().add(const Duration(minutes: 15)),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: const Text('30 dk sonra'),
                onTap: () => _createReminder(
                  DateTime.now().add(const Duration(minutes: 30)),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: const Text('1 saat sonra'),
                onTap: () => _createReminder(
                  DateTime.now().add(const Duration(hours: 1)),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.event_outlined),
                title: const Text('Planla...'),
                onTap: _pickCustomDateTime,
              ),
            ],
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}
