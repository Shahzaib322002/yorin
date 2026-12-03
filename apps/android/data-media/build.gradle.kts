plugins {
    alias(mihonx.plugins.android.library)
    alias(mihonx.plugins.spotless)

    alias(libs.plugins.sqldelight)
    alias(libs.plugins.metro)
}

android {
    namespace = "shiori.data.media"

    sqldelight {
        databases {
            // Its own file, so upstream migrations of the manga database never collide with media ones
            create("MediaDatabase") {
                packageName.set("shiori.data.media")
                dialect(libs.sqldelight.sqliteDialect338)
                schemaOutputDirectory.set(project.file("./src/main/sqldelight/databases"))
                verifyMigrations.set(true)
                generateAsync.set(true)
            }
        }
    }
}

dependencies {
    implementation(projects.domain)
    implementation(projects.core.metro)

    implementation(libs.metro.runtime)
    implementation(libs.bundles.kotlinx.coroutines)

    implementation(libs.androidx.sqlite.bundled)
    implementation(libs.bundles.sqldelight)

    testImplementation(libs.bundles.test)
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(libs.sqldelight.sqliteDriver)
    testRuntimeOnly(libs.junit.platform.launcher)
}
