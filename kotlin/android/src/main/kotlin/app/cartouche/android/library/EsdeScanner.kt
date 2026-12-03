// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.library

import android.content.Context
import app.cartouche.android.storage.Folders
import app.cartouche.core.ContentUri
import app.cartouche.core.platforms.Catalog
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.storage.DocumentId
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File

internal data class EsdePlatformMeta(
    val platformId: String,
    val eraYear: Int,
    val raConsoleId: Int,
    val esdeDir: String,
    val folders: Set<String>,
)

internal class EsdeConfig(
    val skipDirs: Set<String>,
    val platforms: Map<String, EsdePlatformMeta>,
    val folderToPlatform: Map<String, String>,
    val normalizedFolderToPlatform: Map<String, String> = emptyMap(),
) {
    fun matchPlatform(dirName: String): String? {
        val lower = dirName.trim().lowercase()
        if (lower.isEmpty()) return null
        folderToPlatform[lower]?.let { return it }
        val normalized = normalizeToken(lower)
        if (normalized.isEmpty()) return null
        return normalizedFolderToPlatform[normalized]
    }

    fun shouldSkipDir(dirName: String): Boolean {
        val lower = dirName.trim().lowercase()
        return dirName.startsWith(".") || lower in skipDirs || lower in ANDROID_MEDIA_DIRS
    }

    companion object {
        private val ANDROID_MEDIA_DIRS =
            setOf(
                "android",
                "alarms",
                "audiobooks",
                "dcim",
                "documents",
                "lost.dir",
                "movies",
                "music",
                "notifications",
                "pictures",
                "podcasts",
                "recordings",
                "ringtones",
            )

        fun normalizeToken(raw: String): String = buildString(raw.length) {
            for (ch in raw.lowercase()) {
                if (ch.isLetterOrDigit()) append(ch)
            }
        }

        fun load(context: Context): EsdeConfig = runCatching {
            val text = context.assets.open("data/esde_folders.json").bufferedReader().use { it.readText() }
            parse(text)
        }.getOrElse { EsdeConfig(emptySet(), emptyMap(), emptyMap()) }

        fun parse(text: String): EsdeConfig {
            val root = Json.parseToJsonElement(text).jsonObject
            val skipDirs = root["skip_dirs"]?.jsonArray?.map { it.jsonPrimitive.content.lowercase() }?.toSet().orEmpty()
            val platsObj = root["platforms"]?.jsonObject ?: return EsdeConfig(skipDirs, emptyMap(), emptyMap())
            val platforms = LinkedHashMap<String, EsdePlatformMeta>()
            val folderToPlat = HashMap<String, String>()
            val normFolderToPlat = HashMap<String, String>()
            for ((pid, el) in platsObj) {
                val obj = el.jsonObject
                val era = obj["era_year"]?.jsonPrimitive?.intOrNull ?: 9999
                val raCid = obj["ra_console_id"]?.jsonPrimitive?.intOrNull ?: 0
                val esdeDir = obj["esde_dir"]?.jsonPrimitive?.content ?: pid
                val aliases = obj["folders"]?.jsonArray?.map { it.jsonPrimitive.content.lowercase() }?.toSet().orEmpty()
                val allNames = (aliases + esdeDir.lowercase() + pid.lowercase()).filter { it.isNotEmpty() }.toSet()
                platforms[pid] = EsdePlatformMeta(pid, era, raCid, esdeDir, allNames)
                for (name in allNames) {
                    if (!folderToPlat.containsKey(name)) folderToPlat[name] = pid
                    val norm = normalizeToken(name)
                    if (norm.isNotEmpty() && !normFolderToPlat.containsKey(norm)) normFolderToPlat[norm] = pid
                }
            }
            return EsdeConfig(skipDirs, platforms, folderToPlat, normFolderToPlat)
        }
    }
}

internal data class DiscoveredRoot(
    val platformId: PlatformId,
    val treeUri: ContentUri,
    val startFolder: Option<DocumentId>,
    val folderName: String,
    val eraYear: Int,
)

@Serializable
internal data class RootFolderRef(val treeUri: String, val documentId: String)

internal class RootFoldersStore(private val file: File) {
    private val json = Json { ignoreUnknownKeys = true }

    @Synchronized
    fun load(): Map<String, RootFolderRef> = runCatching {
        if (!file.isFile) emptyMap() else json.decodeFromString<Map<String, RootFolderRef>>(file.readText())
    }.getOrElse { emptyMap() }

    @Synchronized
    fun save(map: Map<String, RootFolderRef>) {
        runCatching {
            file.parentFile?.mkdirs()
            val tmp = File(file.parentFile, "${file.name}.tmp")
            tmp.writeText(json.encodeToString(map))
            if (!tmp.renameTo(file)) {
                file.writeText(tmp.readText())
                tmp.delete()
            }
        }
    }

    fun documentFor(platform: PlatformId, treeUri: ContentUri): Option<DocumentId> {
        val ref = load()[platform.value] ?: return None
        return if (ref.treeUri == treeUri.value && ref.documentId.isNotEmpty()) Some(DocumentId(ref.documentId)) else None
    }
}

