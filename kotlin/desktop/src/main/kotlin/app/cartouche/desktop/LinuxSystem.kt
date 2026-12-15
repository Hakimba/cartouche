// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.desktop

import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import java.io.File
import java.util.concurrent.atomic.AtomicInteger

internal object LinuxBattery {
    fun read(powerSupplyDir: File = File("/sys/class/power_supply")): Sent.Battery {
        val entries = powerSupplyDir.listFiles() ?: return Sent.Battery(None, plugged = false)
        var level: Option<Int> = None
        var plugged = false
        var hasBattery = false

        for (entry in entries) {
            val typeFile = File(entry, "type")
            if (!typeFile.isFile) continue
            val kind = Either.catch { typeFile.readText().trim() }.getOrElse { "" }
            when (kind) {
                "Battery" -> {
                    val presentFile = File(entry, "present")
                    val present =
                        if (presentFile.isFile) {
                            Either.catch { presentFile.readText().trim() == "1" }.getOrElse { true }
                        } else {
                            true
                        }
                    if (!present) continue
                    hasBattery = true
                    val cap = Either.catch { File(entry, "capacity").readText().trim().toInt() }.getOrNull()
                    if (cap != null && cap in 0..100) {
                        level = Some(cap)
                    }
                    val status = Either.catch { File(entry, "status").readText().trim() }.getOrElse { "" }
                    if (status == "Charging" || status == "Full") {
                        plugged = true
                    }
                }
                "Mains", "USB" -> {
                    val online = Either.catch { File(entry, "online").readText().trim() == "1" }.getOrElse { false }
                    if (online) plugged = true
                }
            }
        }

        return if (hasBattery) {
            Sent.Battery(level, plugged)
        } else {
            Sent.Battery(None, plugged = false)
        }
    }
}

internal class PendingPick {
    private val currentId = AtomicInteger(0)

    fun start(requestId: Int): Int {
        currentId.set(requestId)
        return requestId
    }

    fun isCurrent(requestId: Int): Boolean = currentId.get() == requestId
}

internal object LinuxPicker {
    fun pickFolder(players: LinuxPlayers): Either<Failure, Sent.Folder> = runDialog(
        players,
        zenityArgs = listOf("--file-selection", "--directory", "--title=Choose games folder"),
        kdialogArgs = listOf("--getexistingdirectory", System.getProperty("user.home") ?: "/"),
    ).map { chosen ->
        val file = File(chosen)
        Sent.Folder(file.absolutePath, file.name.ifEmpty { file.absolutePath }, Some(file.absolutePath))
    }

    fun pickImage(players: LinuxPlayers): Either<Failure, String> = runDialog(
        players,
        zenityArgs = listOf("--file-selection", "--title=Choose label image", "--file-filter=Images | *.png *.jpg *.jpeg *.webp"),
        kdialogArgs = listOf("--getopenfilename", System.getProperty("user.home") ?: "/", "*.png *.jpg *.jpeg *.webp | Images"),
    )

    private fun runDialog(players: LinuxPlayers, zenityArgs: List<String>, kdialogArgs: List<String>): Either<Failure, String> {
        val zenity = players.findExecutable("zenity")
        val kdialog = players.findExecutable("kdialog")
        val cmd =
            when {
                zenity is Some -> listOf(zenity.value) + zenityArgs
                kdialog is Some -> listOf(kdialog.value) + kdialogArgs
                else -> return Either.Left(Failure(Code.ACTIVITY_NOT_FOUND, "No folder picker found (install zenity or kdialog)"))
            }
        return Either
            .catch {
                val proc = ProcessBuilder(cmd).redirectErrorStream(false).start()
                val out = proc.inputStream.bufferedReader().readText().trim()
                val exit = proc.waitFor()
                when {
                    exit == 0 && out.isNotEmpty() -> Either.Right(out)
                    exit == 1 || out.isEmpty() -> Either.Left(Failure(Code.CANCELLED, "Picker cancelled"))
                    else -> Either.Left(Failure(Code.UNEXPECTED, "Picker exited with $exit"))
                }
            }.getOrElse { Either.Left(Failure(Code.UNEXPECTED, it.toString())) }
    }
}
