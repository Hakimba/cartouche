// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android

import io.kotest.matchers.collections.shouldContainExactly
import org.junit.Test
import java.io.File

/** Plain http is allowed app-wide (`cartouche_network_security.xml`) for the game server only. */
class CleartextTest {
    private val kotlin = File(checkNotNull(System.getProperty("cartouche.app")) { "Run the tests through Gradle" }, "../kotlin")

    @Test
    fun `plain http is written only in the game server's address`() {
        listOf("core", "android")
            .flatMap { File(kotlin, "$it/src/main").walk().filter { file -> file.extension == "kt" }.toList() }
            .filter { "\"http://" in it.readText() }
            .map { it.name } shouldContainExactly listOf("ServerAddress.kt")
    }
}