internal object EsdeScanner {
    private val CONTAINER_DIRS = setOf("roms", "rom", "games", "esde", "emulation", "retroarch", "retro", "library")

    fun discover(folders: Folders, rootUris: List<ContentUri>, config: EsdeConfig, catalog: Catalog): List<DiscoveredRoot> {
        val seen = HashSet<String>()
        return discoverCandidates(folders, rootUris, config, catalog).filter { seen.add(it.platformId.value) }
    }

    /**
     * Discovers all candidate platform folders across [rootUris], sorted chronologically by era year:
     * - Level 0: the selected root itself matches a platform alias (e.g. user picked `/ROMs/snes` directly).
     * - Level 1: direct child folders of the root (e.g. `/ROMs/snes`).
     * - Level 2 (and Level 3 inside container folders like `ES-DE/ROMs/snes`): nested child folders inside non-platform
     *   directories, never short-circuited when an unrelated level-1 folder like `/PSP` also matched.
     */
    fun discoverCandidates(folders: Folders, rootUris: List<ContentUri>, config: EsdeConfig, catalog: Catalog): List<DiscoveredRoot> {
        val supportedIds = catalog.platforms.map { it.id.value }.toSet()
        val persistedNames = folders.persisted().getOrElse { emptyList() }.associate { it.uri to it.name }
        val found = ArrayList<DiscoveredRoot>()
        val seenKeys = HashSet<String>()

        fun addCandidate(pid: String, rootUri: ContentUri, startFolder: Option<DocumentId>, rawName: String) {
            if (pid !in supportedIds) return
            val dedupeKey = "${rootUri.value}#${startFolder.fold({ "" }) { it.value }}#$pid"
            if (!seenKeys.add(dedupeKey)) return
            val era = config.platforms[pid]?.eraYear ?: 9999
            found.add(DiscoveredRoot(PlatformId(pid), rootUri, startFolder, rawName, era))
        }

        for (rootUri in rootUris) {
            val rootName = persistedNames[rootUri] ?: rootDisplayTail(rootUri.value)
            val directPid = config.matchPlatform(rootName)
            if (directPid != null) {
                addCandidate(directPid, rootUri, None, rootName)
            }
            val children = folders.childFolders(rootUri).getOrElse { emptyList() }
            for (child in children) {
                val rawName = child.name.value
                if (config.shouldSkipDir(rawName)) continue
                val pid = config.matchPlatform(rawName)
                if (pid != null) {
                    addCandidate(pid, rootUri, Some(child.documentId), rawName)
                    continue
                }
                val grandchildren = folders.childFolders(rootUri, Some(child.documentId)).getOrElse { emptyList() }
                for (grand in grandchildren) {
                    val grandName = grand.name.value
                    if (config.shouldSkipDir(grandName)) continue
                    val grandPid = config.matchPlatform(grandName)
                    if (grandPid != null) {
                        addCandidate(grandPid, rootUri, Some(grand.documentId), grandName)
                    } else if (EsdeConfig.normalizeToken(grandName) in CONTAINER_DIRS) {
                        val level3 = folders.childFolders(rootUri, Some(grand.documentId)).getOrElse { emptyList() }
                        for (leaf in level3) {
                            val leafName = leaf.name.value
                            if (config.shouldSkipDir(leafName)) continue
                            val leafPid = config.matchPlatform(leafName)
                            if (leafPid != null) {
                                addCandidate(leafPid, rootUri, Some(leaf.documentId), leafName)
                            }
                        }
                    }
                }
            }
        }
        return found.sortedWith(
            compareBy<DiscoveredRoot> { it.eraYear }
                .thenBy { it.platformId.value }
                .thenBy { it.folderName.lowercase() },
        )
    }

    private fun rootDisplayTail(uri: String): String =
        runCatching { android.net.Uri.decode(uri).substringAfterLast('/').substringAfterLast(':') }.getOrDefault("")

    data class CreateFoldersResult(val rootUri: String, val displayName: String, val created: Int, val existing: Int)

    fun createStandardFolders(folders: Folders, rootUri: ContentUri, config: EsdeConfig): CreateFoldersResult {
        val dirNames = config.platforms.values.map { it.esdeDir }.distinct().sorted() + "bios"
        val existingRoot = folders.persisted().getOrElse { emptyList() }.firstOrNull { it.uri == rootUri }
        val rootName = existingRoot?.name ?: "ROMs"
        val useSubdir = !rootName.equals("roms", ignoreCase = true) && !rootName.equals("rom", ignoreCase = true)
        val parentFolder: Option<DocumentId> =
            if (useSubdir) {
                folders.ensureSubdirectory(rootUri, "ROMs", None).fold({ None }) { (docId, _) -> Some(docId) }
            } else {
                None
            }
        var created = 0
        var existing = 0
        for (dirName in dirNames) {
            folders.ensureSubdirectory(rootUri, dirName, parentFolder).onRight { (_, isNew) ->
                if (isNew) created += 1 else existing += 1
            }
        }
        val display = if (useSubdir && parentFolder.isSome()) "$rootName/ROMs" else rootName
        return CreateFoldersResult(rootUri.value, display, created, existing)
    }
}
