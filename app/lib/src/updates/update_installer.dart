import 'package:aura_core/aura_core.dart';

/// Fase del download o dell'installazione di un aggiornamento.
enum UpdateInstallPhase {
  idle,

  /// Il download non può ancora partire: vedi [UpdateInstallStatus.waitsFor].
  waiting,
  downloading,
  verifying,

  /// Il file è sul dispositivo e si può installare.
  ready,
  installing,

  /// Il sistema ha chiesto conferma all'utente.
  needsConfirmation,
  failed,
}

/// Che cosa deve finire o arrivare prima di proseguire.
enum UpdateWait {
  /// Il download o l'importazione di un modello: hanno la precedenza.
  model,

  /// Una rete non a consumo.
  wifi,
}

/// Codici d'errore a cui la regia reagisce; gli altri servono solo a spiegare.
abstract final class UpdateInstallError {
  /// Un modello ha la precedenza: si riprova più tardi, non è un fallimento.
  static const String busy = 'busy';

  /// Il sistema non ha accettato il download, per esempio in secondo piano.
  static const String download = 'download';

  /// L'utente ha rifiutato la conferma.
  static const String declined = 'declined';

  /// Il sistema non permette l'installazione, per esempio per una regola
  /// aziendale o per la sua protezione.
  static const String blocked = 'blocked';

  /// L'installazione avviata, anche in un avvio precedente, non è riuscita.
  static const String notInstalled = 'notInstalled';

  /// Sul dispositivo manca spazio: vedi [UpdateInstallStatus.missingBytes].
  static const String noSpace = 'noSpace';

  /// Il file non è quello dell'elenco firmato.
  static const String modelCorrupt = 'modelCorrupt';

  /// La piattaforma non offre l'installazione.
  static const String unavailable = 'unavailable';

  /// Errore senza un codice proprio.
  static const String unknown = 'unknown';
}

/// Stato di un pacchetto, letto dalla piattaforma.
final class UpdateInstallStatus {
  static const UpdateInstallStatus idle =
      UpdateInstallStatus(phase: UpdateInstallPhase.idle);

  final UpdateInstallPhase phase;

  /// Byte trasferiti, o già sul dispositivo se il trasferimento è fermo.
  final int bytes;

  /// Solo un codice: niente percorsi né testi del sistema.
  final String? error;

  /// Vale per la prossima mossa: scaricare, oppure installare un file pronto.
  /// `null` se non manca nulla o se il motivo non è noto.
  final UpdateWait? waitsFor;

  /// Spazio da liberare per scaricare e installare; 0 se basta.
  final int missingBytes;

  const UpdateInstallStatus({
    required this.phase,
    this.bytes = 0,
    this.error,
    this.waitsFor,
    this.missingBytes = 0,
  });

  @override
  bool operator ==(Object other) =>
      other is UpdateInstallStatus &&
      other.phase == phase &&
      other.bytes == bytes &&
      other.error == error &&
      other.waitsFor == waitsFor &&
      other.missingBytes == missingBytes;

  @override
  int get hashCode => Object.hash(phase, bytes, error, waitsFor, missingBytes);
}

/// Comando rifiutato dalla piattaforma.
final class UpdateInstallerException implements Exception {
  final String code;

  const UpdateInstallerException(this.code);

  @override
  String toString() => 'UpdateInstallerException($code)';
}

/// Download e installazione su una piattaforma.
///
/// I comandi lanciano solo [UpdateInstallerException]. Le decisioni (quando
/// scaricare, installare o rinunciare) spettano a `UpdateInstallController`.
abstract interface class UpdateInstaller {
  /// Pacchetto dell'elenco firmato adatto a questa piattaforma.
  UpdatePackagePlatform get platform;

  /// Se il sistema permette di installare senza chiedere ogni volta.
  Future<bool> canInstall();

  /// Apre la pagina del sistema dove si concede il permesso.
  Future<void> requestPermission();

  /// Lancia se non si riesce a leggerlo; `failed` vuol dire solo che il
  /// download o l'installazione è fallito.
  Future<UpdateInstallStatus> status(UpdatePackage package);

  /// Avvia o riprende il download e dimentica il fallimento precedente di
  /// [package]. Se il file c'è già o sta già scaricando non fa altro.
  Future<void> download(Uri url, UpdatePackage package);

  /// Ferma il download e conserva la parte scaricata.
  Future<void> cancelDownload();

  /// Avvia l'installazione; l'esito si legge con [status]. Risponde
  /// [UpdateInstallError.busy] mentre si scarica o si importa un modello.
  Future<void> install(UpdatePackage package);

  /// Elimina i pacchetti scaricati tranne [keepFileName]. Può durare secondi.
  Future<void> discard({String? keepFileName});
}
