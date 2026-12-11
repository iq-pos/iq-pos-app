/// Semantic Versioning parser and comparator supporting tags such as
/// `1.0.0`, `v1.1.0`, `v2.0.0-beta.1`, or `1.0.0+12`.
class SemanticVersion implements Comparable<SemanticVersion> {
  final int major;
  final int minor;
  final int patch;
  final List<String> preRelease;
  final int? buildNumber;

  const SemanticVersion({
    required this.major,
    required this.minor,
    required this.patch,
    this.preRelease = const [],
    this.buildNumber,
  });

  static final RegExp _pattern = RegExp(
    r'^[a-zA-Z_-]*v?(\d+)\.(\d+)(?:\.(\d+))?(?:-([0-9A-Za-z.-]+))?(?:\+([0-9A-Za-z.-]+))?$',
  );

  /// Parses [raw] into a [SemanticVersion], or returns `null` when malformed.
  static SemanticVersion? tryParse(String? raw, {String? buildNumberOverride}) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final match = _pattern.firstMatch(trimmed);
    if (match == null) return null;

    final major = int.tryParse(match.group(1) ?? '');
    final minor = int.tryParse(match.group(2) ?? '');
    final patchGroup = match.group(3);
    final patch = patchGroup != null ? int.tryParse(patchGroup) : 0;
    if (major == null || minor == null || patch == null) return null;
    if (major < 0 || minor < 0 || patch < 0) return null;

    final preRaw = match.group(4)?.trim() ?? '';
    final preParts = preRaw.isEmpty
        ? const <String>[]
        : preRaw.split('.').where((e) => e.isNotEmpty).toList(growable: false);

    final buildRaw = (buildNumberOverride?.trim().isNotEmpty == true)
        ? buildNumberOverride!.trim()
        : (match.group(5)?.trim() ?? '');
    final parsedBuild = int.tryParse(buildRaw);

    return SemanticVersion(
      major: major,
      minor: minor,
      patch: patch,
      preRelease: preParts,
      buildNumber: parsedBuild,
    );
  }

  /// Normalized `MAJOR.MINOR.PATCH[-prerelease]` string without `v` prefix.
  String get formatted {
    final base = '$major.$minor.$patch';
    if (preRelease.isEmpty) return base;
    return '$base-${preRelease.join('.')}';
  }

  /// Compares SemVer precedence (core numbers + pre-release identifiers).
  /// Returns `< 0` if `this < other`, `0` if equal, `> 0` if `this > other`.
  @override
  int compareTo(SemanticVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);

    // A normal version has higher precedence than a pre-release version:
    // 1.0.0 > 1.0.0-alpha
    if (preRelease.isEmpty && other.preRelease.isEmpty) return 0;
    if (preRelease.isEmpty) return 1;
    if (other.preRelease.isEmpty) return -1;

    final minLen = preRelease.length < other.preRelease.length
        ? preRelease.length
        : other.preRelease.length;
    for (var i = 0; i < minLen; i++) {
      final a = preRelease[i];
      final b = other.preRelease[i];
      if (a == b) continue;

      final aNum = int.tryParse(a);
      final bNum = int.tryParse(b);
      if (aNum != null && bNum != null) {
        return aNum.compareTo(bNum);
      }
      // Numeric identifiers always have lower precedence than non-numeric.
      if (aNum != null) return -1;
      if (bNum != null) return 1;
      return a.compareTo(b);
    }
    return preRelease.length.compareTo(other.preRelease.length);
  }

  /// True when [latest] is strictly newer than `this` (never triggers downgrade).
  bool isOlderThan(SemanticVersion latest) => compareTo(latest) < 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SemanticVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, Object.hashAll(preRelease));

  @override
  String toString() => formatted;
}
