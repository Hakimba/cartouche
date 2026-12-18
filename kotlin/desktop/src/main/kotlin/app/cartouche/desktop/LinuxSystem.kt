// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.desktop

import app.cartouche.wire.Code
import app.cartouche.wire.Failed
import app.cartouche.wire.Sent
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.toOption
import java.awt.GraphicsEnvironment
import java.io.File
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import javax.swing.JFileChooser
import javax.swing.SwingUtilities
import javax.swing.filechooser.FileNameExtensionFilter

internal object LinuxBattery {
    fun read(powerSupplyDir: File = File("/sys/class/power_supply")): Sent.Battery {
        val entries = powerSupplyDir.listFiles().toOption().getOrElse { return Sent.Battery(None, plugged = false, noBattery = true) }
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
                    Either.catch { File(entry, "capacity").readText().trim().toInt() }.onRight { cap ->
                        if (cap in 0..100) {
                            level = Some(cap)
                        }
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
            Sent.Battery(level, plugged, noBattery = false)
        } else {
            Sent.Battery(None, plugged = false, noBattery = true)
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

internal interface FilePicker {
    fun pickFolder(players: LinuxPlayers, title: String = "Choose games folder"): Either<Failed, Sent.Folder>

    fun pickImage(players: LinuxPlayers, title: String = "Choose label image"): Either<Failed, String>
}

internal sealed interface PickerOutcome {
    data class Picked(val path: String) : PickerOutcome

    data object Cancelled : PickerOutcome

    data class Unavailable(val detail: String) : PickerOutcome
}

internal object LinuxPicker : FilePicker {
    override fun pickFolder(players: LinuxPlayers, title: String): Either<Failed, Sent.Folder> =
        pick(players, title, directory = true).map {
            val file = File(it)
            Sent.Folder(file.absolutePath, file.name.ifEmpty { file.absolutePath }, Some(file.absolutePath))
        }

    override fun pickImage(players: LinuxPlayers, title: String): Either<Failed, String> = pick(players, title, directory = false)

    internal fun runChain(backends: List<() -> PickerOutcome>): Either<Failed, String> {
        val reasons = ArrayList<String>()
        for (backend in backends) {
            when (val outcome = backend()) {
                is PickerOutcome.Picked -> return Either.Right(outcome.path)
                PickerOutcome.Cancelled -> return Either.Left(Failed(Code.CANCELLED, "Picker cancelled"))
                is PickerOutcome.Unavailable -> reasons += outcome.detail
            }
        }
        val detail =
            if (reasons.isEmpty()) {
                "No file picker available"
            } else {
                "No file picker available (${reasons.joinToString("; ")})"
            }
        return Either.Left(Failed(Code.ACTIVITY_NOT_FOUND, detail))
    }

    private fun pick(players: LinuxPlayers, title: String, directory: Boolean): Either<Failed, String> {
        val desktop = System.getenv("XDG_CURRENT_DESKTOP").toOption().getOrElse { "" }.lowercase()
        val preferKde = "kde" in desktop || "plasma" in desktop
        val home = System.getProperty("user.home").toOption().getOrElse { "/" }
        val backends = ArrayList<() -> PickerOutcome>()

        // 1. xdg-desktop-portal (works across GNOME, KDE, Wayland, Flatpak, SteamOS; passes empty parent_window
        //    to avoid Nautilus/GTK foreign-handle crashes on compositors like Niri, and distinguishes portal
        //    error code 2 from user cancel code 1).
        backends += { tryPortal(players, title, directory) }

        // 2. Native desktop CLI pickers, ordered by desktop environment, with GTK_USE_PORTAL=0 for GTK tools
        //    so a broken portal never loops back into itself.
        val kdeBackend: () -> PickerOutcome = {
            tryCli(
                players,
                "kdialog",
                if (directory) {
                    listOf("--title", title, "--getexistingdirectory", home)
                } else {
                    listOf("--title", title, "--getopenfilename", home, "Images (*.png *.jpg *.jpeg *.webp)")
                },
                disableGtkPortal = false,
            )
        }
        val zenityBackend: () -> PickerOutcome = {
            tryCli(
                players,
                "zenity",
                if (directory) {
                    listOf("--file-selection", "--directory", "--title=$title", "--filename=$home/")
                } else {
                    listOf(
                        "--file-selection",
                        "--title=$title",
                        "--filename=$home/",
                        "--file-filter=Images | *.png *.jpg *.jpeg *.webp",
                    )
                },
                disableGtkPortal = true,
            )
        }
        val yadBackend: () -> PickerOutcome = {
            tryCli(
                players,
                "yad",
                if (directory) {
                    listOf("--file", "--directory", "--title=$title", "--filename=$home/")
                } else {
                    listOf("--file", "--title=$title", "--filename=$home/", "--file-filter=Images | *.png *.jpg *.jpeg *.webp")
                },
                disableGtkPortal = true,
            )
        }
        val qarmaBackend: () -> PickerOutcome = {
            tryCli(
                players,
                "qarma",
                if (directory) {
                    listOf("--file-selection", "--directory", "--title=$title")
                } else {
                    listOf("--file-selection", "--title=$title", "--file-filter=Images | *.png *.jpg *.jpeg *.webp")
                },
                disableGtkPortal = false,
            )
        }

        if (preferKde) {
            backends += kdeBackend
            backends += zenityBackend
        } else {
            backends += zenityBackend
            backends += kdeBackend
        }
        backends += yadBackend
        backends += qarmaBackend

        // 3. Built-in JVM Swing dialog: zero external dependencies for minimal window managers with X11/XWayland.
        backends += { trySwing(title, directory, home) }

        return runChain(backends)
    }

    private fun tryPortal(players: LinuxPlayers, title: String, directory: Boolean): PickerOutcome {
        val python = players.findExecutable("python3").getOrElse { return PickerOutcome.Unavailable("python3 not found") }
        val mode = if (directory) "dir" else "image"
        return Either
            .catch {
                val proc =
                    ProcessBuilder(python, "-c", PORTAL_SCRIPT, mode, title)
                        .redirectErrorStream(false)
                        .start()
                val out = proc.inputStream.bufferedReader().readText().trim()
                val err = proc.errorStream.bufferedReader().readText().trim()
                val exit = proc.waitFor()
                when {
                    exit == 0 && out.isNotEmpty() -> PickerOutcome.Picked(out)
                    exit == 1 -> PickerOutcome.Cancelled
                    else -> PickerOutcome.Unavailable("portal: ${err.ifEmpty { "exit $exit" }}")
                }
            }.getOrElse { PickerOutcome.Unavailable("portal: $it") }
    }

    private fun tryCli(players: LinuxPlayers, binary: String, args: List<String>, disableGtkPortal: Boolean): PickerOutcome {
        val exe = players.findExecutable(binary).getOrElse { return PickerOutcome.Unavailable("$binary not found") }
        return Either
            .catch {
                val pb = ProcessBuilder(listOf(exe) + args).redirectErrorStream(false)
                if (disableGtkPortal) {
                    pb.environment()["GTK_USE_PORTAL"] = "0"
                }
                val proc = pb.start()
                val out = proc.inputStream.bufferedReader().readText().trim()
                val err = proc.errorStream.bufferedReader().readText().trim()
                val exit = proc.waitFor()
                when {
                    exit == 0 && out.isNotEmpty() -> PickerOutcome.Picked(out)
                    exit == 1 && !looksLikeInitError(err) -> PickerOutcome.Cancelled
                    else -> PickerOutcome.Unavailable("$binary: ${err.ifEmpty { "exit $exit" }}")
                }
            }.getOrElse { PickerOutcome.Unavailable("$binary: $it") }
    }

    private fun looksLikeInitError(stderr: String): Boolean {
        val lower = stderr.lowercase()
        return "cannot open display" in lower ||
            "failed to open display" in lower ||
            "could not connect to any x display" in lower ||
            "qt.qpa.xcb" in lower ||
            "error while loading shared libraries" in lower
    }

    private fun trySwing(title: String, directory: Boolean, home: String): PickerOutcome {
        if (GraphicsEnvironment.isHeadless()) return PickerOutcome.Unavailable("headless JVM")
        val ref = AtomicReference<PickerOutcome>(PickerOutcome.Unavailable("swing dialog did not run"))
        return Either
            .catch {
                SwingUtilities.invokeAndWait {
                    val chooser = JFileChooser(File(home))
                    chooser.dialogTitle = title
                    if (directory) {
                        chooser.fileSelectionMode = JFileChooser.DIRECTORIES_ONLY
                        chooser.isAcceptAllFileFilterUsed = false
                    } else {
                        chooser.fileSelectionMode = JFileChooser.FILES_ONLY
                        chooser.fileFilter = FileNameExtensionFilter("Images", "png", "jpg", "jpeg", "webp")
                    }
                    val res = chooser.showOpenDialog(null)
                    val picked =
                        if (res == JFileChooser.APPROVE_OPTION) {
                            chooser.selectedFile.toOption().fold({ PickerOutcome.Cancelled }) { PickerOutcome.Picked(it.absolutePath) }
                        } else {
                            PickerOutcome.Cancelled
                        }
                    ref.set(picked)
                }
                ref.get()
            }.getOrElse { PickerOutcome.Unavailable("swing: $it") }
    }

    private val PORTAL_SCRIPT =
        """
        import os, random, sys
        from urllib.parse import unquote, urlparse
        try:
            import gi
            gi.require_version("Gio", "2.0")
            from gi.repository import Gio, GLib
        except Exception as e:
            sys.stderr.write(str(e))
            sys.exit(2)

        mode = sys.argv[1]
        title = sys.argv[2]
        bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
        token = f"cartouche_{os.getpid()}_{random.randint(1, 999999)}"
        sender = bus.get_unique_name()[1:].replace(".", "_")
        req_path = f"/org/freedesktop/portal/desktop/request/{sender}/{token}"
        loop = GLib.MainLoop()
        result = {"code": 2, "uris": []}

        def on_response(_conn, _sender, _path, _iface, _sig, params):
            code, data = params.unpack()
            result["code"] = code
            result["uris"] = data.get("uris", [])
            loop.quit()

        sub = bus.signal_subscribe(
            "org.freedesktop.portal.Desktop",
            "org.freedesktop.portal.Request",
            "Response",
            req_path,
            None,
            Gio.DBusSignalFlags.NONE,
            on_response,
        )
        try:
            opts = {"handle_token": GLib.Variant("s", token)}
            if mode == "dir":
                opts["directory"] = GLib.Variant("b", True)
            else:
                opts["filters"] = GLib.Variant(
                    "a(sa(us))",
                    [("Images", [(0, "*.png"), (0, "*.jpg"), (0, "*.jpeg"), (0, "*.webp")])],
                )
            bus.call_sync(
                "org.freedesktop.portal.Desktop",
                "/org/freedesktop/portal/desktop",
                "org.freedesktop.portal.FileChooser",
                "OpenFile",
                GLib.Variant("(ssa{sv})", ("", title, opts)),
                GLib.VariantType("(o)"),
                Gio.DBusCallFlags.NONE,
                5000,
                None,
            )
            loop.run()
        except Exception as e:
            sys.stderr.write(str(e))
            sys.exit(2)
        finally:
            bus.signal_unsubscribe(sub)

        if result["code"] == 0 and result["uris"]:
            parsed = urlparse(result["uris"][0])
            if parsed.scheme == "file":
                print(unquote(parsed.path))
                sys.exit(0)
            sys.exit(2)
        elif result["code"] == 1:
            sys.exit(1)
        else:
            sys.exit(2)
        """.trimIndent()
}
