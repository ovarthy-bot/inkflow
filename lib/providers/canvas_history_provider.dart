import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Tek bir geri-alınabilir/yeniden-yapılabilir kullanıcı aksiyonu.
///
/// [undo] ve [redo] closure'ları, push edildikleri yerde (çizim, metin,
/// checklist, görsel, ses kaydı ekleme/silme vb.) gereken model mutasyonunu
/// ve varsa cache/persist çağrılarını kendileri yapar — bu sınıf sadece
/// sırayı ve yığınları yönetir.
@immutable
class UndoableAction {
  final VoidCallback undo;
  final VoidCallback redo;
  final String label;

  /// Opsiyonel iptal anahtarı. Örn. yeni oluşturulan boş bir metin/checklist
  /// kutusu hiç içerik girilmeden terk edilirse, [CanvasHistoryNotifier.cancelIfLast]
  /// bu action'ı (undo/redo hiç çağrılmadan) yığından siler — "hayalet kutu"
  /// undo/redo'da anlamsız bir iz bırakmaz.
  final Object? tag;

  const UndoableAction({
    required this.undo,
    required this.redo,
    this.label = '',
    this.tag,
  });
}

@immutable
class CanvasHistoryState {
  final List<UndoableAction> undoStack;
  final List<UndoableAction> redoStack;

  const CanvasHistoryState({
    this.undoStack = const [],
    this.redoStack = const [],
  });

  bool get canUndo => undoStack.isNotEmpty;
  bool get canRedo => redoStack.isNotEmpty;
}

/// Not bazlı undo/redo geçmişi. `CanvasWidget` (çizim/metin/görsel/checklist/
/// crop) ve ses kaydı widget'ları (kayıt ekleme/silme) aynı geçmişe push eder
/// — ikisi de aynı not ekranının alt ağacında yaşadığı için `autoDispose`,
/// not ekranından çıkıldığında geçmişi otomatik temizler ve bir sonraki notta
/// sıfırdan başlar.
class CanvasHistoryNotifier extends Notifier<CanvasHistoryState> {
  @override
  CanvasHistoryState build() => const CanvasHistoryState();

  /// Yeni bir aksiyon ekler. Yeni bir aksiyon her zaman redo dalını geçersiz
  /// kılar (klasik undo/redo davranışı).
  void push(UndoableAction action) {
    state = CanvasHistoryState(
      undoStack: [...state.undoStack, action],
      redoStack: const [],
    );
  }

  void undo() {
    if (state.undoStack.isEmpty) return;
    final nextUndo = [...state.undoStack];
    final action = nextUndo.removeLast();
    action.undo();
    state = CanvasHistoryState(
      undoStack: nextUndo,
      redoStack: [...state.redoStack, action],
    );
  }

  void redo() {
    if (state.redoStack.isEmpty) return;
    final nextRedo = [...state.redoStack];
    final action = nextRedo.removeLast();
    action.redo();
    state = CanvasHistoryState(
      undoStack: [...state.undoStack, action],
      redoStack: nextRedo,
    );
  }

  /// Son push edilen aksiyon hâlâ yığının sonundaysa (araya başka bir aksiyon
  /// girmediyse) ve [tag] ile eşleşiyorsa, onu hiç çalıştırmadan kaldırır.
  void cancelIfLast(Object tag) {
    if (state.undoStack.isEmpty) return;
    if (state.undoStack.last.tag != tag) return;
    state = CanvasHistoryState(
      undoStack: state.undoStack.sublist(0, state.undoStack.length - 1),
      redoStack: state.redoStack,
    );
  }
}

final canvasHistoryProvider =
    NotifierProvider.autoDispose<CanvasHistoryNotifier, CanvasHistoryState>(
      CanvasHistoryNotifier.new,
    );
