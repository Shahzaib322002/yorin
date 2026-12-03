package eu.kanade.tachiyomi.data.updater

import tachiyomi.data.release.GitHubAsset
import tachiyomi.data.release.GithubRelease

/**
 * The Shiori release convention (RELEASING-SHIORI.md): tag `v<versionName>-<versionCode>`, e.g. `v0.21.3-40`,
 * carrying `Yorin-Friends-arm64.apk` and/or `Yorin-arm64.apk` (plus their `-armeabi-v7a.apk` twins for 32-bit
 * devices); a release with only the plain APK may add `-plain` to the tag. Only the versionCode decides whether a
 * release is newer.
 */
object ShioriRelease {

    const val PLACEHOLDER_REPO = "OWNER/REPO"

    private val TAG = Regex("""^v.+?-(\d+)(?:-plain)?$""")

    fun isConfigured(repo: String): Boolean = repo.isNotBlank() && repo != PLACEHOLDER_REPO

    fun tag(versionName: String, versionCode: Int): String = "v$versionName-$versionCode"

    /** The versionCode in [tag], or null when the tag doesn't follow the convention. */
    fun versionCode(tag: String): Int? = TAG.find(tag.trim())?.groupValues?.get(1)?.toIntOrNull()

    fun isNewer(tag: String, installedVersionCode: Int): Boolean =
        (versionCode(tag) ?: return false) > installedVersionCode

    /**
     * The asset names this device takes, best first: on a 32-bit ARM device ([abis] is `Build.SUPPORTED_ABIS`) the
     * `armeabi-v7a` twin of the arm64 [assetName], then [assetName] itself for releases made before the twins.
     */
    fun assetNames(assetName: String, abis: List<String>): List<String> {
        if (abis.firstOrNull() != "armeabi-v7a" || !assetName.endsWith(ARM64_SUFFIX)) return listOf(assetName)
        return listOf(assetName.removeSuffix(ARM64_SUFFIX) + ARMV7_SUFFIX, assetName)
    }

    /**
     * The newest published release newer than [installedVersionCode] that carries one of [assetNames], with the
     * first of them it carries. GitHub has a single "latest" release, so every build scans the list for its own APK.
     */
    fun pick(
        releases: List<GithubRelease>,
        assetNames: List<String>,
        installedVersionCode: Int,
    ): Pair<GithubRelease, GitHubAsset>? = releases
        .asSequence()
        .filter { !it.draft && !it.prerelease && isNewer(it.version, installedVersionCode) }
        .mapNotNull { release -> asset(release, assetNames)?.let { release to it } }
        .maxByOrNull { (release, _) -> versionCode(release.version) ?: 0 }

    /**
     * Release notes for an update from [installedVersionCode]: every newer release carrying one of [assetNames],
     * newest first, each under its tag, so skipping a release doesn't skip its notes.
     */
    fun combinedNotes(
        releases: List<GithubRelease>,
        assetNames: List<String>,
        installedVersionCode: Int,
    ): String {
        val newer = releases
            .filter { release ->
                !release.draft && !release.prerelease && isNewer(release.version, installedVersionCode) &&
                    asset(release, assetNames) != null
            }
            .sortedByDescending { versionCode(it.version) ?: 0 }
        if (newer.size <= 1) return newer.firstOrNull()?.info.orEmpty()
        return newer.joinToString("\n\n") { "### ${it.version}\n${it.info}" }
    }

    private fun asset(release: GithubRelease, names: List<String>): GitHubAsset? =
        names.firstNotNullOfOrNull { name -> release.assets.firstOrNull { it.name == name } }

    private const val ARM64_SUFFIX = "-arm64.apk"
    private const val ARMV7_SUFFIX = "-armeabi-v7a.apk"
}
