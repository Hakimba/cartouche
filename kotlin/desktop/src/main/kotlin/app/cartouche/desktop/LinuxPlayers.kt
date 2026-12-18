// SPDX-License-Identifier: GPL-3.0-or-later
@file:UseSerializers(OptionSerializer::class)

package app.cartouche.desktop

import app.cartouche.core.FileName
import app.cartouche.core.FilePath
import app.cartouche.core.platforms.Platform
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.platforms.PlayerId
import app.cartouche.wire.Code
import app.cartouche.wire.Failed
import app.cartouche.wire.Sent
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.firstOrNone
import arrow.core.getOrElse
import arrow.core.raise.either
import arrow.core.raise.ensure
import arrow.core.serialization.OptionSerializer
import arrow.core.toOption
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import kotlinx.serialization.json.Json
import java.io.File
import java.util.concurrent.ConcurrentHashMap

@Serializable
internal data class LinuxPlayerDef(
    val id: String,
    @SerialName("platform_id") val platformId: String,
    val name: String,
    @SerialName("emulator_name") val emulatorName: String,
    val binaries: List<String> = emptyList(),
    @SerialName("flatpak_id") val flatpakId: Option<String> = None,
    val args: List<String>,
    val extensions: List<String>,
)

internal data class ResolvedLinuxPlayer(
    val id: PlayerId,
    val platformId: PlatformId,
    val name: String,
    val emulatorName: String,
    val extensions: List<String>,
    val commandPrefix: List<String>,
    val argsTemplate: List<String>,
) {
    fun supports(file: FileName): Boolean {
        if (file.isHidden) return false
        val ext = file.extension.getOrElse { return false }.value.lowercase()
        return extensions.any { it.equals(ext, ignoreCase = true) }
    }

    fun resolveCommand(filePath: FilePath): List<String> = commandPrefix + argsTemplate.map { it.replace("{file.path}", filePath.value) }

    fun sent(): Sent.Player = Sent.Player(id.value, name, emulatorName, Some(extensions))
}

