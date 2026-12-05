// Adapted from https://github.com/aniyomiorg/aniyomi
// Copyright The Aniyomi Open Source Project, Apache-2.0
package mihon.feature.media.aniyomi

import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.pm.PackageInfoCompat
import eu.kanade.tachiyomi.animesource.AnimeSource
import eu.kanade.tachiyomi.animesource.AnimeSourceFactory
import eu.kanade.tachiyomi.extension.util.ExtensionLoader
import logcat.LogPriority
import mihon.data.dalvik.DelegateLastClassLoaderCompat
import tachiyomi.core.common.util.system.logcat

/** What loading one installed Aniyomi extension package gave. */
sealed interface AniyomiLoadResult {
    data class Success(val extension: AniyomiExtension.Installed) : AniyomiLoadResult
    data class Untrusted(val extension: AniyomiExtension.Untrusted) : AniyomiLoadResult
    data class Failed(val pkgName: String, val name: String, val reason: String) : AniyomiLoadResult
}

/**
 * Loads the Aniyomi extensions installed in the system (packages requiring the `tachiyomi.animeextension` feature).
 * Private installs aren't supported: that folder is the manga loader's.
 */
@SuppressLint("PackageManagerGetSignatures")
internal object AniyomiExtensionLoader {

    private const val EXTENSION_FEATURE = "tachiyomi.animeextension"
    private const val METADATA_SOURCE_CLASS = "tachiyomi.animeextension.class"
    private const val METADATA_NSFW = "tachiyomi.animeextension.nsfw"
    private const val METADATA_NAME = "aniyomix.name"
    private const val METADATA_EXTENSION_LIB = "aniyomix.extensionLib"
    private const val METADATA_CONTENT_WARNING = "aniyomix.contentWarning"

    @Suppress("DEPRECATION")
    private val PACKAGE_FLAGS = PackageManager.GET_CONFIGURATIONS or
        PackageManager.GET_META_DATA or
        PackageManager.GET_SIGNATURES or
        (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) PackageManager.GET_SIGNING_CERTIFICATES else 0)

    /** Every installed anime extension package. */
    fun installedPackages(context: Context): List<PackageInfo> {
        val pm = context.packageManager
        val packages = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getInstalledPackages(PackageManager.PackageInfoFlags.of(PACKAGE_FLAGS.toLong()))
        } else {
            pm.getInstalledPackages(PACKAGE_FLAGS)
        }
        return packages.filter(::isAnimeExtension)
    }

    fun packageInfo(context: Context, pkgName: String): PackageInfo? = try {
        context.packageManager.getPackageInfo(pkgName, PACKAGE_FLAGS).takeIf(::isAnimeExtension)
    } catch (_: PackageManager.NameNotFoundException) {
        null
    }

    /** Loads [pkgInfo] when its lib version is supported and it is [trusted] (given its signatures). */
    fun load(
        context: Context,
        pkgInfo: PackageInfo,
        trusted: (PackageInfo, List<String>) -> Boolean,
    ): AniyomiLoadResult {
        val pm = context.packageManager
        val appInfo = pkgInfo.applicationInfo
        val metaData = appInfo?.metaData
        val pkgName = pkgInfo.packageName
        val extName = metaData?.getString(METADATA_NAME)
            ?: appInfo?.let { pm.getApplicationLabel(it).toString().substringAfter("Aniyomi: ") }
            ?: pkgName
        val versionName = pkgInfo.versionName
        val versionCode = PackageInfoCompat.getLongVersionCode(pkgInfo)

        fun failed(reason: String) = AniyomiLoadResult.Failed(pkgName, extName, reason).also {
            logcat(LogPriority.WARN) { "Anime extension $pkgName not loaded: $reason" }
        }

        if (appInfo == null || metaData == null || versionName.isNullOrEmpty()) return failed("Malformed package")

        val libVersion = AniyomiLibVersion.of(metaData.getInt(METADATA_EXTENSION_LIB), versionName)
        if (!AniyomiLibVersion.isSupported(libVersion)) {
            return failed(
                "Extension lib $libVersion isn't supported (${AniyomiLibVersion.SUPPORTED.joinToString {
                    it.toInt().toString()
                }})",
            )
        }

        val signatures = ExtensionLoader.getSignatures(pkgInfo).orEmpty()
        if (signatures.isEmpty()) return failed("Not signed")
        if (!trusted(pkgInfo, signatures)) {
            return AniyomiLoadResult.Untrusted(
                AniyomiExtension.Untrusted(extName, pkgName, versionName, versionCode, libVersion!!, signatures.last()),
            )
        }

        val isNsfw = metaData.getInt(METADATA_CONTENT_WARNING) > 0 || metaData.getInt(METADATA_NSFW) == 1
        val classLoader = try {
            DelegateLastClassLoaderCompat(appInfo.sourceDir, null, context.classLoader)
        } catch (e: Exception) {
            logcat(LogPriority.ERROR, e) { "Anime extension load error: $extName" }
            return failed(e.message ?: e.toString())
        }
        val sourceClasses = metaData.getString(METADATA_SOURCE_CLASS)
        if (sourceClasses.isNullOrBlank()) return failed("No source class")

        val sources = sourceClasses.split(";")
            .map { it.trim().let { name -> if (name.startsWith(".")) pkgName + name else name } }
            .flatMap {
                // Throwable: a source built against API this app lacks fails with a LinkageError
                try {
                    when (val obj = Class.forName(it, false, classLoader).getDeclaredConstructor().newInstance()) {
                        is AnimeSource -> listOf(obj)
                        is AnimeSourceFactory -> obj.createSources()
                        else -> throw Exception("Unknown source class type: ${obj.javaClass}")
                    }
                } catch (e: Throwable) {
                    logcat(LogPriority.ERROR, e) { "Anime extension load error: $extName ($it)" }
                    return failed(generateSequence(e) { cause -> cause.cause }.last().toString())
                }
            }

        val langs = sources.map { it.lang }.toSet()
        return AniyomiLoadResult.Success(
            AniyomiExtension.Installed(
                name = extName,
                pkgName = pkgName,
                versionName = versionName,
                versionCode = versionCode,
                libVersion = libVersion!!,
                lang = if (langs.size == 1) langs.first() else "all",
                isNsfw = isNsfw,
                sources = sources,
                signatures = signatures,
            ),
        )
    }

    private fun isAnimeExtension(pkgInfo: PackageInfo): Boolean =
        pkgInfo.reqFeatures.orEmpty().any { it.name == EXTENSION_FEATURE }
}
