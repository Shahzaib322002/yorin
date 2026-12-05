import java.util.Properties

plugins {
    alias(mihonx.plugins.android.library)
    alias(mihonx.plugins.spotless)

    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.sqldelight)
}

// The Yorin account backend this build talks to (README, "Yorin account backend"). Each value comes from the
// first of: -Pyorin.account.url=… (or ~/.gradle/gradle.properties), the YORIN_ACCOUNT_URL env var, the
// git-ignored account.local.properties (copy account.local.properties.example), local.properties.
// Without them the account feature is hidden.
fun localFile(name: String) = Properties().apply {
    val file = layout.settingsDirectory.file(name).asFile
    if (file.exists()) file.inputStream().use { load(it) }
}
val accountFile = localFile("account.local.properties")
val localProperties = localFile("local.properties")

fun accountProperty(name: String, env: String): String =
    (
        providers.gradleProperty(name).orNull
            ?: providers.environmentVariable(env).orNull
            ?: accountFile.getProperty(name)
            ?: localProperties.getProperty(name)
            ?: ""
        ).trim()

val accountUrl = accountProperty("yorin.account.url", "YORIN_ACCOUNT_URL").trimEnd('/')
val accountKey = accountProperty("yorin.account.key", "YORIN_ACCOUNT_KEY")
if (accountUrl.isEmpty() || accountKey.isEmpty()) {
    logger.warn(
        "w: Yorin account is not configured (yorin.account.url / yorin.account.key); it is hidden in this build",
    )
}

android {
    namespace = "yorin.account"

    defaultConfig {
        buildConfigField("String", "YORIN_ACCOUNT_URL", "\"$accountUrl\"")
        buildConfigField("String", "YORIN_ACCOUNT_KEY", "\"$accountKey\"")
    }

    buildFeatures {
        buildConfig = true
    }

    sqldelight {
        databases {
            // Its own file: the cloud mirror never touches the manga or media databases' migrations
            create("AccountDatabase") {
                packageName.set("yorin.account.db")
                dialect(libs.sqldelight.sqliteDialect338)
                generateAsync.set(true)
            }
        }
    }
}

dependencies {
    implementation(libs.bundles.kotlinx.coroutines)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.okhttp.core)

    implementation(libs.androidx.sqlite.bundled)
    implementation(libs.bundles.sqldelight)

    testImplementation(libs.bundles.test)
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(libs.sqldelight.sqliteDriver)
    testRuntimeOnly(libs.junit.platform.launcher)
}
