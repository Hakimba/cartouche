// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.apps

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.os.Build
import app.cartouche.core.PackageName
import arrow.core.raise.catch
import java.io.File
import java.io.FileOutputStream

/** A launchable Android application for the App Drawer. */
internal data class LaunchableApp(val name: String, val packageName: String, val iconPath: String, val activityName: String = "")

/**
 * Installed-app queries. Visibility of other apps comes from the `<queries>` launcher intents in the manifest, which
 * covers emulators and standard / Leanback Android apps.
 */
internal object InstalledApps {
    private const val ICON_PX = 128

    /** Whether [packageName] is installed and enabled: a disabled app cannot be started. */
    fun isInstalled(packageManager: PackageManager, packageName: PackageName): Boolean = catch({
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getApplicationInfo(packageName.value, PackageManager.ApplicationInfoFlags.of(0)).enabled
        } else {
            @Suppress("DEPRECATION") // Replaced by the ApplicationInfoFlags overload from API 33.
            packageManager.getApplicationInfo(packageName.value, 0).enabled
        }
    }) { _: PackageManager.NameNotFoundException -> false }

    /** Launchable Android apps sorted by display label, excluding Cartouche itself, with cached PNG icons. */
    fun launchableApps(context: Context, iconCacheDir: File): List<LaunchableApp> = catch({
        val pm = context.packageManager
        val resolved =
            queryLauncherActivities(pm, Intent.CATEGORY_LAUNCHER) +
                queryLauncherActivities(pm, Intent.CATEGORY_LEANBACK_LAUNCHER)
        iconCacheDir.mkdirs()
        val seen = HashSet<String>()
        resolved
            .mapNotNull { info ->
                val activity = info.activityInfo ?: return@mapNotNull null
                val pkg = activity.packageName ?: return@mapNotNull null
                if (pkg == context.packageName || !seen.add(pkg)) return@mapNotNull null
                val label = info.loadLabel(pm)?.toString()?.trim().orEmpty().ifEmpty { pkg }
                val iconFile = File(iconCacheDir, "$pkg.png")
                if (!iconFile.isFile) {
                    catch({ cacheIcon(info.loadIcon(pm), iconFile) }) { _: Throwable -> }
                }
                LaunchableApp(
                    name = label,
                    packageName = pkg,
                    iconPath = if (iconFile.isFile) iconFile.absolutePath else "",
                    activityName = activity.name.orEmpty(),
                )
            }.sortedBy { it.name.lowercase() }
    }) { _: Throwable -> emptyList() }

    /**
     * Resolves an explicit launch [Intent] for [packageName] (and optional [activityName]), trying standard launcher,
     * Leanback TV/handheld launcher, and package info entries so every app shown in the App Drawer can be started.
     */
    fun launchIntentFor(context: Context, packageName: String, activityName: String = ""): Intent? {
        val pm = context.packageManager
        if (activityName.isNotEmpty()) {
            val component = ComponentName(packageName, activityName)
            val candidate = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setComponent(component)
            if (resolves(pm, candidate)) {
                return candidate.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
            }
            val leanback = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LEANBACK_LAUNCHER).setComponent(component)
            if (resolves(pm, leanback)) {
                return leanback.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
            }
        }
        pm.getLaunchIntentForPackage(packageName)?.let {
            return it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            pm.getLeanbackLaunchIntentForPackage(packageName)?.let {
                return it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
            }
        }
        val categories = listOf(Intent.CATEGORY_LAUNCHER, Intent.CATEGORY_LEANBACK_LAUNCHER, Intent.CATEGORY_INFO)
        for (cat in categories) {
            val query = Intent(Intent.ACTION_MAIN).addCategory(cat).setPackage(packageName)
            val match = queryActivities(pm, query).firstOrNull()?.activityInfo ?: continue
            return Intent
                .makeMainActivity(ComponentName(match.packageName, match.name))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
        }
        return null
    }

    private fun resolves(pm: PackageManager, intent: Intent): Boolean = queryActivities(pm, intent).isNotEmpty()

    private fun queryLauncherActivities(pm: PackageManager, category: String): List<ResolveInfo> =
        queryActivities(pm, Intent(Intent.ACTION_MAIN).addCategory(category))

    private fun queryActivities(pm: PackageManager, intent: Intent): List<ResolveInfo> = catch({
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION") // Replaced by ResolveInfoFlags overload from API 33.
            pm.queryIntentActivities(intent, 0)
        }
    }) { _: Throwable -> emptyList() }

    private fun cacheIcon(drawable: Drawable?, outFile: File) {
        if (drawable == null) return
        val bmp = Bitmap.createBitmap(ICON_PX, ICON_PX, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        val rawBmp = (drawable as? BitmapDrawable)?.bitmap
        if (rawBmp != null && !rawBmp.isRecycled && rawBmp.config != Bitmap.Config.HARDWARE) {
            val scaled = Bitmap.createScaledBitmap(rawBmp, ICON_PX, ICON_PX, true)
            canvas.drawBitmap(scaled, 0f, 0f, null)
            if (scaled !== rawBmp) scaled.recycle()
        } else {
            drawable.setBounds(0, 0, ICON_PX, ICON_PX)
            drawable.draw(canvas)
        }
        FileOutputStream(outFile).use { stream -> bmp.compress(Bitmap.CompressFormat.PNG, 90, stream) }
        bmp.recycle()
    }
}
