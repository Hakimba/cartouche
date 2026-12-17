// SPDX-License-Identifier: GPL-3.0-or-later
plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.ktlint)
}

kotlin {
    jvmToolchain(17)
    explicitApi()
    compilerOptions { allWarningsAsErrors = true }
}

dependencies {
    api(project(":core"))
    api(libs.arrow.core)
    api(libs.arrow.serialization)
    api(libs.serialization.json)
    implementation(libs.coroutines.core)
    testImplementation(libs.bundles.test)
    testImplementation(testFixtures(project(":core")))
    testRuntimeOnly(libs.junit.vintage)
}