internal class LinuxPlayers(
    private val definitions: List<LinuxPlayerDef>,
    private val env: Map<String, String> = System.getenv(),
    private val extraCoreDirs: List<String> = emptyList(),
    private val flatpakRunner: () -> Set<String> = ::discoverFlatpaks,
) {
    private val json = Json { ignoreUnknownKeys = true }
    private val executableCache = ConcurrentHashMap<String, Option<String>>()
    private val installedFlatpaks: Set<String> by lazy { flatpakRunner() }

    fun installedFor(platform: Platform): List<ResolvedLinuxPlayer> {
        val result = ArrayList<ResolvedLinuxPlayer>()
        val seen = HashSet<String>()

        for (def in definitions) {
            if (def.platformId != platform.id.value) continue
            val prefix = resolveBinaryOrFlatpak(def.binaries, def.flatpakId)
            if (prefix is Some && seen.add(def.id)) {
                result +=
                    ResolvedLinuxPlayer(
                        PlayerId(def.id),
                        platform.id,
                        def.name,
                        def.emulatorName,
                        def.extensions,
                        prefix.value,
                        def.args,
                    )
            }
        }

        val retroArchPrefix = resolveRetroArch()
        if (retroArchPrefix is Some) {
            for (player in platform.players) {
                val core = extractLibretroCore(player.template.toString())
                if (core is Some) {
                    val coreSo = findCoreSo(core.value)
                    if (coreSo is Some) {
                        val id = "linux.ra.${platform.id.value}.${core.value}"
                        if (seen.add(id)) {
                            val exts = player.accepts.extensions.getOrElse { emptyList() }
                            result +=
                                ResolvedLinuxPlayer(
                                    PlayerId(id),
                                    platform.id,
                                    "${player.emulatorName} (RetroArch)",
                                    "RetroArch",
                                    exts,
                                    retroArchPrefix.value,
                                    listOf("-f", "-L", coreSo.value, "{file.path}"),
                                )
                        }
                    }
                }
            }
        }

        return result
    }

    fun checkLaunch(platform: Platform, playerId: Option<PlayerId>, fileName: FileName, filePath: FilePath): Either<Failed, List<String>> =
        either {
            val installed = installedFor(platform)
            val chosen =
                playerId.fold(
                    {
                        installed.firstOrNone().getOrElse {
                            raise(
                                Failed(Code.NO_PLAYER, "No emulator installed for ${platform.id.value}"),
                            )
                        }
                    },
                    { wanted ->
                        installed.firstOrNone { it.id == wanted }.getOrElse {
                            raise(Failed(Code.NOT_INSTALLED, "Emulator ${wanted.value} is not installed"))
                        }
                    },
                )
            ensure(chosen.supports(fileName)) { Failed(Code.UNSUPPORTED_FILE, "${chosen.name} cannot open ${fileName.value}") }
            val file = File(filePath.value)
            ensure(file.isFile) { Failed(Code.GAME_MISSING, "Missing file: ${filePath.value}") }
            chosen.resolveCommand(filePath)
        }

    private fun resolveBinaryOrFlatpak(binaries: List<String>, flatpakId: Option<String>): Option<List<String>> {
        for (bin in binaries) {
            val found = findExecutable(bin)
            if (found is Some) return Some(listOf(found.value))
        }
        if (flatpakId is Some && flatpakId.value in installedFlatpaks) {
            val flatpakBin = findExecutable("flatpak")
            if (flatpakBin is Some) {
                return Some(listOf(flatpakBin.value, "run", "--file-forwarding", flatpakId.value))
            }
        }
        return None
    }

    private fun resolveRetroArch(): Option<List<String>> {
        val fromEnv = env["RETROARCH_BIN"].toOption().map { it.trim() }.filter { it.isNotEmpty() && File(it).canExecute() }
        if (fromEnv is Some) return Some(listOf(fromEnv.value))
        for (candidate in listOf("/usr/bin/retroarch", "/usr/local/bin/retroarch", "/app/bin/retroarch")) {
            if (File(candidate).canExecute()) return Some(listOf(candidate))
        }
        return resolveBinaryOrFlatpak(listOf("retroarch"), Some("org.libretro.RetroArch"))
    }

    internal fun findExecutable(name: String): Option<String> = executableCache.computeIfAbsent(name) { exe ->
        if (exe.contains('/')) {
            val f = File(exe)
            if (f.isFile && f.canExecute()) Some(f.absolutePath) else None
        } else {
            val pathDirs = env["PATH"].toOption().getOrElse { "" }.split(File.pathSeparatorChar).filter { it.isNotEmpty() }
            pathDirs
                .firstOrNone { dir ->
                    val f = File(dir, exe)
                    f.isFile && f.canExecute()
                }.map { File(it, exe).absolutePath }
        }
    }

    private fun findCoreSo(coreBase: String): Option<String> {
        val fileName = if (coreBase.endsWith(".so")) coreBase else "${coreBase}_libretro.so"
        val home = env["HOME"].toOption().getOrElse { "" }
        val dirs =
            buildList {
                addAll(extraCoreDirs)
                env["LIBRETRO_CORES_DIR"].toOption().map { it.trim() }.filter { it.isNotEmpty() }.onSome(::add)
                if (home.isNotEmpty()) {
                    add("$home/.config/retroarch/cores")
                    add("$home/.var/app/org.libretro.RetroArch/config/retroarch/cores")
                }
                add("/usr/lib/libretro")
                add("/usr/local/lib/libretro")
                add("/usr/lib64/libretro")
            }
        return dirs.firstOrNone { File(it, fileName).isFile }.map { File(it, fileName).absolutePath }
    }

    companion object {
        private val LIBRETRO_REGEX = Regex("""key=LIBRETRO,\s*kind=STRING,\s*raw=([^\s,)]+)""")
        private val json = Json { ignoreUnknownKeys = true }

        fun parse(text: String): Either<String, List<LinuxPlayerDef>> = Either
            .catch { json.decodeFromString<List<LinuxPlayerDef>>(text) }
            .mapLeft { it.toString() }

        fun fromFile(file: File, env: Map<String, String> = System.getenv()): LinuxPlayers {
            val defs =
                if (file.isFile) {
                    parse(file.readText()).getOrElse { emptyList() }
                } else {
                    emptyList()
                }
            return LinuxPlayers(defs, env)
        }

        private fun extractLibretroCore(templateText: String): Option<String> = LIBRETRO_REGEX
            .find(templateText)
            .toOption()
            .flatMap { it.groups[1].toOption() }
            .map { group ->
                group.value
                    .substringAfterLast('/')
                    .removeSuffix("_libretro_android.so")
                    .removeSuffix("_libretro.so")
                    .removeSuffix(".so")
            }.filter { it.isNotEmpty() }

        private fun discoverFlatpaks(): Set<String> = Either
            .catch {
                val proc =
                    ProcessBuilder("flatpak", "list", "--app", "--columns=application")
                        .redirectErrorStream(true)
                        .start()
                val output = proc.inputStream.bufferedReader().readLines()
                proc.waitFor()
                output.map { it.trim() }.filter { it.isNotEmpty() }.toSet()
            }.getOrElse { emptySet() }
    }
}
