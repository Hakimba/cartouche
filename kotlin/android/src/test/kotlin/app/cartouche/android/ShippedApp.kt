// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android

import app.cartouche.core.library.Coming
import app.cartouche.core.platforms.Catalog
import app.cartouche.core.platforms.DefinitionSource
import app.cartouche.core.platforms.PlatformId
import java.io.File

/** The app's catalog and console models as the app loads them from `app/`: tests read them, not copies. */
internal object ShippedApp {
    private val app = File(checkNotNull(System.getProperty("cartouche.app")) { "Run the tests through Gradle" })

    private val consoleFolders: List<File> =
        File(app, "carousel/consoles").listFiles { file -> file.resolve("console.tres").exists() }.orEmpty().toList()

    private val LAUNCH = Regex("""^launch = ".+"$""", RegexOption.MULTILINE)

    /** The catalog, the platforms of the console manifests supported, as the app passes them at catalog load. */
    val catalog: Catalog by lazy {
        val data = File(app, "data/platforms")
        // By file name, as the app sends them: one of Cartouche's replaces Daijishō's of its name.
        val files =
            listOf("daijishou", "cartouche")
                .flatMap { data.resolve(it).listFiles { file -> file.extension == "json" }.orEmpty().toList() }
                .associateBy { it.name }
                .toSortedMap()
                .values
        Catalog.parse(
            files.map { DefinitionSource(it.name, it.readText()) },
            DefinitionSource("profiles.json", data.resolve("profiles.json").readText()),
            consoleFolders
                .map { folder ->
                    val manifest = folder.resolve("console.tres").readText()
                    PlatformId(checkNotNull(Regex("""^platform = "(.*)"$""", RegexOption.MULTILINE).find(manifest)).groupValues[1])
                }.toSet(),
        )
    }

    /** A model without a launch animation of its own is coming (`ConsoleManifest.is_coming`). */
    val coming: Coming by lazy {
        Coming.of(consoleFolders.filterNot { LAUNCH.containsMatchIn(it.resolve("console.tres").readText()) }.map { it.name })
    }
}
