// SPDX-License-Identifier: GPL-3.0-or-later
import org.gradle.api.artifacts.component.ModuleComponentIdentifier
import org.gradle.api.artifacts.component.ProjectComponentIdentifier
import org.gradle.api.artifacts.result.ResolvedDependencyResult
import java.util.Properties

plugins {
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.ktlint)
}

/** Name of the Godot singleton, used by the app's Android adapter. */
val godotPluginName = "CartoucheAndroid"

/**
 * ScreenScraper's credentials, built into the app from `local.properties` (`screenscraper.devid`,
 * never in the repository) or the environment (`SCREENSCRAPER_DEVID`); a build without a developer
 * key has no ScreenScraper.
 */
val localProperties = Properties().apply { rootProject.file("local.properties").takeIf { it.isFile }?.inputStream()?.use(::load) }

fun screenScraper(name: String, default: String = ""): String =
    (localProperties.getProperty("screenscraper.$name") ?: System.getenv("SCREENSCRAPER_${name.uppercase()}") ?: default)
        .replace("\\", "\\\\")
        .replace("\"", "\\\"")

android {
    namespace = "app.cartouche.android"
    compileSdk = 36

    defaultConfig {
        // Android 11 is the first version to give a storage volume's directory, which turns a picked folder
        // into the path an emulator is given; every supported handheld runs 11 or newer.
        minSdk = 30
        ndk { abiFilters += "arm64-v8a" }
        manifestPlaceholders["godotPluginName"] = godotPluginName
        buildConfigField("String", "GODOT_PLUGIN_NAME", "\"$godotPluginName\"")
        buildConfigField("String", "SCREENSCRAPER_DEVID", "\"${screenScraper("devid")}\"")
        buildConfigField("String", "SCREENSCRAPER_DEVPASSWORD", "\"${screenScraper("devpassword")}\"")
        buildConfigField("String", "SCREENSCRAPER_SOFTNAME", "\"${screenScraper("softname", "Cartouche")}\"")
    }

    // A member's account is the developer's own, for tests on a device: compiled into debug builds only.
    buildTypes {
        getByName("debug") {
            buildConfigField("String", "SCREENSCRAPER_SSID", "\"${screenScraper("ssid")}\"")
            buildConfigField("String", "SCREENSCRAPER_SSPASSWORD", "\"${screenScraper("sspassword")}\"")
        }
        getByName("release") {
            buildConfigField("String", "SCREENSCRAPER_SSID", "\"\"")
            buildConfigField("String", "SCREENSCRAPER_SSPASSWORD", "\"\"")
        }
    }

    buildFeatures { buildConfig = true }

    // The NDK the Godot build template names (app/android/build/config.gradle), for the native heap's library.
    ndkVersion = "29.0.14206865"
    externalNativeBuild { cmake { path = file("src/main/cpp/CMakeLists.txt") } }

    // Robolectric runs the Android-bound code (intents, URI grants) in JVM tests.
    testOptions.unitTests.isIncludeAndroidResources = true

    // The core's disc images, read here through a documents provider.
    sourceSets["test"].resources.srcDir("../core/src/test/resources")
}

base { archivesName = "cartouche-android" }

tasks.withType<Test>().configureEach {
    systemProperty("cartouche.app", rootProject.file("../app").path)
    systemProperty("cartouche.build", layout.buildDirectory.get().asFile.path)
    // `-Probolectric.enabledSdks=33` runs the Robolectric tests on one Android only, for quick runs.
    providers.gradleProperty("robolectric.enabledSdks").orNull?.let { systemProperty("robolectric.enabledSdks", it) }
    // WireScriptTest checks app/adapters/android/android_wire.gd against the types the plugin sends; `-Pwire.write=true`
    // writes it. `-Pbox.samples=DIR` writes the views of a folder of real boxes for the desktop (ServerSamplesTest).
    // `-Promm.live=romm.json` reads a real RomM server, `-Promm.standin=URL` pairs with a stand-in (RommLiveTest);
    // `-Promm.lab=URL -Promm.lab.admin=USER:PASSWORD -Promm.lab.library=DIR` runs the plugin against a disposable RomM
    // (RommLabTest).
    inputs.file(rootProject.file("../app/adapters/android/android_wire.gd"))
    listOf("wire.write", "box.samples", "romm.live", "romm.standin", "romm.lab", "romm.lab.admin", "romm.lab.library").forEach { name ->
        providers.gradleProperty(name).orNull?.let {
            systemProperty("cartouche.$name", it)
            outputs.upToDateWhen { false }
            outputs.cacheIf { false }
        }
    }
}

kotlin {
    jvmToolchain(17)
    explicitApi()
    compilerOptions { allWarningsAsErrors = true }
}

dependencies {
    // Provided by the Godot app at runtime.
    compileOnly(libs.godot)
    testImplementation(libs.godot)
    implementation(project(":core"))
    implementation(project(":wire"))
    implementation(libs.coroutines.android)
    implementation(libs.serialization.json)
    implementation(libs.arrow.serialization)
    testImplementation(libs.bundles.test)
    testImplementation(testFixtures(project(":core")))
    testImplementation(libs.robolectric)
    testRuntimeOnly(libs.junit.vintage)
}

// The Godot export only bundles files it is told about: the plugin AARs, the core jar, and the
// Maven coordinates of their external dependencies, which export_plugin.gd reads from
// dependencies.txt so that versions are declared once, in the version catalog.
val writeGodotDependencies by tasks.registering {
    val output = layout.buildDirectory.file("godot/dependencies.txt")
    val coordinates =
        configurations.named("releaseRuntimeClasspath").map { classpath ->
            classpath.incoming.resolutionResult.root.dependencies
                .filterIsInstance<ResolvedDependencyResult>()
                .flatMap { dependency ->
                    val component = dependency.selected
                    if (component.id is ProjectComponentIdentifier) {
                        component.dependencies.filterIsInstance<ResolvedDependencyResult>().map { it.selected.id }
                    } else {
                        listOf(component.id)
                    }
                }.filterIsInstance<ModuleComponentIdentifier>()
                .map { "${it.group}:${it.module}:${it.version}" }
                .toSortedSet()
        }
    inputs.property("coordinates", coordinates)
    outputs.file(output)
    doLast { output.get().asFile.writeText(coordinates.get().joinToString("\n", postfix = "\n")) }
}

val syncToGodot by tasks.registering(Sync::class) {
    description = "Puts the plugin AARs, the core jar and dependencies.txt in the Godot addon's bin folder."
    from(tasks.named("bundleDebugAar"), tasks.named("bundleReleaseAar"), writeGodotDependencies)
    from(project(":core").tasks.named("jar")) { rename { "cartouche-core.jar" } }
    from(project(":wire").tasks.named("jar")) { rename { "cartouche-wire.jar" } }
    into(rootProject.file("../app/addons/cartouche_android/bin"))
}

tasks.named("assemble") { finalizedBy(syncToGodot) }
