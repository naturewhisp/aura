import 'dart:convert';

import 'release_feed.dart';
import 'update_http_transport.dart';
import 'update_manifest.dart';
import 'update_manifest_verifier.dart';

/// Esito di un controllo degli aggiornamenti.
sealed class UpdateCheckResult {
  const UpdateCheckResult();
}

/// Esiste una versione più nuova, con elenco firmato verificato.
final class UpdateAvailable extends UpdateCheckResult {
  final UpdateManifest manifest;
  final String pageUrl;

  /// Busta firmata così come ricevuta (già decodificata), per conservarla e
  /// riverificarla senza rete.
  final Map<String, dynamic> envelope;

  const UpdateAvailable(this.manifest, this.pageUrl, this.envelope);
}

/// Nessuna versione più nuova ammessa dal canale dell'utente.
final class UpToDate extends UpdateCheckResult {
  const UpToDate();
}

/// Il controllo non è riuscito; [reason] dice perché, senza dettagli.
final class UpdateCheckFailed extends UpdateCheckResult {
  final UpdateCheckFailure reason;

  const UpdateCheckFailed(this.reason);
}

/// Cerca su GitHub la versione nuova e ne verifica l'elenco firmato.
final class UpdateChecker {
  static const String feedUrl =
      'https://api.github.com/repos/naturewhisp/aura/releases?per_page=30';
  static const int _maxFeedBytes = 1024 * 1024;
  static const int _maxManifestBytes = 64 * 1024;

  final UpdateHttpTransport _transport;
  final UpdateManifestVerifier _verifier;

  UpdateChecker({
    required UpdateHttpTransport transport,
    required UpdateManifestVerifier verifier,
  })  : _transport = transport,
        _verifier = verifier;

  /// Non lancia mai: ogni errore diventa [UpdateCheckFailed].
  Future<UpdateCheckResult> check({required String installedVersion}) async {
    try {
      final feedBytes = await _transport.get(
        Uri.parse(feedUrl),
        maxBytes: _maxFeedBytes,
      );
      final Object? feedJson;
      try {
        feedJson = jsonDecode(utf8.decode(feedBytes));
      } catch (_) {
        throw const UpdateCheckException(UpdateCheckFailure.malformedFeed);
      }
      final target = pickUpdateTarget(
        installedVersion: installedVersion,
        releases: parseReleaseFeed(feedJson),
      );
      if (target == null) return const UpToDate();

      final manifestBytes = await _transport.get(
        target.manifestUrl!,
        maxBytes: _maxManifestBytes,
      );
      final Object? envelope;
      try {
        envelope = jsonDecode(utf8.decode(manifestBytes));
      } catch (_) {
        throw const UpdateCheckException(UpdateCheckFailure.malformedManifest);
      }
      final manifest = await _verifier.verify(envelope);
      if (manifest.version != target.version) {
        throw const UpdateCheckException(UpdateCheckFailure.malformedManifest);
      }
      // Difesa in profondità: oggi il verificatore lega già tipo e versione,
      // ma la regola vale anche se quel legame cambiasse.
      if (manifest.releaseKind == UpdateReleaseKind.candidate &&
          !hasPreReleasePart(installedVersion)) {
        throw const UpdateCheckException(UpdateCheckFailure.malformedManifest);
      }
      return UpdateAvailable(
        manifest,
        target.pageUrl,
        Map<String, dynamic>.from(envelope as Map),
      );
    } on UpdateCheckException catch (e) {
      return UpdateCheckFailed(e.reason);
    } catch (_) {
      return const UpdateCheckFailed(UpdateCheckFailure.network);
    }
  }
}
