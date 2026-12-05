import com.android.build.api.variant.ApplicationVariant
import com.android.build.api.variant.BuildConfigField
import mihon.gradle.Config
import mihon.gradle.getCurrentTime
import mihon.gradle.getLatestCommitCount
import mihon.gradle.getLatestCommitSha
import mihon.gradle.getLatestCommitTime
import mihon.gradle.tasks.ReplaceShortcutsPlaceholderTask
import org.gradle.process.ExecOperations
import java.io.FileInputStream
import java.util.Properties
import javax.inject.Inject

plugins {
    alias(mihonx.plugins.android.application)
    alias(mihonx.plugins.compose)
    alias(mihonx.plugins.spotless)

    alias(libs.plugins.metro)
    alias(libs.plugins.aboutLibraries)
    alias(libs.plugins.androidx.baselineProfile)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.apollo)
}

val keystorePropertiesFile = layout.settingsDirectory.file("keystore.properties").asFile

val localProperties = Properties().apply {
    val file = layout.settingsDirectory.file("local.properties").asFile
    if (file.exists()) FileInputStream(file).use { load(it) }
}

// `-Pshiori.social=false` builds plain Shiori: its own app ID, no Friends server and so no social UI.
// IDs app.yorin (plain) and app.yorin.friends since 2026-12-03 (was app.shiori / app.mihon.friends: a one-time reinstall).
val shioriSocial = providers.gradleProperty("shiori.social").orNull?.toBoolean() ?: true

fun friendsProperty(name: String): String = if (shioriSocial) {
    (providers.gradleProperty(name).orNull ?: localProperties.getProperty(name) ?: "").trim()
} else {
    ""
}

// Without these the build has no Friends server: the Arena card, Cards strip and 🃏 button never show.
// A worktree has no local.properties of its own, so say so instead of shipping a silent build.
val friendsMissing =
    friendsProperty("friends.supabaseUrl").isEmpty() || friendsProperty("friends.supabaseKey").isEmpty()
if (shioriSocial && friendsMissing) {
    logger.warn(
        "w: Friends League is not configured (friends.supabaseUrl / friends.supabaseKey missing); the Arena and Cards will be hidden in this build",
    )
}

// Torrent streaming's native engine (torrent-core, Rust), built for these ABIs (comma-separated). The release APKs are
// arm64-v8a and armeabi-v7a; add x86_64 for an emulator. Empty skips the Rust build, and torrent streaming then shows
// as unavailable.
val torrentAbis = (providers.gradleProperty("yorin.torrentAbis").orNull ?: "arm64-v8a,armeabi-v7a")
    .split(',').map(String::trim).filter(String::isNotEmpty)

abstract class BuildTorrentCoreTask : DefaultTask() {
    @get:InputFiles
    @get:PathSensitive(PathSensitivity.RELATIVE)
    abstract val sources: ConfigurableFileCollection

    @get:InputFile
    @get:PathSensitive(PathSensitivity.RELATIVE)
    abstract val script: RegularFileProperty

    @get:Input
    abstract val abis: ListProperty<String>

    @get:OutputDirectory
    abstract val outputDir: DirectoryProperty

    @get:Inject
    abstract val exec: ExecOperations

    @TaskAction
    fun build() {
        val out = outputDir.get().asFile
        out.deleteRecursively()
        out.mkdirs()
        if (abis.get().isEmpty()) return
        exec.exec {
            commandLine(listOf(script.get().asFile.absolutePath, out.absolutePath) + abis.get())
        }
    }
}

val buildTorrentCore = tasks.register<BuildTorrentCoreTask>("buildTorrentCore") {
    val crate = layout.settingsDirectory.dir("torrent-core")
    val engine = layout.settingsDirectory.dir("../desktop/crates/yorin-torrent")
    sources.from(
        crate.file("Cargo.toml"),
        crate.file("Cargo.lock"),
        crate.dir("src"),
        engine.file("Cargo.toml"),
        engine.dir("src"),
    )
    script.set(crate.file("build-android.sh"))
    abis.set(torrentAbis)
    outputDir.set(layout.buildDirectory.dir("torrent-jni"))
}

