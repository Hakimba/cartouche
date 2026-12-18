// SPDX-License-Identifier: GPL-3.0-or-later
plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.ktlint)
    application
}

kotlin {
    jvmToolchain(17)
    explicitApi()
    compilerOptions { allWarningsAsErrors = true }
}

application {
    mainClass = "app.cartouche.desktop.MainKt"
}

dependencies {
    implementation(project(":core"))
    implementation(project(":wire"))
    implementation(libs.arrow.core)
    implementation(libs.arrow.serialization)
    implementation(libs.serialization.json)
    implementation(libs.coroutines.core)
    testImplementation(libs.bundles.test)
    testImplementation(testFixtures(project(":core")))
    testRuntimeOnly(libs.junit.vintage)
}

tasks.register<Jar>("companionJar") {
    group = "build"
    description = "Builds a runnable fat JAR for the Linux desktop companion."
    archiveFileName = "cartouche-desktop.jar"
    duplicatesStrategy = DuplicatesStrategy.EXCLUDE
    manifest {
        attributes["Main-Class"] = "app.cartouche.desktop.MainKt"
    }
    from(sourceSets.main.get().output)
    dependsOn(configurations.runtimeClasspath)
    from({
        configurations.runtimeClasspath
            .get()
            .filter { it.name.endsWith("jar") }
            .map { zipTree(it) }
    })
}

tasks.withType<Test>().configureEach {
    systemProperty("cartouche.app", rootProject.file("../app").path)
    systemProperty("cartouche.data", rootProject.file("../app/data").path)
}
