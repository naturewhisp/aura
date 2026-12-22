import '../provisioning/domain/release_version_comparer.dart';
import 'update_manifest.dart';

const String _pagePrefix = 'https://github.com/naturewhisp/aura/releases/';
const String _manifestAssetName = 'update-manifest.json';

/// Una versione pubblicata su GitHub, ridotta a ciò che serve al controllo.
final class PublishedRelease {
  /// Versione SemVer, cioè il tag senza la `v` iniziale.
  final String version;
  final bool isPrerelease;
  final String pageUrl;

  /// Indirizzo dell'elenco firmato, se la versione ne ha uno.
  final Uri? manifestUrl;

  const PublishedRelease({
    required this.version,
    required this.isPrerelease,
    required this.pageUrl,
    this.manifestUrl,
  });
}

/// Legge la risposta dell'API delle release. Scarta bozze, tag che non siano
/// `v<SemVer>` e pagine fuori dal repository del progetto.
List<PublishedRelease> parseReleaseFeed(Object? json) {
  if (json is! List) {
    throw const UpdateCheckException(UpdateCheckFailure.malformedFeed);
  }
  final releases = <PublishedRelease>[];
  for (final item in json) {
    if (item is! Map) continue;
    if (item['draft'] != false) continue;
    final tag = item['tag_name'];
    final pageUrl = item['html_url'];
    if (tag is! String || !tag.startsWith('v') || pageUrl is! String) continue;
    final version = tag.substring(1);
    if (!ReleaseVersionComparer.isValidSemVer(version)) continue;
    if (!isOfficialReleasePageUrl(pageUrl)) continue;
    releases.add(
      PublishedRelease(
        version: version,
        isPrerelease: item['prerelease'] == true,
        pageUrl: pageUrl,
        manifestUrl: _manifestUrlOf(item['assets']),
      ),
    );
  }
  return releases;
}

Uri? _manifestUrlOf(Object? assets) {
  if (assets is! List) return null;
  for (final asset in assets) {
    if (asset is! Map || asset['name'] != _manifestAssetName) continue;
    final url = asset['browser_download_url'];
    if (url is! String) return null;
    final uri = Uri.tryParse(url);
    if (uri == null || !isAllowedUpdateUri(uri)) return null;
    return uri;
  }
  return null;
}

/// Vero se [url] è una pagina del repository ufficiale delle release.
bool isOfficialReleasePageUrl(String url) => url.startsWith(_pagePrefix);

/// Indirizzo da cui scaricare [package]. Deriva solo dall'elenco firmato, mai
/// dal feed: chi altera il feed non può spostare il download.
Uri updatePackageUri(UpdateManifest manifest, UpdatePackage package) => Uri(
      scheme: 'https',
      host: 'github.com',
      pathSegments: [
        'naturewhisp',
        'aura',
        'releases',
        'download',
        'v${manifest.version}',
        package.fileName,
      ],
    );

/// Vero se [uri] è assoluto, `https`, con host e senza credenziali.
bool isAllowedUpdateUri(Uri uri) =>
    uri.isAbsolute &&
    uri.scheme == 'https' &&
    uri.host.isNotEmpty &&
    uri.userInfo.isEmpty;

/// Vero se la versione SemVer ha una parte di pre-release (prima dei metadati
/// di build `+...`), come per le release candidate.
bool hasPreReleasePart(String version) =>
    version.split('+').first.contains('-');

/// Regola del canale: [version] è una proposta ammessa per chi ha
/// [installedVersion]? Deve essere più nuova; chi ha una versione ufficiale
/// vede solo versioni ufficiali. Il flag di GitHub non è firmato: il canale si
/// decide dalla versione, e [isPrerelease] vale solo se noto.
bool isUpdateAllowed({
  required String installedVersion,
  required String version,
  bool isPrerelease = false,
}) {
  if (!ReleaseVersionComparer.isValidSemVer(installedVersion) ||
      !ReleaseVersionComparer.isValidSemVer(version)) {
    return false;
  }
  if (!hasPreReleasePart(installedVersion) &&
      (isPrerelease || hasPreReleasePart(version))) {
    return false;
  }
  return ReleaseVersionComparer.compareVersionStrings(
          version, installedVersion) >
      0;
}

/// Sceglie la versione da proporre. Chi ha una versione ufficiale vede solo
/// versioni ufficiali; chi ha una candidate vede anche le candidate. Le
/// versioni senza elenco firmato si saltano.
PublishedRelease? pickUpdateTarget({
  required String installedVersion,
  required List<PublishedRelease> releases,
}) {
  if (!ReleaseVersionComparer.isValidSemVer(installedVersion)) return null;
  PublishedRelease? best;
  for (final release in releases) {
    if (release.manifestUrl == null) continue;
    if (!isUpdateAllowed(
      installedVersion: installedVersion,
      version: release.version,
      isPrerelease: release.isPrerelease,
    )) {
      continue;
    }
    if (best == null ||
        ReleaseVersionComparer.compareVersionStrings(
                release.version, best.version) >
            0) {
      best = release;
    }
  }
  return best;
}