android {
    namespace = "eu.kanade.tachiyomi"

    defaultConfig {
        applicationId = if (shioriSocial) "app.yorin.friends" else "app.yorin"

        versionCode = 70
        versionName = "0.22.10"

        buildConfigField("boolean", "UPDATER_ENABLED", "${Config.enableUpdater}")
        // GitHub "owner/repo" whose releases carry the Shiori updates (RELEASING-SHIORI.md); "OWNER/REPO" turns it off
        buildConfigField("String", "SHIORI_UPDATE_REPO", "\"yorinapp/yorin-android\"")
        val apkAsset = if (shioriSocial) "Yorin-Friends-arm64.apk" else "Yorin-arm64.apk"
        buildConfigField("String", "SHIORI_APK_ASSET", "\"$apkAsset\"")
        buildConfigField("String", "FRIENDS_SUPABASE_URL", "\"${friendsProperty("friends.supabaseUrl").trimEnd('/')}\"")
        buildConfigField("String", "FRIENDS_SUPABASE_KEY", "\"${friendsProperty("friends.supabaseKey")}\"")
        // Movies & TV tracking: public client ids (Trakt logs in with PKCE, Simkl with a PIN; neither has a secret here)
        buildConfigField("String", "TRAKT_CLIENT_ID", "\"nPyMAMtI9Gyh_0R0r2IGiR-7pDtmsfOUfCTg07-Ftb0\"")
        buildConfigField(
            "String",
            "SIMKL_CLIENT_ID",
            "\"bea5702c4608d728052096ea3e16018078ca0af4ac9845a1098596bda9bca096\"",
        )
        // Optional TMDB read token for posters and recommendations: -Pshiori.tmdbReadToken=...; empty turns TMDB off
        val tmdbReadToken = providers.gradleProperty("shiori.tmdbReadToken").orNull?.trim().orEmpty()
        buildConfigField("String", "TMDB_READ_TOKEN", "\"$tmdbReadToken\"")

        // The brand is Yorin; app IDs, update repo and APK asset names above keep their Shiori names (RELEASING-SHIORI.md)
        resValue("string", "launcher_name", if (shioriSocial) "Yorin Friends" else "Yorin")

        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    if (System.getenv("MIHON_GITHUB_RELEASE").toBoolean()) {
        signingConfigs {
            named("debug") {
                storeFile = file(System.getenv("storeFile"))
                storePassword = System.getenv("storePassword")
                keyAlias = System.getenv("keyAlias")
                keyPassword = System.getenv("keyPassword")
            }
        }
    } else if (keystorePropertiesFile.exists()) {
        val keystoreProperties = FileInputStream(keystorePropertiesFile).use { Properties().apply { load(it) } }

        signingConfigs {
            named("debug") {
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    // Shiori's release builds are signed with the standard debug key, as its earlier debug builds were, so
    // installed copies update in place and keep their data.
    if (!System.getenv("MIHON_GITHUB_RELEASE").toBoolean() && !keystorePropertiesFile.exists()) {
        signingConfigs {
            create("shiori") {
                storeFile = file("${System.getProperty("user.home")}/.android/debug.keystore")
                storePassword = "android"
                keyAlias = "androiddebugkey"
                keyPassword = "android"
            }
        }
    }

    buildTypes {
        val debug = getByName("debug") {
            isPseudoLocalesEnabled = true
        }
        val release = getByName("release") {
            isMinifyEnabled = true
            isShrinkResources = true

            signingConfig = signingConfigs.findByName("shiori") ?: debug.signingConfig

            isProfileable = true

            proguardFiles("proguard-android-optimize.txt", "proguard-rules.pro")
        }

        val commonMatchingFallbacks = listOf(release.name)

        create("foss") {
            initWith(release)

            applicationIdSuffix = ".foss"

            matchingFallbacks.addAll(commonMatchingFallbacks)
        }
        create("nightly") {
            initWith(release)

            applicationIdSuffix = ".debug"

            matchingFallbacks.addAll(commonMatchingFallbacks)
        }
        create("benchmark") {
            initWith(release)

            versionNameSuffix = "-benchmark"
            applicationIdSuffix = ".benchmark"

            matchingFallbacks.addAll(commonMatchingFallbacks)
        }
    }

    sourceSets {
        getByName("nightly").res.directories.add("src/debug/res")
        getByName("benchmark").res.directories.add("src/debug/res")
    }

    splits {
        abi {
            isEnable = true
            isUniversalApk = true
            reset()
            include("armeabi-v7a", "arm64-v8a", "x86", "x86_64")
        }
    }

    packaging {
        jniLibs {
            keepDebugSymbols += listOf(
                "libandroidx.graphics.path",
                "libarchive-jni",
                "libconscrypt_jni",
                "libimagedecoder",
                "libquickjs",
                "libsqlite3x",
            )
                .map { "**/$it.so" }
        }
        resources {
            excludes += setOf(
                "kotlin-tooling-metadata.json",
                "LICENSE.txt",
                "META-INF/**/*.properties",
                "META-INF/**/LICENSE.txt",
                "META-INF/*.properties",
                "META-INF/*.version",
                "META-INF/DEPENDENCIES",
                "META-INF/LICENSE",
                "META-INF/NOTICE",
                "META-INF/README.md",
            )
        }
    }

    dependenciesInfo {
        includeInApk = Config.includeDependencyInfo
        includeInBundle = Config.includeDependencyInfo
    }

    buildFeatures {
        viewBinding = true
        buildConfig = true
        resValues = true
        aidl = true
    }

    lint {
        abortOnError = false
        checkReleaseBuilds = false
    }
}

kotlin {
    compilerOptions {
        freeCompilerArgs.addAll(
            "-opt-in=androidx.compose.animation.ExperimentalAnimationApi",
            "-opt-in=androidx.compose.animation.graphics.ExperimentalAnimationGraphicsApi",
            "-opt-in=androidx.compose.foundation.ExperimentalFoundationApi",
            "-opt-in=androidx.compose.foundation.layout.ExperimentalLayoutApi",
            "-opt-in=androidx.compose.material3.ExperimentalMaterial3Api",
            "-opt-in=androidx.compose.material3.ExperimentalMaterial3ExpressiveApi",
            "-opt-in=androidx.compose.ui.ExperimentalComposeUiApi",
            "-opt-in=coil3.annotation.ExperimentalCoilApi",
            "-opt-in=kotlinx.coroutines.ExperimentalCoroutinesApi",
            "-opt-in=kotlinx.coroutines.FlowPreview",
            "-opt-in=kotlinx.coroutines.InternalCoroutinesApi",
            "-opt-in=kotlinx.serialization.ExperimentalSerializationApi",
        )
    }
}

baselineProfile {
    baselineProfileOutputDir = "baselineProfiles"
    mergeIntoMain = true
}

dependencies {
    baselineProfile(projects.baselineProfile)

    implementation(projects.i18n)
    implementation(projects.icons.customMaterialSymbols)
    implementation(projects.icons.materialSymbols)
    implementation(projects.icons.simpleIcons)
    implementation(projects.core.archive)
    implementation(projects.core.common)
    implementation(projects.core.metro)
    implementation(projects.coreMetadata)
    implementation(projects.sourceApi)
    implementation(projects.sourceLocal)
    implementation(projects.data)
    implementation(projects.dataMedia)
    implementation(projects.domain)
    implementation(projects.featureAccount)
    implementation(projects.presentationCore)
    implementation(projects.presentationWidget)

    // Compose
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.compose.foundation)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.animation)
    implementation(libs.androidx.compose.animationGraphics)
    debugImplementation(libs.androidx.compose.uiTooling)
    implementation(libs.androidx.compose.uiToolingPreview)
    implementation(libs.androidx.compose.uiUtil)
    implementation(libs.androidx.tvMaterial)
    implementation(libs.androidx.navigationEvent)

    implementation(libs.androidx.interpolator)

    implementation(libs.androidx.paging.runtime)
    implementation(libs.androidx.paging.compose)

    implementation(libs.kotlin.reflect)

    implementation(libs.bundles.kotlinx.coroutines)

    implementation(libs.kotlinx.datetime)

    // Phone to TV transfer: the QR code (TV) and the scanner (phone)
    implementation(libs.zxing.core)
    implementation(libs.zxing.android.embedded) {
        exclude(group = "com.google.zxing", module = "core")
    }

    // AndroidX libraries
    implementation(libs.androidx.annotation)
    implementation(libs.androidx.appCompat)
    implementation(libs.androidx.biometric)
    implementation(libs.androidx.constraintLayout)
    implementation(libs.androidx.core)
    implementation(libs.androidx.coreSplashScreen)
    implementation(libs.androidx.recyclerView)
    implementation(libs.androidx.viewPager)
    implementation(libs.androidx.profileInstaller)

    implementation(libs.bundles.androidx.lifecycle)

    // Job scheduling
    implementation(libs.androidx.work)

    // RxJava
    implementation(libs.rxJava)

    // Networking
    implementation(libs.bundles.okhttp)
    implementation(libs.okio)
    implementation(libs.conscrypt) // TLS 1.3 support for Android < 10
    implementation(libs.smbj) // SMB shared folders (docs/MEDIA_SERVERS.md)

    // Data serialization (JSON, protobuf, xml)
    implementation(libs.bundles.serialization)

    // HTML parser
    implementation(libs.jsoup)

    // QuickJS for our JavaScript sources. quickjs-kt runs the promise jobs async scripts need, which the
    // app.cash.quickjs binding extensions use does not; repacked so the two native libraries don't collide.
    // See scripts/repack-quickjs-kt.sh.
    implementation(files("libs/quickjs-kt-android-1.0.18-qjskt.aar"))
    testImplementation("io.github.dokar3:quickjs-kt-jvm:1.0.18")
    implementation(libs.androidx.webkit)

    // Disk
    implementation(libs.unifile)

    // Preferences
    implementation(libs.androidx.preference)

    // Dependency injection
    implementation(libs.injekt)
    implementation(libs.metro.runtime)
    implementation(libs.metrox.viewmodel)
    implementation(libs.metrox.viewmodel.compose)

    // Image loading
    implementation(libs.bundles.coil)
    implementation(libs.subsamplingScaleImageView) {
        exclude(module = "image-decoder")
    }
    implementation(libs.image.decoder)

    implementation(libs.webgpuviewer)

    // UI libraries
    implementation(libs.material)
    implementation(libs.photoView)
    implementation(libs.directionalViewPager) {
        exclude(group = "androidx.viewpager", module = "viewpager")
    }
    implementation(libs.composeRichEditor)
    implementation(libs.aboutLibraries.compose)
    implementation(libs.bundles.voyager)
    implementation(libs.composeMaterialMotion)
    implementation(libs.swipe)
    implementation(libs.composeWebview)
    implementation(libs.composeGrid)
    implementation(libs.reorderable)
    implementation(libs.bundles.markdown)
    implementation(libs.materialKolor)

    // Logging
    implementation(libs.logcat)

    // Media player (anime and TV)
    implementation(libs.bundles.media3)

    // Shizuku
    implementation(libs.bundles.shizuku)

    // String similarity
    implementation(libs.stringSimilarity)

    // GraphQL generation
    implementation(libs.apollo)
    implementation(libs.apollo.adapters)

    // Tests
    testImplementation(libs.bundles.test)
    testRuntimeOnly(libs.junit.platform.launcher)
    // An in-memory media database for the media backup tests
    testImplementation(libs.sqldelight.sqliteDriver)
    testImplementation(libs.sqldelight.async)

    // For detecting memory leaks; see https://square.github.io/leakcanary/
    // debugImplementation(libs.leakCanary.android)
    implementation(libs.leakCanary.plumber)

    testImplementation(libs.kotlinx.coroutines.test)
}

apollo {
    val schemaBasePath = "src/main/graphql/mihon/graphql"
    service("anilist") {
        packageName.set("mihon.graphql.anilist")
        val srcDir = "$schemaBasePath/anilist"
        srcDir(file(srcDir))

        introspection {
            endpointUrl.set("https://graphql.anilist.co")
            schemaFile.set(file("$srcDir/anilist.graphqls"))
        }

        // ISO 3166-1 alpha-2 country code
        mapScalarToKotlinString("CountryCode")
    }

    service("kitsu") {
        packageName.set("mihon.graphql.kitsu")
        val srcDir = "$schemaBasePath/kitsu"
        srcDir(file(srcDir))
        android.defaultConfig.versionCode

        introspection {
            // Kitsu doesn't like requests without a UA
            headers.put(
                "User-Agent",
                "Mihon v${android.defaultConfig.versionName} (${android.defaultConfig.applicationId})",
            )
            endpointUrl.set("https://kitsu.app/api/graphql")
            schemaFile.set(file("$srcDir/kitsu.graphqls"))
        }

        // A date, expressed as an ISO8601 string
        mapScalarToKotlinString("Date")
        // An ISO 8601-encoded datetime
        mapScalar("ISO8601DateTime", "kotlin.time.Instant", "com.apollographql.adapter.core.KotlinInstantAdapter")
        // A loose key-value map in GraphQL
        mapScalar(
            "Map",
            "kotlin.collections.Map<String, Any?>",
            "mihon.graphql.kitsu.adapter.KitsuMapAdapter",
        )
    }

    service("shikimori") {
        packageName.set("mihon.graphql.shikimori")
        val srcDir = "$schemaBasePath/shikimori"
        srcDir(file(srcDir))

        introspection {
            endpointUrl.set("https://shikimori.io/api/graphql")
            schemaFile.set(file("$srcDir/shikimori.graphqls"))
        }

        // An ISO 8601-encoded date
        mapScalarToKotlinString("ISO8601Date")
    }

    service("suwayomi") {
        packageName.set("mihon.graphql.suwayomi")
        val srcDir = "$schemaBasePath/suwayomi"
        srcDir(file(srcDir))

        introspection {
            endpointUrl.set("http://localhost:4567/api/graphql")
            schemaFile.set(file("$srcDir/suwayomi.graphqls"))
        }
    }
}

val latestCommitCount = getLatestCommitCount()
val latestCommitSha = getLatestCommitSha()
val latestCommitTime = getLatestCommitTime()
val currentTime = getCurrentTime()

fun ApplicationVariant.buildConfigField(type: String, name: String, value: Provider<String>) {
    buildConfigFields?.put(name, value.map { BuildConfigField(type, it, null) })
}

androidComponents {
    onVariants { variant ->
        val isUnstableBuild = variant.buildType == "debug" || variant.buildType == "nightly"
        val buildTime = if (isUnstableBuild) currentTime else latestCommitTime

        variant.buildConfigField("String", "COMMIT_COUNT", latestCommitCount.map { "\"$it\"" })
        variant.buildConfigField("String", "COMMIT_SHA", latestCommitSha.map { "\"$it\"" })
        variant.buildConfigField("String", "BUILD_TIME", buildTime.map { "\"$it\"" })

        if (isUnstableBuild) {
            variant.outputs.forEach { output ->
                val versionName = output.versionName.get()
                output.versionName.set(latestCommitCount.map { "$versionName-$it" })
            }
        }
    }

    onVariants { variant ->
        val resSource = variant.sources.res ?: return@onVariants

        val variantName = variant.name.replaceFirstChar { it.uppercase() }
        val replaceShortcutsPlaceholderTask = tasks.register<ReplaceShortcutsPlaceholderTask>(
            "replace${variantName}ShortcutPlaceholder",
        ) {
            applicationId.set(variant.applicationId)
            shortcutsFile.set(projectDir.resolve("src/main/shortcuts.xml"))
            if (!shioriSocial) excludedShortcutIds.add("shiori_cards")
        }
        resSource.addGeneratedSourceDirectory(replaceShortcutsPlaceholderTask) { it.outputDir }
    }

    onVariants { variant ->
        variant.sources.jniLibs?.addGeneratedSourceDirectory(buildTorrentCore) { it.outputDir }
    }

    onVariants(selector().withFlavor("default" to "standard")) {
        // Only excluding in standard flavor because this breaks
        // Layout Inspector's Compose tree
        it.packaging.resources.excludes.add("META-INF/*.version")
    }
}
