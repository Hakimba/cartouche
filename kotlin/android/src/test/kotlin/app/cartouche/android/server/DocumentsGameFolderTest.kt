// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import android.database.CursorIndexOutOfBoundsException
import android.database.StaleDataException
import android.database.sqlite.SQLiteException
import android.os.BadParcelableException
import android.os.OperationCanceledException
import app.cartouche.core.FileName
import app.cartouche.core.server.TransferFailure
import arrow.core.None
import arrow.core.Some
import io.kotest.assertions.arrow.core.shouldBeLeft
import io.kotest.assertions.arrow.core.shouldBeRight
import io.kotest.matchers.shouldBe
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.io.File

@Config(sdk = [30, 35])
@RunWith(RobolectricTestRunner::class)
class DocumentsGameFolderTest {
    private val app = RuntimeEnvironment.getApplication()
    private val root = File(app.cacheDir, "card/ps1").apply { deleteRecursively() }
    private val documents = installDirectory(root)
    private val folder = DocumentsGameFolder(app)
    private val tree = DirectoryDocuments.TREE

    @Test
    fun `a file is created, written from its end, read and renamed through the documents provider`() {
        val created = folder.create(tree, FileName("Game.iso.ready")).shouldBeRight()
        folder.write(created, fresh = true).shouldBeRight().use { it.write(byteArrayOf(1, 2)) }
        folder.write(created, fresh = false).shouldBeRight().use { it.write(byteArrayOf(3)) }
        folder.size(created) shouldBeRight Some(3L)
        folder.read(created).shouldBeRight().use { it.readBytes().toList() } shouldBe listOf<Byte>(1, 2, 3)
        folder.children(tree).shouldBeRight().keys shouldBe setOf("game.iso.ready")
        val renamed = folder.rename(created, FileName("Game.iso")).shouldBeRight()
        File(root, "Game.iso").readBytes().toList() shouldBe listOf<Byte>(1, 2, 3)
        folder.delete(renamed).shouldBeRight()
        folder.delete(renamed).shouldBeRight()
        root.list().orEmpty().toList() shouldBe emptyList()
    }

    @Test
    fun `INV-01 a name the provider changes because it is taken is no file of the download, and the player's file stays`() {
        File(root, "Game.iso").writeBytes(byteArrayOf(9))
        File(root, "Game.iso.ready").writeBytes(byteArrayOf(8))
        folder.create(tree, FileName("Game.iso.ready")) shouldBeLeft TransferFailure.NameTaken(FileName("Game.iso.ready"))
        val other = folder.create(tree, FileName("Other.iso.ready")).shouldBeRight()
        folder.rename(other, FileName("Game.iso")) shouldBeLeft TransferFailure.NameTaken(FileName("Game.iso"))
        root.list().orEmpty().toSet() shouldBe setOf("Game.iso", "Game.iso.ready", "Other.iso.ready")
        File(root, "Game.iso").readBytes().toList() shouldBe listOf<Byte>(9)
    }

    @Test
    fun `a file the player deleted is gone, never the access lost, and an access taken back still is`() {
        val created = folder.create(tree, FileName("Game.iso.ready")).shouldBeRight()
        File(root, "Game.iso.ready").delete()
        folder.size(created) shouldBeRight None
        folder.delete(created).shouldBeRight()
        val kept = folder.create(tree, FileName("Other.iso.ready")).shouldBeRight()
        documents.refusing = Some(SecurityException("access taken back"))
        folder.size(kept) shouldBeLeft TransferFailure.NoWriteAccess
        folder.delete(kept) shouldBeLeft TransferFailure.NoWriteAccess
    }

    @Test
    fun `whatever a documents provider throws for a failure is the folder no longer writable, never a crash`() {
        val created = folder.create(tree, FileName("Game.iso.ready")).shouldBeRight()
        listOf(
            NullPointerException("provider bug"),
            BadParcelableException("bad answer"),
            SQLiteException("blob"),
            OperationCanceledException(),
            StaleDataException("closed"),
            CursorIndexOutOfBoundsException("no row"),
        ).forEach {
            documents.refusing = Some(it)
            folder.children(tree) shouldBeLeft TransferFailure.NoWriteAccess
            folder.write(created, fresh = false) shouldBeLeft TransferFailure.NoWriteAccess
        }
    }

    @Test
    fun `the room left is the one of the storage holding the folder`() {
        documents.free = 1234
        folder.free(tree) shouldBe Some(1234L)
    }
}
