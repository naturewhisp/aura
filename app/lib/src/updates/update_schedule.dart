/// Intervallo minimo tra due controlli riusciti degli aggiornamenti.
const Duration updateCheckInterval = Duration(hours: 24);

/// Dice se il controllo degli aggiornamenti è dovuto.
///
/// È dovuto se non c'è una data, se non è interpretabile, se è nel futuro
/// (orologio spostato) o se è più vecchia di [updateCheckInterval].
bool isUpdateCheckDue({required String? lastCheckAt, required DateTime now}) {
  if (lastCheckAt == null) return true;
  final last = DateTime.tryParse(lastCheckAt);
  if (last == null) return true;
  if (last.isAfter(now)) return true;
  return now.difference(last) >= updateCheckInterval;
}
